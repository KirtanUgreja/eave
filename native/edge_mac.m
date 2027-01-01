// The macOS half of Eave: only what Blood cannot reach by itself.
// Touch frames arrive on a private framework thread, go through a small ring, and wake the
// Blood loop through a pipe. Everything else here runs on the main thread, except the event tap.
// At rest nothing here runs: no listeners, no trackpad while no edge needs it, and one timer, which
// rings once a day to look for a newer version.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/hidsystem/ev_keymap.h>
#import <Security/Security.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <os/lock.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <unistd.h>

enum { EV_FRAME = 1, EV_MENU = 2, EV_PICKED = 3, EV_LOOK = 4, EV_FOCUS = 5, EV_NEWS = 6 };

// Mirrors `eave.sys.Event`.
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

uint32_t eg_waiting(void) {
    os_unfair_lock_lock(&g_lock);
    bool any = g_head != g_tail;
    os_unfair_lock_unlock(&g_lock);
    return any;
}

void eg_drain(void) {
    char buf[64];
    while (g_pipe[0] >= 0 && read(g_pipe[0], buf, sizeof buf) > 0) {}
}

// ---- the seal --------------------------------------------------------------------------------------

extern int sandbox_init(const char *profile, uint64_t flags, char **error);

// Has macOS refuse this process any network use, any child process, and any write in the home folder
// outside its own settings, for as long as it runs. It cannot be undone, not even by code that got in.
// An app kept in the home folder may also be written to, so that an update can take its place.
static bool seal(const char *home_dir, const char *app_dir) {
    char home[PATH_MAX], app[PATH_MAX];
    if (!home_dir || !realpath(home_dir, home) || strpbrk(home, "\"\\")) return false;
    NSString *h = @(home), *own = @"";
    if (app_dir && realpath(app_dir, app) && !strpbrk(app, "\"\\") && [@(app) hasSuffix:@".app"])
        own = [NSString stringWithFormat:@" (subpath \"%s\")", app];
    NSString *profile = [NSString stringWithFormat:@"(version 1)(allow default)"
        "(deny network-outbound (remote ip \"*:*\"))(deny network-inbound (local ip \"*:*\"))"
        "(deny network-bind (local ip \"*:*\"))(deny process-exec*)(deny process-fork)"
        "(deny file-write* (subpath \"%@\"))"
        "(allow file-write* (subpath \"%@/Library/Application Support/Eave\")"
        " (subpath \"%@/Library/Caches\") (subpath \"%@/Library/Saved Application State\")%@)", h, h, h, h, own];
    return sandbox_init(profile.UTF8String, 0, NULL) == 0;
}

// ---- pointer hold and typing clock --------------------------------------------------------------

static _Atomic double g_last_frame = 0, g_own_key = -100;
static _Atomic bool g_hold = false;
static CGPoint g_hold_at;
static CFMachPortRef _Atomic g_move_tap;
static CFRunLoopRef _Atomic g_tap_loop;
static CFRunLoopTimerRef _Atomic g_watch;

static double now_s(void) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1e9;
}

// Seconds since a kind of input. macOS keeps this clock, so nothing here ever sees a key.
static double since(CGEventType type) {
    return CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, type);
}

static float since_typing(double now) {
    double ago = since(kCGEventKeyDown);
    // The arrow keys this app presses are not typing.
    return fabs(now - ago - atomic_load(&g_own_key)) < 0.05 ? 100 : (float)ago;
}

static void release_pointer(void) {
    if (!atomic_exchange(&g_hold, false)) return;
    CFMachPortRef tap = atomic_load(&g_move_tap);
    if (tap) CGEventTapEnable(tap, false);
    CGAssociateMouseAndMouseCursorPosition(true);
}

static CGEventRef on_move(CGEventTapProxy p, CGEventType type, CGEventRef e, void *u) {
    (void)p; (void)u;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (atomic_load(&g_hold)) CGEventTapEnable(atomic_load(&g_move_tap), true);
        return e;
    }
    return atomic_load(&g_hold) ? NULL : e;
}

