// The macOS half of Edgeglide: only what Blood cannot reach by itself.
// Touch frames arrive on a private framework thread, go through a small ring, and wake the
// Blood loop through a pipe. Everything else here runs on the main thread, except the event taps.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/hidsystem/ev_keymap.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <os/lock.h>
#include <pthread.h>
#include <stdatomic.h>
#include <unistd.h>

enum { EV_FRAME = 1, EV_MENU = 2, EV_PICKED = 3, EV_LOOK = 4 };

// Mirrors `edgeglide.sys.Event`.
typedef struct {
    uint32_t kind;
    uint32_t fingers;
    uint32_t touch;
    uint32_t mods;
    float x, y;
    float key_ago, move_ago;
    double t;
} EgEvent;

typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint pos, vel; } MTVector;
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier, state, finger, hand;
    MTVector normalized;
    float size;
    int32_t zero1;
    float angle, major, minor;
    MTVector mm;
    int32_t zero2[2];
    float density;
} MTTouch;
_Static_assert(sizeof(MTTouch) == 96, "MTTouch layout");

typedef void *MTDeviceRef;
typedef int (*MTFrameCallback)(MTDeviceRef, MTTouch *, int, double, int);

static struct {
    CFArrayRef (*list)(void);
    void (*add)(MTDeviceRef, MTFrameCallback);
    void (*remove)(MTDeviceRef, MTFrameCallback);
    int (*start)(MTDeviceRef, int);
    int (*stop)(MTDeviceRef);
    int (*surface)(MTDeviceRef, int *, int *);
} mt;

// ---- event ring -------------------------------------------------------------------------------

#define RING 256u
static os_unfair_lock g_lock = OS_UNFAIR_LOCK_INIT;
static EgEvent g_ring[RING];
static uint32_t g_head, g_tail;
static int g_pipe[2] = {-1, -1};

static void push(EgEvent e) {
    os_unfair_lock_lock(&g_lock);
    bool was_empty = g_head == g_tail;
    if (g_tail - g_head == RING) g_head++;  // drop the oldest
    g_ring[g_tail++ % RING] = e;
    os_unfair_lock_unlock(&g_lock);
    if (was_empty && g_pipe[1] >= 0) (void)!write(g_pipe[1], "x", 1);
}

uint32_t eg_next(EgEvent *out) {
    os_unfair_lock_lock(&g_lock);
    bool any = g_head != g_tail;
    if (any) *out = g_ring[g_head++ % RING];
    os_unfair_lock_unlock(&g_lock);
    return any;
}

void eg_drain(void) {
    char buf[64];
    while (g_pipe[0] >= 0 && read(g_pipe[0], buf, sizeof buf) > 0) {}
}

// ---- pointer hold and typing clock --------------------------------------------------------------

#define OWN_EVENT 0x45444745  // marks events this app posts, so they never count as typing
static _Atomic double g_last_key = -100, g_last_move = -100, g_last_click = -100, g_last_frame = 0;
static _Atomic bool g_hold = false;
static CGPoint g_hold_at;
static CFMachPortRef g_move_tap, g_key_tap;

static double now_s(void) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1e9;
}

static void release_pointer(void) {
    if (!atomic_exchange(&g_hold, false)) return;
    if (g_move_tap) CGEventTapEnable(g_move_tap, false);
    CGAssociateMouseAndMouseCursorPosition(true);
}

void eg_hold(uint32_t on, float x, float y) {
    if (!on) { release_pointer(); return; }
    g_hold_at = CGPointMake(x, y);
    CGWarpMouseCursorPosition(g_hold_at);
    if (atomic_exchange(&g_hold, true)) return;
    CGAssociateMouseAndMouseCursorPosition(false);
    if (g_move_tap) CGEventTapEnable(g_move_tap, true);
}

void eg_pointer(float *x, float *y) {
    CGEventRef e = CGEventCreate(NULL);
    CGPoint p = e ? CGEventGetLocation(e) : CGPointZero;
    if (e) CFRelease(e);
    *x = (float)p.x; *y = (float)p.y;
}

