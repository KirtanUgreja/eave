// Feeds made-up touches to the native half. Run with ./test.sh; it never moves or presses anything.
#define CGSessionCopyCurrentDictionary fake_session
#define CGEventSourceSecondsSinceLastEventType fake_since
#include "edge_mac.m"
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <spawn.h>
#include <sys/socket.h>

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

static void sealed(void) {
    CHECK(!seal("/no/such/home"));
    char dir[] = "/private/tmp/edgeglide-test-XXXXXX";
    CHECK(mkdtemp(dir) != NULL);
    CHECK(seal(dir));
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
    NSString *file = [@(dir) stringByAppendingPathComponent:@"x"];
    CHECK(open(file.fileSystemRepresentation, O_CREAT | O_WRONLY, 0600) < 0 && errno == EPERM);
}

int main(void) {
    @autoreleasepool {
        touches(); locking();
        double now = now_s();
        CHECK(since_typing(now) == 100);
        sealed();
        CHECK(!eg_open((const uint8_t *)"https://example.com", 19));
        CHECK(!eg_open((const uint8_t *)"/no/such/file", 13));
        if (bad) printf("native: %d failed\n", bad); else printf("native: all passed\n");
    }
    return bad != 0;
}