// Runs on the tap thread. The tap is on only while a slide holds the pointer still.
static void make_tap(void) {
    if (atomic_load(&g_move_tap) || !AXIsProcessTrusted()) return;
    CFMachPortRef tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
        CGEventMaskBit(kCGEventMouseMoved), on_move, NULL);
    if (!tap) return;
    CGEventTapEnable(tap, atomic_load(&g_hold));
    CFRunLoopSourceRef s = CFMachPortCreateRunLoopSource(NULL, tap, 0);
    CFRunLoopAddSource(CFRunLoopGetCurrent(), s, kCFRunLoopCommonModes);
    CFRelease(s);
    atomic_store(&g_move_tap, tap);
}

// Permission may arrive while the app runs.
static void want_tap(void) {
    CFRunLoopRef loop = atomic_load(&g_tap_loop);
    if (atomic_load(&g_move_tap) || !loop) return;
    CFRunLoopPerformBlock(loop, kCFRunLoopCommonModes, ^{ make_tap(); });
    CFRunLoopWakeUp(loop);
}

void eg_hold(uint32_t on, float x, float y) {
    if (!on) { release_pointer(); return; }
    g_hold_at = CGPointMake(x, y);
    CGWarpMouseCursorPosition(g_hold_at);
    if (atomic_exchange(&g_hold, true)) return;
    CGAssociateMouseAndMouseCursorPosition(false);
    CFMachPortRef tap = atomic_load(&g_move_tap);
    if (tap) CGEventTapEnable(tap, true); else want_tap();
}

void eg_pointer(float *x, float *y) {
    CGEventRef e = CGEventCreate(NULL);
    CGPoint p = e ? CGEventGetLocation(e) : CGPointZero;
    if (e) CFRelease(e);
    *x = (float)p.x; *y = (float)p.y;
}

static void watch_again(double in_s) {
    CFRunLoopTimerRef w = atomic_load(&g_watch);
    if (w) CFRunLoopTimerSetNextFireDate(w, CFAbsoluteTimeGetCurrent() + in_s);
}

static bool touch_in_use(void);
static void cancel_touch(void);

// Touch frames stop when the trackpad sleeps or unplugs: never leave the pointer frozen or a slide
// unfinished. Armed only while a finger is on an edge.
static void watchdog(CFRunLoopTimerRef t, void *u) {
    (void)t; (void)u;
    if (!touch_in_use()) return;
    double quiet = now_s() - atomic_load(&g_last_frame);
    if (quiet > 0.3) release_pointer();
    if (quiet > 1) cancel_touch(); else watch_again(0.2);
}

static void *tap_thread(void *arg) {
    (void)arg;
    pthread_setname_np("eave.tap");
    @autoreleasepool {
        const double never = 1e10;
        atomic_store(&g_watch, CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + never, never, 0, 0, watchdog, NULL));
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), atomic_load(&g_watch), kCFRunLoopCommonModes);
        make_tap();
        atomic_store(&g_tap_loop, CFRunLoopGetCurrent());
        CFRunLoopRun();
    }
    return NULL;
}

// ---- touch frames -------------------------------------------------------------------------------

// Band widths, left/right/top/bottom, as a share of the trackpad; 0 turns one off.
static _Atomic float g_band[4];
// Bit per corner in use: top left, top right, bottom left, bottom right.
static _Atomic uint32_t g_corners;
static _Atomic float g_corner_w, g_corner_h;
// The Edges page is open; this app is in front.
static bool g_live, g_focus;
static _Atomic bool g_show;  // both, so the whole trackpad is drawn as it is touched
static bool g_dark, g_away;  // the screens sleep; another user is logged in
static _Atomic bool g_locked;

static void sync_devices(void);

void eg_bands(float l, float r, float t, float b, uint32_t live) {
    atomic_store(&g_band[0], l); atomic_store(&g_band[1], r);
    atomic_store(&g_band[2], t); atomic_store(&g_band[3], b);
    g_live = live != 0;
    want_tap();
    sync_devices();
}

void eg_corners(uint32_t mask, float w, float h) {
    atomic_store(&g_corner_w, w); atomic_store(&g_corner_h, h);
    atomic_store(&g_corners, mask);
}