static CGEventRef on_move(CGEventTapProxy p, CGEventType type, CGEventRef e, void *u) {
    (void)p; (void)u;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (atomic_load(&g_hold)) CGEventTapEnable(g_move_tap, true);
        return e;
    }
    return atomic_load(&g_hold) ? NULL : e;
}

// Notes only WHEN a key, a button or the pointer was used. Never which key.
static CGEventRef on_input(CGEventTapProxy p, CGEventType type, CGEventRef e, void *u) {
    (void)p; (void)u;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        CGEventTapEnable(g_key_tap, true);
        return e;
    }
    if (CGEventGetIntegerValueField(e, kCGEventSourceUserData) == OWN_EVENT) return e;
    bool click = type == kCGEventLeftMouseDown || type == kCGEventRightMouseDown;
    atomic_store(type == kCGEventKeyDown ? &g_last_key : click ? &g_last_click : &g_last_move, now_s());
    return e;
}

static void watchdog(CFRunLoopTimerRef t, void *u) {
    (void)t; (void)u;
    // Touch frames stop when the trackpad sleeps or unplugs: never leave the pointer frozen.
    if (atomic_load(&g_hold) && now_s() - atomic_load(&g_last_frame) > 0.3) release_pointer();
}

static void make_taps(void) {
    if (!g_key_tap) {
        g_key_tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly,
            CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventMouseMoved) |
            CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventRightMouseDown), on_input, NULL);
        if (g_key_tap) {
            CFRunLoopSourceRef s = CFMachPortCreateRunLoopSource(NULL, g_key_tap, 0);
            CFRunLoopAddSource(CFRunLoopGetCurrent(), s, kCFRunLoopCommonModes);
            CFRelease(s);
        }
    }
    if (!g_move_tap) {
        g_move_tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
            CGEventMaskBit(kCGEventMouseMoved), on_move, NULL);
        if (g_move_tap) {
            CGEventTapEnable(g_move_tap, false);
            CFRunLoopSourceRef s = CFMachPortCreateRunLoopSource(NULL, g_move_tap, 0);
            CFRunLoopAddSource(CFRunLoopGetCurrent(), s, kCFRunLoopCommonModes);
            CFRelease(s);
        }
    }
}

static void retry_taps(CFRunLoopTimerRef t, void *u) {
    (void)t; (void)u;
    if ((!g_key_tap || !g_move_tap) && AXIsProcessTrusted()) make_taps();  // allowed while running
}

static void *tap_thread(void *arg) {
    (void)arg;
    pthread_setname_np("edgeglide.taps");
    @autoreleasepool {
        if (AXIsProcessTrusted()) make_taps();
        CFRunLoopTimerRef a = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + 0.2, 0.2, 0, 0, watchdog, NULL);
        CFRunLoopTimerRef b = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + 2, 2, 0, 0, retry_taps, NULL);
        CFRunLoopTimerSetTolerance(a, 0.1);
        CFRunLoopTimerSetTolerance(b, 1);
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), a, kCFRunLoopCommonModes);
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), b, kCFRunLoopCommonModes);
        CFRunLoopRun();
    }
    return NULL;
}

// ---- touch frames -------------------------------------------------------------------------------

// Band widths, left/right/top/bottom, as a share of the trackpad; 0 turns one off.
static _Atomic float g_band[4];
static _Atomic bool g_live = false;

void eg_bands(float l, float r, float t, float b, uint32_t live) {
    atomic_store(&g_band[0], l); atomic_store(&g_band[1], r);
    atomic_store(&g_band[2], t); atomic_store(&g_band[3], b);
    atomic_store(&g_live, live != 0);
}

// Bit per corner in use: top left, top right, bottom left, bottom right.
static _Atomic uint32_t g_corners;
static _Atomic float g_corner_w, g_corner_h;

