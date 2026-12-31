// Feeds made-up touches to the native half. Run with ./test.sh; it never moves or presses anything.
#define CGSessionCopyCurrentDictionary fake_session
#define CGEventSourceSecondsSinceLastEventType fake_since
#include "edge_mac.m"
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <fcntl.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>

static bool f_locked;
CFDictionaryRef fake_session(void) {
    return CFBridgingRetain(f_locked ? @{@"CGSSessionScreenIsLocked": @YES} : @{@"kCGSSessionOnConsoleKey": @YES});
}
CFTimeInterval fake_since(CGEventSourceStateID s, CGEventType t) { (void)s; (void)t; return 100; }

static int bad;
#define CHECK(x) do { if (!(x)) { bad++; printf("FAILED line %d: %s\n", __LINE__, #x); } } while (0)

static MTDeviceRef dev = (MTDeviceRef)1;
static MTTouch at(int id, float x, float y) { MTTouch t = {.identifier = id, .state = 4}; t.normalized.pos = (MTPoint){x, y}; return t; }
static void none(void) { on_frame(dev, NULL, 0, 0, 0); }
static void one(int id, float x, float y) { MTTouch t = at(id, x, y); on_frame(dev, &t, 1, 0, 0); }
static void two(int a, int b) { MTTouch t[2] = {at(a, 0.97f, 0.5f), at(b, 0.5f, 0.5f)}; on_frame(dev, t, 2, 0, 0); }
// Empties the queue; writes each event's finger count, such as "1120".
static const char *got(void) {
    static char s[RING + 1]; size_t n = 0; EgEvent e;
    while (eg_next(&e)) s[n++] = e.kind == EV_FRAME ? (char)('0' + e.fingers) : 'x';
    s[n] = 0; return s;
}

static void touches(void) {
    eg_bands(0.09f, 0.09f, 0, 0, 0);
    one(1, 0.5f, 0.5f); one(1, 0.97f, 0.5f); none();
    CHECK(!strcmp(got(), ""));  // began in the middle
    one(1, 0.97f, 0.5f); one(1, 0.97f, 0.6f); none();
    CHECK(!strcmp(got(), "110"));
    one(1, 0.97f, 0.5f); two(1, 2); two(1, 2); one(1, 0.97f, 0.5f); none();
    CHECK(!strcmp(got(), "120"));  // the lift always arrives
    one(1, 0.97f, 0.5f); one(2, 0.97f, 0.9f); one(2, 0.97f, 0.95f); none();
    CHECK(!strcmp(got(), "120"));  // another finger took its place: no jump
    one(1, 0.97f, 0.5f); cancel_touch(); cancel_touch();
    CHECK(!strcmp(got(), "120") && !touch_in_use());
    none(); CHECK(!strcmp(got(), ""));
    g_show = true;
    for (int i = 0; i < 50; i++) one(1, 0.5f, 0.5f);
    none();
    CHECK(strlen(got()) <= 4);  // drawing the finger is rationed
    g_show = false;
    for (int i = 0; i < 1000; i++) one(1, 0.97f, 0.5f);
    none();
    CHECK(strlen(got()) == RING);
}

static void locking(void) {
    f_locked = true;
    one(1, 0.97f, 0.5f); one(1, 0.97f, 0.6f); none();
    CHECK(!strcmp(got(), ""));  // even before the news of the lock arrives
    on_lock(NULL, NULL, CFSTR("com.apple.screenIsLocked"), NULL, NULL);
    CHECK(!devices_wanted());
    on_lock(NULL, NULL, CFSTR("com.apple.screenIsUnlocked"), NULL, NULL);
    CHECK(!devices_wanted());  // a false "unlocked" is not believed
    f_locked = false;
    on_lock(NULL, NULL, CFSTR("com.apple.screenIsUnlocked"), NULL, NULL);
    CHECK(devices_wanted());
    g_dark = true; CHECK(!devices_wanted()); g_dark = false;
    eg_bands(0, 0, 0, 0, 0); CHECK(!devices_wanted());
    eg_corners(1, 0.13f, 0.21f); CHECK(devices_wanted()); eg_corners(0, 0, 0);
    g_focus = true; eg_bands(0, 0, 0, 0, 1); CHECK(devices_wanted());
    g_focus = false; sync_devices(); CHECK(!devices_wanted());
}

// A small app, signed for this Mac only. Returns where it is.
static NSURL *made(NSString *dir, NSString *name, NSString *version, NSString *os) {
    NSURL *app = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:name]], *in = [app URLByAppendingPathComponent:@"Contents/MacOS"];
    NSFileManager *f = NSFileManager.defaultManager;
    [f createDirectoryAtURL:in withIntermediateDirectories:YES attributes:nil error:nil];
    [f copyItemAtPath:@"/usr/bin/true" toPath:[in.path stringByAppendingPathComponent:@"t"] error:nil];
    [@{@"CFBundleIdentifier": @"test.eave", @"CFBundleExecutable": @"t", @"CFBundlePackageType": @"APPL",
       @"CFBundleShortVersionString": version, @"LSMinimumSystemVersion": os} writeToURL:[app URLByAppendingPathComponent:@"Contents/Info.plist"] error:nil];
    pid_t p; char *args[] = {"/usr/bin/codesign", "-fs", "-", (char *)app.fileSystemRepresentation, NULL};
    posix_spawn_file_actions_t quiet; posix_spawn_file_actions_init(&quiet); posix_spawn_file_actions_addopen(&quiet, 2, "/dev/null", O_WRONLY, 0);
    CHECK(posix_spawn(&p, args[0], &quiet, NULL, args, NULL) == 0); waitpid(p, NULL, 0);
    return app;
}
static NSString *version_at(NSURL *app) {
    return [NSDictionary dictionaryWithContentsOfURL:[app URLByAppendingPathComponent:@"Contents/Info.plist"] error:nil][@"CFBundleShortVersionString"];
}