static bool screen_locked(void) {
    CFDictionaryRef d = CGSessionCopyCurrentDictionary();
    if (!d) return true;  // no session of our own to act in
    CFTypeRef v = CFDictionaryGetValue(d, CFSTR("CGSSessionScreenIsLocked"));
    bool on = v && CFGetTypeID(v) == CFBooleanGetTypeID() ? CFBooleanGetValue(v) : v != NULL;
    CFRelease(d);
    return on;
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

static os_unfair_lock g_touch_lock = OS_UNFAIR_LOCK_INIT;
// The touch in progress. `sending` from an edge until the lift; `muted` once more fingers join.
static struct { MTDeviceRef dev; int32_t id; bool down, sending, muted, wide; float key_ago, move_ago; double sent; } st;

static bool touch_in_use(void) {
    os_unfair_lock_lock(&g_touch_lock);
    bool on = st.sending && !st.wide;
    os_unfair_lock_unlock(&g_touch_lock);
    return on;
}

// Ends a touch whose lift will never arrive, without committing it.
static void cancel_touch(void) {
    os_unfair_lock_lock(&g_touch_lock);
    bool tell = st.sending;
    st.down = st.sending = false;
    os_unfair_lock_unlock(&g_touch_lock);
    if (!tell) return;
    push((EgEvent){.kind = EV_FRAME, .fingers = 2});
    push((EgEvent){.kind = EV_FRAME});
}

static int on_frame(MTDeviceRef dev, MTTouch *touches, int n, double ts, int frame) {
    (void)frame;
    // One finger that began in a band is the only thing worth waking the app for.
    int down = 0;
    MTTouch *f = NULL, *same = NULL;
    for (int i = 0; i < n; i++) {
        if (touches[i].state != 4 && touches[i].state != 5) continue;
        down++;
        if (!f) f = &touches[i];
        if (touches[i].identifier == st.id) same = &touches[i];
    }
    EgEvent e = {.kind = EV_FRAME, .fingers = (uint32_t)down, .t = ts};
    bool send = false, landed = false;
    double now = now_s();
    os_unfair_lock_lock(&g_touch_lock);
    if (st.down && st.dev != dev && down == 0) { os_unfair_lock_unlock(&g_touch_lock); return 0; }
    atomic_store(&g_last_frame, now);
    if (down == 0) {
        // Always told, or the app would take the next touch for this one.
        send = st.sending;
        st.down = st.sending = false;
        if (send) e.move_ago = (float)fmin(since(kCGEventLeftMouseDown), since(kCGEventRightMouseDown));  // pressed in?
    } else {
        if (!st.down || st.dev != dev) {
            float x = f->normalized.pos.x, y = f->normalized.pos.y;
            bool edge = in_band(x, y);
            st.down = true;
            st.dev = dev;
            st.id = f->identifier;
            st.muted = false;
            st.wide = !edge;
            st.sent = 0;
            st.sending = (edge || atomic_load(&g_show)) && !atomic_load(&g_locked) && !screen_locked();
            if (st.sending) { st.key_ago = since_typing(now); st.move_ago = (float)since(kCGEventMouseMoved); }
            landed = st.sending && edge;
            same = f;
        }
        // Another finger, or one that took the first one's place, makes it something else.
        if (!same) { same = f; if (down < 2) e.fingers = 2; }
        send = st.sending && !st.muted;
        if (e.fingers > 1) st.muted = true;
        // Only drawing the finger needs far fewer frames than following a slide.
        if (send && st.wide && e.fingers == 1) {
            send = atomic_load(&g_show) && now - st.sent >= 1.0 / 30;
            if (send) st.sent = now;
        }
        e.touch = (uint32_t)st.id;
        e.x = same->normalized.pos.x;
        e.y = same->normalized.pos.y;
        e.key_ago = st.key_ago;
        e.move_ago = st.move_ago;
    }
    os_unfair_lock_unlock(&g_touch_lock);
    if (landed) watch_again(0.2);
    if (send) {
        CGEventFlags fl = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
        e.mods = ((fl & kCGEventFlagMaskShift) ? 1u : 0) | ((fl & kCGEventFlagMaskControl) ? 2u : 0) |
                 ((fl & kCGEventFlagMaskAlternate) ? 4u : 0) | ((fl & kCGEventFlagMaskCommand) ? 8u : 0) |
                 ((fl & kCGEventFlagMaskSecondaryFn) ? 16u : 0);
        push(e);
    }
    return 0;
}

static CFArrayRef g_devices;  // open while not NULL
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
    release_pointer();
    cancel_touch();
}