void eg_corners(uint32_t mask, float w, float h) {
    atomic_store(&g_corner_w, w); atomic_store(&g_corner_h, h);
    atomic_store(&g_corners, mask);
}

static bool in_corner(float x, float y) {
    float w = atomic_load(&g_corner_w), h = atomic_load(&g_corner_h);
    if ((x > w && x < 1 - w) || (y > h && y < 1 - h)) return false;
    return atomic_load(&g_corners) >> ((x > 0.5f ? 1 : 0) + (y < 0.5f ? 2 : 0)) & 1;
}

static bool in_band(float x, float y) {
    if (in_corner(x, y)) return true;
    return x < atomic_load(&g_band[0]) || x > 1 - atomic_load(&g_band[1]) ||
           y > 1 - atomic_load(&g_band[2]) || y < atomic_load(&g_band[3]);
}

static int on_frame(MTDeviceRef dev, MTTouch *touches, int n, double ts, int frame) {
    (void)frame;
    // One finger that began in a band is the only thing worth waking the app for.
    static struct { MTDeviceRef dev; int32_t id; bool down, sending; float key_ago, move_ago; } st;
    static os_unfair_lock lk = OS_UNFAIR_LOCK_INIT;
    double now = now_s();
    atomic_store(&g_last_frame, now);
    int down = 0;
    MTTouch *f = NULL;
    for (int i = 0; i < n; i++) {
        if (touches[i].state == 4 || touches[i].state == 5) { down++; if (!f) f = &touches[i]; }
    }
    EgEvent e = {.kind = EV_FRAME, .fingers = (uint32_t)down, .t = ts};
    bool send = false;
    os_unfair_lock_lock(&lk);
    if (st.down && st.dev != dev && down == 0) { os_unfair_lock_unlock(&lk); return 0; }
    if (down == 0) {
        send = st.sending;
        st.down = st.sending = false;
        e.move_ago = (float)(now - atomic_load(&g_last_click));  // on a lift: was the trackpad pressed?
    } else {
        if (!st.down || st.dev != dev) {
            st.down = true;
            st.dev = dev;
            st.id = f->identifier;
            st.key_ago = (float)(now - atomic_load(&g_last_key));
            st.move_ago = (float)(now - atomic_load(&g_last_move));
            st.sending = atomic_load(&g_live) || in_band(f->normalized.pos.x, f->normalized.pos.y);
        }
        send = st.sending;
        if (down > 1 && !atomic_load(&g_live)) st.sending = false;  // the recogniser gives up; so do we
        e.touch = (uint32_t)st.id;
        e.x = f->normalized.pos.x;
        e.y = f->normalized.pos.y;
        e.key_ago = st.key_ago;
        e.move_ago = st.move_ago;
    }
    os_unfair_lock_unlock(&lk);
    if (send) {
        CGEventFlags fl = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
        e.mods = ((fl & kCGEventFlagMaskShift) ? 1u : 0) | ((fl & kCGEventFlagMaskControl) ? 2u : 0) |
                 ((fl & kCGEventFlagMaskAlternate) ? 4u : 0) | ((fl & kCGEventFlagMaskCommand) ? 8u : 0) |
                 ((fl & kCGEventFlagMaskSecondaryFn) ? 16u : 0);
        push(e);
    }
    return 0;
}

static CFArrayRef g_devices;
static uint32_t g_device_count;

static void close_devices(void) {
    if (!g_devices) return;
    for (CFIndex i = 0; i < CFArrayGetCount(g_devices); i++) {
        MTDeviceRef d = (MTDeviceRef)CFArrayGetValueAtIndex(g_devices, i);
        mt.remove(d, on_frame);
        mt.stop(d);
    }
    CFRelease(g_devices);
    g_devices = NULL;
}