static void versions(void) {
    CHECK(is_newer(@"0.10.0", @"0.9.9") && is_newer(@"1.0.0", @"0.99.99") && is_newer(@"0.4.1", @"0.4.0"));
    CHECK(!is_newer(@"0.4.0", @"0.4.0") && !is_newer(@"0.3.0", @"0.4.0") && !is_newer(@"0.5.0", nil) && !is_newer(nil, @"0.4.0"));
    NSArray *odd = @[@"", @"0.5", @"v0.5.0", @"0.5.0\n", @"0.5.0-beta", @"0.5.0.1", @"99999.0.0", @"0.5.0 <b>", @"../../x"];
    for (NSString *v in odd) CHECK(!is_version(v));
}

// The project's own signature cannot be made here, so these apps are held to a rule they can meet.
static NSString *const THEIRS = @"identifier \"test.eave\"";
static void replacing(NSString *home, NSURL *here) {
    NSURL *next = made(home, @"Next.app", @"0.5.0", @"15.0"), *bent = made(home, @"Bent.app", @"0.5.0", @"15.0");
    [@"x" writeToURL:[bent URLByAppendingPathComponent:@"Contents/extra"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
    CHECK(replace_app(here, [NSURL fileURLWithPath:[home stringByAppendingPathComponent:@"Gone.app"]], @"0.4.0", THEIRS) == NEWS_UNFETCHED);
    CHECK(replace_app(here, next, @"0.4.0", OURS) == NEWS_REFUSED);                                       // signed by someone else
    CHECK(replace_app(here, bent, @"0.4.0", THEIRS) == NEWS_REFUSED);                                     // changed since it was signed
    CHECK(replace_app(here, made(home, @"Old.app", @"0.3.0", @"15.0"), @"0.4.0", THEIRS) == NEWS_REFUSED);
    CHECK(replace_app(here, made(home, @"Same.app", @"0.4.0", @"15.0"), @"0.4.0", THEIRS) == NEWS_REFUSED);  // or it would offer it for ever
    CHECK(replace_app(here, made(home, @"Far.app", @"0.5.0", @"99.0"), @"0.4.0", THEIRS) == NEWS_OLD_MACOS);
    chmod(home.fileSystemRepresentation, 0500);
    CHECK(replace_app(here, next, @"0.4.0", THEIRS) == NEWS_STUCK);                                       // not allowed to write there
    chmod(home.fileSystemRepresentation, 0700);
    CHECK([version_at(here) isEqual:@"0.4.0"]);  // after all that, still the one that was there
    CHECK(replace_app(here, next, @"0.4.0", THEIRS) == NEWS_PLACED && [version_at(here) isEqual:@"0.5.0"]);
}

static void sealed(NSString *home) {
    NSURL *here = made(home, @"Here.app", @"0.4.0", @"15.0"), *later = made(home, @"Later.app", @"0.6.0", @"15.0");
    replacing(home, here);
    CHECK(!seal("/no/such/home", NULL));
    CHECK(seal(home.fileSystemRepresentation, here.fileSystemRepresentation));
    // Even in the home folder the app can still be replaced, though nothing beside it can be written to.
    CHECK(replace_app(here, later, @"0.5.0", THEIRS) == NEWS_PLACED && [version_at(here) isEqual:@"0.6.0"]);
    struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(9), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    int s = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(connect(s, (void *)&a, sizeof a) != 0 && errno == EPERM); close(s);
    struct sockaddr_in6 b = {.sin6_family = AF_INET6, .sin6_port = htons(9), .sin6_addr = IN6ADDR_LOOPBACK_INIT};
    s = socket(AF_INET6, SOCK_STREAM, 0);
    CHECK(connect(s, (void *)&b, sizeof b) != 0 && errno == EPERM); close(s);
    s = socket(AF_INET, SOCK_DGRAM, 0);
    CHECK(sendto(s, "x", 1, 0, (void *)&a, sizeof a) < 0 && errno == EPERM);
    CHECK(bind(s, (void *)&a, sizeof a) != 0 && errno == EPERM); close(s);
    pid_t p; char *args[] = {"/usr/bin/true", NULL};
    CHECK(posix_spawn(&p, args[0], NULL, NULL, args, NULL) == EPERM);
    NSString *file = [home stringByAppendingPathComponent:@"x"];
    CHECK(open(file.fileSystemRepresentation, O_CREAT | O_WRONLY, 0600) < 0 && errno == EPERM);
}

// Works in the folder it is given, which test.sh throws away.
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2) return 2;
        touches(); locking(); versions();
        double now = now_s();
        CHECK(since_typing(now) == 100);
        sealed(@(argv[1]));
        CHECK(!eg_open((const uint8_t *)"https://example.com", 19));
        CHECK(!eg_open((const uint8_t *)"/no/such/file", 13));
        if (bad) printf("native: %d failed\n", bad); else printf("native: all passed\n");
    }
    return bad != 0;
}