// Counts the trackpads, and starts listening to them if asked.
static void find_devices(bool listen) {
    if (!mt.list) return;
    close_devices();
    g_device_count = 0;
    CFArrayRef all = mt.list();
    for (CFIndex i = 0; all && i < CFArrayGetCount(all); i++) {
        MTDeviceRef d = (MTDeviceRef)CFArrayGetValueAtIndex(all, i);
        int w = 0, h = 0;
        if (mt.surface) mt.surface(d, &w, &h);
        if (w <= h) continue;  // a Magic Mouse is taller than wide
        if (listen) mt.add(d, on_frame);
        if (!listen || mt.start(d, 0) == 0) g_device_count++;
    }
    if (listen) g_devices = all; else if (all) CFRelease(all);
}

static bool devices_wanted(void) {
    if (g_dark || g_away || atomic_load(&g_locked)) return false;
    if (atomic_load(&g_show) || atomic_load(&g_corners)) return true;
    for (int i = 0; i < 4; i++) if (atomic_load(&g_band[i]) > 0) return true;
    return false;
}

// Lets go of the trackpad whenever no touch could matter: paused, locked, asleep, or every edge off.
static void sync_devices(void) {
    atomic_store(&g_show, g_live && g_focus);
    bool want = devices_wanted();
    if (want && !g_devices) find_devices(true);
    if (!want) close_devices();
}

uint32_t eg_devices(void) { return g_device_count; }

static void reopen_soon(void) {
    static uint64_t gen;
    uint64_t mine = ++gen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (mine != gen) return;
        find_devices(devices_wanted());
        push((EgEvent){.kind = EV_LOOK});
    });
}

static void on_plug(void *u, io_iterator_t it) {
    (void)u;
    io_object_t o;
    while ((o = IOIteratorNext(it))) IOObjectRelease(o);
    reopen_soon();
}

// These reach an app that is not in front only when asked to arrive at once.
static void on_lock(CFNotificationCenterRef c, void *u, CFStringRef name, const void *o, CFDictionaryRef i) {
    (void)c; (void)u; (void)o; (void)i;
    // Any app can send this, so an unlock is believed only when macOS agrees.
    bool locked = CFEqual(name, CFSTR("com.apple.screenIsLocked")) || screen_locked();
    atomic_store(&g_locked, locked);
    sync_devices();
    static int tries;
    if (!locked) { tries = 0; return; }
    if (CFEqual(name, CFSTR("com.apple.screenIsLocked")) || ++tries > 5) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        on_lock(NULL, NULL, CFSTR("com.apple.screenIsUnlocked"), NULL, NULL);
    });
}

static void on_theme(CFNotificationCenterRef c, void *u, CFStringRef name, const void *o, CFDictionaryRef i) {
    (void)c; (void)u; (void)name; (void)o; (void)i;
    push((EgEvent){.kind = EV_LOOK});
}

static void note_state(NSNotificationCenter *c, NSNotificationName name, bool *flag, bool value) {
    [c addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        (void)n;
        *flag = value;
        sync_devices();
        if (flag == &g_focus) push((EgEvent){.kind = EV_FOCUS, .touch = value});
    }];
}