static void open_devices(void) {
    if (!mt.list) return;
    close_devices();
    g_device_count = 0;
    g_devices = mt.list();
    for (CFIndex i = 0; g_devices && i < CFArrayGetCount(g_devices); i++) {
        MTDeviceRef d = (MTDeviceRef)CFArrayGetValueAtIndex(g_devices, i);
        int w = 0, h = 0;
        if (mt.surface) mt.surface(d, &w, &h);
        if (w <= h) continue;  // a Magic Mouse is taller than wide
        mt.add(d, on_frame);
        if (mt.start(d, 0) == 0) g_device_count++;
    }
}

uint32_t eg_devices(void) { return g_device_count; }

static void reopen_soon(void) {
    static uint64_t gen;
    uint64_t mine = ++gen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (mine == gen) open_devices();
    });
}

static void on_plug(void *u, io_iterator_t it) {
    (void)u;
    io_object_t o;
    while ((o = IOIteratorNext(it))) IOObjectRelease(o);
    reopen_soon();
}

int32_t eg_start(void) {
    if (g_pipe[0] >= 0) return g_pipe[0];
    if (pipe(g_pipe) != 0) return -1;
    for (int i = 0; i < 2; i++) {
        fcntl(g_pipe[i], F_SETFL, O_NONBLOCK);
        fcntl(g_pipe[i], F_SETFD, FD_CLOEXEC);
    }
    atexit(release_pointer);
    void *h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW);
    if (h) {
        mt.add = dlsym(h, "MTRegisterContactFrameCallback");
        mt.remove = dlsym(h, "MTUnregisterContactFrameCallback");
        mt.start = dlsym(h, "MTDeviceStart");
        mt.stop = dlsym(h, "MTDeviceStop");
        mt.surface = dlsym(h, "MTDeviceGetSensorSurfaceDimensions");
        if (mt.add && mt.remove && mt.start && mt.stop) mt.list = dlsym(h, "MTDeviceCreateList");
    }
    open_devices();
    pthread_t th;
    if (pthread_create(&th, NULL, tap_thread, NULL) == 0) pthread_detach(th);

    IONotificationPortRef port = IONotificationPortCreate(kIOMainPortDefault);
    CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port), kCFRunLoopCommonModes);
    const char *when[2] = {kIOFirstMatchNotification, kIOTerminatedNotification};
    for (int i = 0; i < 2; i++) {
        io_iterator_t it = 0;
        if (IOServiceAddMatchingNotification(port, when[i], IOServiceMatching("AppleMultitouchDevice"), on_plug, NULL, &it) == 0) {
            io_object_t o;
            while ((o = IOIteratorNext(it))) IOObjectRelease(o);
        }
    }
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidWakeNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { (void)n; reopen_soon(); }];
    return g_pipe[0];
}

// ---- keys -----------------------------------------------------------------------------------------

// `fine` asks macOS for a quarter step, as Shift-Option does on the real keys.
void eg_media_key(uint32_t key, uint32_t fine) {
    NSUInteger extra = fine ? (NSEventModifierFlagShift | NSEventModifierFlagOption) : 0;
    for (int up = 0; up < 2; up++) {
        NSInteger state = up ? 0xB : 0xA;
        NSEvent *e = [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint
            modifierFlags:(NSUInteger)(state << 8) | extra timestamp:0 windowNumber:0 context:nil
            subtype:8 data1:((NSInteger)key << 16) | (state << 8) data2:-1];
        CGEventRef c = e.CGEvent;
        if (!c) return;
        CGEventSetIntegerValueField(c, kCGEventSourceUserData, OWN_EVENT);
        CGEventPost(kCGHIDEventTap, c);
    }
}

void eg_key(uint32_t code, uint32_t mods) {
    CGEventFlags f = ((mods & 1) ? kCGEventFlagMaskShift : 0) | ((mods & 2) ? kCGEventFlagMaskControl : 0) |
                     ((mods & 4) ? kCGEventFlagMaskAlternate : 0) | ((mods & 8) ? kCGEventFlagMaskCommand : 0) |
                     ((mods & 16) ? kCGEventFlagMaskSecondaryFn : 0);
    for (int up = 0; up < 2; up++) {
        CGEventRef e = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)code, !up);
        if (!e) return;
        CGEventSetFlags(e, f);
        CGEventSetIntegerValueField(e, kCGEventSourceUserData, OWN_EVENT);
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
    }
}