int32_t eg_start(void) {
    if (g_pipe[0] >= 0) return g_pipe[0];
    if (!seal(getenv("HOME"), NSBundle.mainBundle.bundlePath.fileSystemRepresentation)) NSLog(@"Eave could not seal itself off from the network");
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
    find_devices(false);  // `eg_bands` opens them once an edge needs it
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
    note_state(NSWorkspace.sharedWorkspace.notificationCenter, NSWorkspaceScreensDidSleepNotification, &g_dark, true);
    note_state(NSWorkspace.sharedWorkspace.notificationCenter, NSWorkspaceScreensDidWakeNotification, &g_dark, false);
    note_state(NSWorkspace.sharedWorkspace.notificationCenter, NSWorkspaceSessionDidResignActiveNotification, &g_away, true);
    note_state(NSWorkspace.sharedWorkspace.notificationCenter, NSWorkspaceSessionDidBecomeActiveNotification, &g_away, false);
    note_state(NSNotificationCenter.defaultCenter, NSApplicationDidBecomeActiveNotification, &g_focus, true);
    note_state(NSNotificationCenter.defaultCenter, NSApplicationDidResignActiveNotification, &g_focus, false);
    CFNotificationCenterRef dc = CFNotificationCenterGetDistributedCenter();
    CFNotificationSuspensionBehavior now = CFNotificationSuspensionBehaviorDeliverImmediately;
    CFNotificationCenterAddObserver(dc, NULL, on_lock, CFSTR("com.apple.screenIsLocked"), NULL, now);
    CFNotificationCenterAddObserver(dc, NULL, on_lock, CFSTR("com.apple.screenIsUnlocked"), NULL, now);
    CFNotificationCenterAddObserver(dc, NULL, on_theme, CFSTR("AppleInterfaceThemeChangedNotification"), NULL, now);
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
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
        if (!up) atomic_store(&g_own_key, now_s());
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
    if (pid <= 0) return;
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

// ---- a newer version ----------------------------------------------------------------------------------
//
// This process can never go online, so a small app inside this one does it (updates_mac.m). The two share
// one folder: this one may leave a note there, the other leaves what it found and ends. Nothing in that
// folder is believed until it is checked here.

#define HELPER "io.github.kirtanugreja.eave.updates"
// Only this project's certificate makes an app that macOS takes for this one. install.sh asks for the same.
#define OURS @"identifier \"io.github.kirtanugreja.eave\" and certificate leaf = H\"9e5e5278e3bb525d8df7adde44db96e3adb0c33b\""

// What an EV_NEWS says, in `touch`. Mirrors `State.heard`.
enum { NEWS_CURRENT, NEWS_NEWER, NEWS_UNHEARD, NEWS_PLACED, NEWS_UNFETCHED, NEWS_REFUSED, NEWS_STUCK, NEWS_OLD_MACOS };

static NSString *g_newest = @"";   // the version on GitHub, while it is newer than this one
static bool g_out;                 // the helper is on an errand
static dispatch_source_t g_look;   // rings when it is time to ask again; NULL while that is turned off
static double g_retry = 15;

static NSString *my_version(void) { return NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"]; }

// Three numbers, such as 0.10.2, and nothing else.
static bool is_version(NSString *v) {
    return v.length && [v rangeOfString:@"^[0-9]{1,4}(\\.[0-9]{1,4}){2}$" options:NSRegularExpressionSearch].length == v.length;
}

static bool is_newer(NSString *a, NSString *b) {
    return is_version(a) && is_version(b) && [a compare:b options:NSNumericSearch] == NSOrderedDescending;
}

// What is wrong with the app at `u`, or NEWS_PLACED if it may take this one's place: it is whole, signed as
// `rule` asks, newer than `mine`, and able to run on this macOS.
static uint32_t judge(NSURL *u, NSString *mine, NSString *rule) {
    SecStaticCodeRef code = NULL;
    SecRequirementRef signer = NULL;
    bool ok = SecRequirementCreateWithString((__bridge CFStringRef)rule, kSecCSDefaultFlags, &signer) == errSecSuccess
        && SecStaticCodeCreateWithPath((__bridge CFURLRef)u, kSecCSDefaultFlags, &code) == errSecSuccess
        && SecStaticCodeCheckValidity(code, kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode, signer) == errSecSuccess;
    if (code) CFRelease(code);
    if (signer) CFRelease(signer);
    if (!ok) return NEWS_REFUSED;
    NSDictionary *about = [NSDictionary dictionaryWithContentsOfURL:[u URLByAppendingPathComponent:@"Contents/Info.plist"] error:nil];
    NSArray<NSString *> *least = [about[@"LSMinimumSystemVersion"] componentsSeparatedByString:@"."];
    NSOperatingSystemVersion os = {.majorVersion = least.firstObject.integerValue, .minorVersion = least.count > 1 ? least[1].integerValue : 0};
    if (!is_newer(about[@"CFBundleShortVersionString"], mine)) return NEWS_REFUSED;
    return [NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:os] ? NEWS_PLACED : NEWS_OLD_MACOS;
}

// Puts the app at `there` in the place of the one at `here`. What is checked is a copy, and the copy is what
// is used. The two change places in one step, so there is a whole app at `here` whatever happens.
static uint32_t replace_app(NSURL *here, NSURL *there, NSString *mine, NSString *rule) {
    NSFileManager *f = NSFileManager.defaultManager;
    if (![f fileExistsAtPath:there.path]) return NEWS_UNFETCHED;
    NSURL *room = [f URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:here create:YES error:nil];
    if (!room) return NEWS_STUCK;
    NSURL *copy = [room URLByAppendingPathComponent:here.lastPathComponent];
    uint32_t said = NEWS_STUCK;
    if ([f copyItemAtURL:there toURL:copy error:nil]) {
        said = judge(copy, mine, rule);
        if (said == NEWS_PLACED && renamex_np(copy.fileSystemRepresentation, here.fileSystemRepresentation, RENAME_SWAP) != 0) said = NEWS_STUCK;
    }
    [f removeItemAtURL:room error:nil];
    return said;
}

// Starts the helper, and calls `back` with the shared folder once it has ended.
static void send_helper(bool fetch, void (^back)(NSURL *box)) {
    NSFileManager *f = NSFileManager.defaultManager;
    NSURL *box = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/" HELPER]];
    [f removeItemAtURL:box error:nil];
    [f createDirectoryAtURL:box withIntermediateDirectories:YES attributes:nil error:nil];
    // macOS drops the arguments a sealed process gives an app it opens, so the errand is a note.
    if (fetch) [NSData.data writeToURL:[box URLByAppendingPathComponent:@"fetch"] atomically:NO];
    g_out = true;
    __block bool over = false, began = false;
    void (^done)(void) = ^{
        if (over) return;
        over = true;
        g_out = false;
        back(box);
        [f removeItemAtURL:box error:nil];
    };
    NSWorkspaceOpenConfiguration *c = [NSWorkspaceOpenConfiguration configuration];
    c.activates = c.addsToRecentItems = c.promptsUserIfNeeded = NO;
    c.createsNewApplicationInstance = YES;
    NSURL *helper = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers/Updates.app"];
    // If macOS holds the helper back it may never answer, and the update must not wait for ever.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (!began) done(); });
    [NSWorkspace.sharedWorkspace openApplicationAtURL:helper configuration:c completionHandler:^(NSRunningApplication *a, NSError *e) {
        (void)e;
        dispatch_async(dispatch_get_main_queue(), ^{ began = true; });
        // It may have ended by now, or never have started.
        if (a.processIdentifier <= 0) { dispatch_async(dispatch_get_main_queue(), done); return; }
        dispatch_source_t end = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)a.processIdentifier,
            DISPATCH_PROC_EXIT, dispatch_get_main_queue());
        dispatch_source_set_event_handler(end, ^{ dispatch_source_cancel(end); done(); });
        dispatch_resume(end);
    }];
}