void eg_haptic(void) {
    [NSHapticFeedbackManager.defaultPerformer performFeedbackPattern:NSHapticFeedbackPatternAlignment
                                                     performanceTime:NSHapticFeedbackPerformanceTimeNow];
}

// ---- strings back to Blood ---------------------------------------------------------------------------

static NSString *g_picked = @"";

static NSString *str(const uint8_t *p, size_t n) {
    return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding] ?: @"";
}

static uint32_t give(NSString *s, uint8_t *out, size_t cap) {
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (!d || d.length > cap) return 0;
    memcpy(out, d.bytes, d.length);
    return (uint32_t)d.length;
}

static NSString *app_name(NSURL *url) {
    return [[NSFileManager.defaultManager displayNameAtPath:url.path] stringByReplacingOccurrencesOfString:@".app" withString:@""];
}

// "path \t name \t bundle id" of the app chosen in the open panel.
uint32_t eg_picked(uint8_t *out, size_t cap) { return give(g_picked, out, cap); }

void eg_pick_app(uint32_t tag) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSOpenPanel *p = [NSOpenPanel openPanel];
        p.directoryURL = [NSURL fileURLWithPath:@"/Applications"];
        p.allowedContentTypes = @[[UTType typeWithIdentifier:@"com.apple.application-bundle"]];
        p.prompt = @"Add";
        p.message = @"Choose an app";
        [NSApp activateIgnoringOtherApps:YES];
        [p beginWithCompletionHandler:^(NSModalResponse r) {
            if (r != NSModalResponseOK || !p.URL) return;
            NSString *bid = [NSBundle bundleWithURL:p.URL].bundleIdentifier ?: @"";
            g_picked = [NSString stringWithFormat:@"%@\t%@\t%@", p.URL.path, app_name(p.URL), bid];
            push((EgEvent){.kind = EV_PICKED, .touch = tag});
        }];
    });
}

// ---- apps ------------------------------------------------------------------------------------------

static NSMutableArray<NSNumber *> *g_recent;  // process ids, most recent first
static NSArray<NSRunningApplication *> *g_open = @[];

static void note_app(NSRunningApplication *a) {
    if (!a) return;
    [g_recent removeObject:@(a.processIdentifier)];
    [g_recent insertObject:@(a.processIdentifier) atIndex:0];
    if (g_recent.count > 64) [g_recent removeLastObject];
}

// Snapshots the open apps, most recently used first, and returns how many there are.
uint32_t eg_open_apps(void) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications) {
        if (a.activationPolicy == NSApplicationActivationPolicyRegular && a.bundleURL && !a.terminated) [all addObject:a];
    }
    [all sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSRunningApplication *a, NSRunningApplication *b) {
        NSUInteger x = [g_recent indexOfObject:@(a.processIdentifier)], y = [g_recent indexOfObject:@(b.processIdentifier)];
        return x == y ? NSOrderedSame : x < y ? NSOrderedAscending : NSOrderedDescending;
    }];
    g_open = all;
    return (uint32_t)all.count;
}

uint32_t eg_open_app(uint32_t i, uint8_t *out, size_t cap) {
    if (i >= g_open.count) return 0;
    NSRunningApplication *a = g_open[i];
    return give([NSString stringWithFormat:@"%@\t%@\t%d", a.bundleURL.path, a.localizedName ?: @"App", a.processIdentifier], out, cap);
}

void eg_switch_to(int32_t pid) {
    NSRunningApplication *a = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    [a unhide];
    // Opening the bundle also brings back an app whose windows are all closed.
    if (a.bundleURL) {
        [NSWorkspace.sharedWorkspace openApplicationAtURL:a.bundleURL
            configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
    }
}

uint32_t eg_front_app(uint8_t *out, size_t cap) {
    return give(NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier ?: @"", out, cap);
}

// Opens a local file or app, or runs a shortcut from the Shortcuts app. Nothing else: this app
// stays offline, so web addresses are refused. Returns 0 if refused or missing.
uint32_t eg_open(const uint8_t *p, size_t n) {
    NSString *s = str(p, n);
    if (![s hasPrefix:@"/"] || ![NSFileManager.defaultManager fileExistsAtPath:s]) return 0;
    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:s]
        configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
    return 1;
}

uint32_t eg_run_shortcut(const uint8_t *p, size_t n) {
    NSURLComponents *c = [NSURLComponents new];
    c.scheme = @"shortcuts";
    c.host = @"run-shortcut";
    c.queryItems = @[[NSURLQueryItem queryItemWithName:@"name" value:str(p, n)]];
    return c.URL && [NSWorkspace.sharedWorkspace openURL:c.URL];
}

// ---- status item, permissions, login item -------------------------------------------------------------

@interface EgMenu : NSObject
@end
@implementation EgMenu
- (void)pick:(NSMenuItem *)item { push((EgEvent){.kind = EV_MENU, .touch = (uint32_t)item.tag}); }
// Opening the app again while it runs brings its window back, even with no menu bar icon.
- (void)reopen:(NSAppleEventDescriptor *)e reply:(NSAppleEventDescriptor *)r {
    (void)e; (void)r;
    push((EgEvent){.kind = EV_MENU, .touch = 1});
}
@end

static NSStatusItem *g_item;
static EgMenu *g_menu;

// Menu tags: 1 settings, 2 gestures on or off, 3 quit.
void eg_menu_bar(uint32_t shown, uint32_t active) {
    if (!g_menu) {
        g_menu = [EgMenu new];
        [NSAppleEventManager.sharedAppleEventManager setEventHandler:g_menu andSelector:@selector(reopen:reply:)
            forEventClass:kCoreEventClass andEventID:kAEReopenApplication];
        g_recent = [NSMutableArray array];
        note_app(NSWorkspace.sharedWorkspace.frontmostApplication);
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
                note_app(n.userInfo[NSWorkspaceApplicationKey]);
            }];
        [NSDistributedNotificationCenter.defaultCenter addObserverForName:@"AppleInterfaceThemeChangedNotification"
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
                (void)n; push((EgEvent){.kind = EV_LOOK});
            }];
    }
    if (!shown) {
        if (g_item) { [NSStatusBar.systemStatusBar removeStatusItem:g_item]; g_item = nil; }
        return;
    }
    if (!g_item) {
        g_item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        NSMenu *m = [NSMenu new];
        NSArray *titles = @[@"Settings…", @"Gestures", @"Quit Edgeglide"];
        for (NSUInteger i = 0; i < titles.count; i++) {
            if (i == 2) [m addItem:NSMenuItem.separatorItem];
            NSMenuItem *it = [m addItemWithTitle:titles[i] action:@selector(pick:) keyEquivalent:@[@",", @"", @"q"][i]];
            it.target = g_menu;
            it.tag = (NSInteger)i + 1;
        }
        g_item.menu = m;
    }
    static NSImage *im;
    if (!im) im = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect r) {
        (void)r;
        // The app icon's mark: an "e" drawn round a trackpad, with a fingertip at its end.
        const CGFloat x0 = 3, x1 = 14.6, y0 = 3.4, y1 = 14.6, k = 4.6;
        NSBezierPath *e = [NSBezierPath bezierPath];
        [e moveToPoint:NSMakePoint(x0, 9)];
        [e lineToPoint:NSMakePoint(x1, 9)];
        [e appendBezierPathWithArcFromPoint:NSMakePoint(x1, y1) toPoint:NSMakePoint(x0, y1) radius:k];
        [e appendBezierPathWithArcFromPoint:NSMakePoint(x0, y1) toPoint:NSMakePoint(x0, y0) radius:k];
        [e appendBezierPathWithArcFromPoint:NSMakePoint(x0, y0) toPoint:NSMakePoint(x1, y0) radius:k];
        [e lineToPoint:NSMakePoint(9.4, y0)];
        e.lineWidth = 2.3;
        e.lineCapStyle = NSLineCapStyleRound;
        e.lineJoinStyle = NSLineJoinStyleRound;
        [NSColor.blackColor set];
        [e stroke];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(12, y0 - 1.7, 3.4, 3.4)] fill];
        return YES;
    }];
    im.accessibilityDescription = @"Edgeglide";
    im.template = YES;
    g_item.button.image = im;
    g_item.button.appearsDisabled = !active;
    [g_item.menu itemWithTag:2].state = active ? NSControlStateValueOn : NSControlStateValueOff;
}