// By the clock on the wall, so that a day asleep is a day.
static void look_in(double seconds) {
    if (!g_look) return;
    dispatch_source_set_timer(g_look, dispatch_walltime(NULL, (int64_t)(seconds * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER,
        (uint64_t)(seconds * NSEC_PER_SEC / 10));
}

// Asks GitHub for the newest version's number. An EV_NEWS follows.
void eg_check(void) {
    if (g_out) return;
    send_helper(false, ^(NSURL *box) {
        NSString *v = [NSString stringWithContentsOfURL:[box URLByAppendingPathComponent:@"newest"] encoding:NSUTF8StringEncoding error:nil];
        bool heard = is_version(v);
        // Offline, most likely: soon again, then less and less often, but at least every hour.
        look_in(heard ? 24 * 3600 : g_retry);
        g_retry = heard ? 15 : fmin(g_retry * 4, 3600);
        if (heard) g_newest = is_newer(v, my_version()) ? v : @"";
        push((EgEvent){.kind = EV_NEWS, .touch = !heard ? NEWS_UNHEARD : g_newest.length ? NEWS_NEWER : NEWS_CURRENT});
    });
}

// Looks for a newer version now and once a day, or stops.
void eg_updates(uint32_t on) {
    if (!on == !g_look) return;
    if (!on) { dispatch_source_cancel(g_look); g_look = NULL; return; }
    g_look = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(g_look, ^{ eg_check(); });
    look_in(2);
    dispatch_resume(g_look);
}

uint32_t eg_newest(uint8_t *out, size_t cap) { return give(g_newest, out, cap); }

// Fetches the newest version and puts it in this one's place. An EV_NEWS says how that went.
void eg_update(void) {
    if (g_out) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ eg_update(); });
        return;
    }
    send_helper(true, ^(NSURL *box) {
        push((EgEvent){.kind = EV_NEWS, .touch = replace_app(NSBundle.mainBundle.bundleURL, [box URLByAppendingPathComponent:@"Eave.app"], my_version(), OURS)});
    });
}