static NSWindow *settings_window(void) {
    for (NSWindow *w in NSApp.windows) if ((w.styleMask & NSWindowStyleMaskTitled) && [w.title isEqualToString:@"Edgeglide"]) return w;
    return nil;
}

// Gives the settings window the height its page needs, keeping its top where it is and all of it on screen.
void eg_fit(float height) {
    NSWindow *w = settings_window();
    if (!w || (w.styleMask & NSWindowStyleMaskFullScreen)) return;
    NSRect f = w.frame, v = (w.screen ?: NSScreen.mainScreen).visibleFrame;
    CGFloat h = MIN((CGFloat)height, v.size.height), y = MAX(NSMaxY(f) - h, v.origin.y);
    if (fabs(h - f.size.height) < 1) return;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) {
        c.duration = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 0 : 0.18;
        [w.animator setFrame:NSMakeRect(f.origin.x, y, f.size.width, h) display:YES];
    } completionHandler:nil];
}

// Lets the desktop show through a titled window, so the glass behind its content has something to bend.
void eg_clear(void) {
    NSWindow *w = settings_window();
    w.opaque = NO;
    w.backgroundColor = NSColor.clearColor;
    [w invalidateShadow];
}

void eg_front(void) { [NSApp activateIgnoringOtherApps:YES]; }

// Bit 0 Accessibility, bit 1 Input Monitoring.
uint32_t eg_allowed(void) {
    return (AXIsProcessTrusted() ? 1u : 0) | (CGPreflightListenEventAccess() ? 2u : 0);
}

void eg_ask(uint32_t which) {
    if (which == 0) {
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES});
    } else {
        CGRequestListenEventAccess();
    }
    NSString *pane = which == 0 ? @"Privacy_Accessibility" : @"Privacy_ListenEvent";
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
        [@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:pane]]];
}

uint32_t eg_login(void) { return SMAppService.mainAppService.status == SMAppServiceStatusEnabled; }

uint32_t eg_set_login(uint32_t on) {
    SMAppService *s = SMAppService.mainAppService;
    return on ? [s registerAndReturnError:nil] : [s unregisterAndReturnError:nil];
}

uint32_t eg_is_dark(void) {
    return [[NSUserDefaults.standardUserDefaults stringForKey:@"AppleInterfaceStyle"] isEqualToString:@"Dark"];
}

uint32_t eg_accent(void) {
    NSColor *c = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return ((uint32_t)(c.redComponent * 255) << 16) | ((uint32_t)(c.greenComponent * 255) << 8) | (uint32_t)(c.blueComponent * 255);
}

void eg_copy(const uint8_t *p, size_t n) {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:str(p, n) forType:NSPasteboardTypeString];
}

// Usable area of the screen under the pointer, in AppKit's bottom-left space, which panels use.
void eg_screen(float *x, float *y, float *w, float *h) {
    NSPoint m = NSEvent.mouseLocation;
    NSScreen *s = NSScreen.mainScreen;
    for (NSScreen *c in NSScreen.screens) if (NSMouseInRect(m, c.frame, NO)) s = c;
    NSRect v = s.visibleFrame;
    *x = (float)v.origin.x; *y = (float)v.origin.y;
    *w = (float)v.size.width; *h = (float)v.size.height;
}