// Opens the app now in this one's place, then quits this one.
void eg_reopen(void) {
    NSWorkspaceOpenConfiguration *c = [NSWorkspaceOpenConfiguration configuration];
    c.createsNewApplicationInstance = YES;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:NSBundle.mainBundle.bundleURL configuration:c completionHandler:^(NSRunningApplication *a, NSError *e) {
        (void)a;
        if (!e) push((EgEvent){.kind = EV_MENU, .touch = 3});
    }];
}

// Where this app is, for its own icon.
uint32_t eg_bundle(uint8_t *out, size_t cap) { return give(NSBundle.mainBundle.bundlePath, out, cap); }

// The interface draws icons by itself on macOS.
uint32_t eg_icon(const uint8_t *p, size_t n, uint32_t side, uint8_t *out, size_t cap) {
    (void)p; (void)n; (void)side; (void)out; (void)cap;
    return 0;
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

// Menu tags: 1 settings, 2 gestures on or off, 3 quit, 4 guided tour, 5 update.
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
    }
    if (!shown) {
        if (g_item) { [NSStatusBar.systemStatusBar removeStatusItem:g_item]; g_item = nil; }
        return;
    }
    if (!g_item) {
        g_item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        NSMenu *m = [NSMenu new];
        NSArray *titles = @[@"Update", @"Settings…", @"Guided Tour", @"Gestures", @"Quit Eave"];
        for (NSUInteger i = 0; i < titles.count; i++) {
            if (i == 4) [m addItem:NSMenuItem.separatorItem];
            NSMenuItem *it = [m addItemWithTitle:titles[i] action:@selector(pick:) keyEquivalent:@[@"", @",", @"", @"", @"q"][i]];
            it.target = g_menu;
            it.tag = (NSInteger[]){5, 1, 4, 2, 3}[i];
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
    im.accessibilityDescription = @"Eave";
    im.template = YES;
    g_item.button.image = im;
    g_item.button.appearsDisabled = !active;
    [g_item.menu itemWithTag:2].state = active ? NSControlStateValueOn : NSControlStateValueOff;
    [g_item.menu itemWithTag:5].hidden = !g_newest.length;
    [g_item.menu itemWithTag:5].title = [@"Update to Eave " stringByAppendingString:g_newest];
}

static NSWindow *settings_window(void) {
    for (NSWindow *w in NSApp.windows) if ((w.styleMask & NSWindowStyleMaskTitled) && [w.title isEqualToString:@"Eave"]) return w;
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

// Keeps the card that offers an update off other apps' full-screen spaces. It can wait until you are back.
void eg_card(void) {
    for (NSWindow *w in NSApp.windows) if ([w.title isEqualToString:@"Eave update"])
        w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle;
}

void eg_front(void) { [NSApp activateIgnoringOtherApps:YES]; }

uint32_t eg_allowed(void) { return AXIsProcessTrusted(); }

void eg_ask(void) {
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES});
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
        @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

uint32_t eg_login(void) { return SMAppService.mainAppService.status == SMAppServiceStatusEnabled; }

uint32_t eg_set_login(uint32_t on) {
    SMAppService *s = SMAppService.mainAppService;
    return on ? [s registerAndReturnError:nil] : [s unregisterAndReturnError:nil];
}

uint32_t eg_is_dark(void) {
    return [[NSUserDefaults.standardUserDefaults stringForKey:@"AppleInterfaceStyle"] isEqualToString:@"Dark"];
}

uint32_t eg_calm(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }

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
