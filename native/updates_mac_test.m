// Checks that the helper which goes online can do nothing else. Run with ./test.sh; it never goes online itself.
#define EAVE_TEST
#include "updates_mac.m"
#include <errno.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>

static int bad;
#define CHECK(x) do { if (!(x)) { bad++; printf("FAILED line %d: %s\n", __LINE__, #x); } } while (0)

static bool can_read(NSString *p) { return [NSData dataWithContentsOfFile:p] != nil; }
static bool can_write(NSString *p) { return [@"x" writeToFile:p atomically:NO encoding:NSUTF8StringEncoding error:nil]; }

// Runs a program and waits for it. True if it was allowed to start and went well.
static bool runs(NSString *program, NSString *from, NSString *to) {
    char *args[] = {(char *)program.fileSystemRepresentation, (char *)from.fileSystemRepresentation, (char *)to.fileSystemRepresentation, NULL};
    pid_t p; int status = 1;
    return posix_spawn(&p, args[0], NULL, NULL, args, NULL) == 0 && waitpid(p, &status, 0) == p && status == 0;
}

// Works in the folder it is given, which test.sh throws away.
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2) return 2;
        (void)look; (void)fetch;  // these go online
        CHECK([tag_in(@"https://github.com/a/b/releases/tag/v0.10.2") isEqualToString:@"0.10.2"]);
        CHECK(!tag_in(@"https://github.com/a/b/releases"));  // nothing released yet
        CHECK(!tag_in(nil));

        NSString *home = @(argv[1]), *diary = [home stringByAppendingPathComponent:@"diary"], *new = [home stringByAppendingPathComponent:@"new"];
        NSString *box = [home stringByAppendingPathComponent:@"box"], *found = [box stringByAppendingPathComponent:@"newest"];
        NSString *app = [home stringByAppendingPathComponent:@"Own.app"], *part = [app stringByAppendingPathComponent:@"part"];
        CHECK(mkdir(box.fileSystemRepresentation, 0700) == 0 && mkdir(app.fileSystemRepresentation, 0700) == 0);
        CHECK(can_write(diary) && can_read(diary) && can_write(part) && runs(@"/bin/cp", diary, new));
        CHECK(!seal("/no/such/home", box.fileSystemRepresentation, argv[1]) && !seal(argv[1], "/no/such/box", argv[1]));
        CHECK(seal(argv[1], box.fileSystemRepresentation, app.fileSystemRepresentation));

        CHECK(!can_read(diary) && !can_write(diary));
        CHECK(can_read(part) && !can_write(part));
        CHECK(!can_write([NSTemporaryDirectory() stringByAppendingPathComponent:@"eave-test"]));
        CHECK(can_write(found) && can_read(found));
        CHECK(!runs(@"/bin/cp", found, [box stringByAppendingPathComponent:@"copy"]));
        // The unzipper is held to the same.
        CHECK(runs(@"/usr/bin/ditto", found, [box stringByAppendingPathComponent:@"copy"]));
        freopen("/dev/null", "r", stderr);
        CHECK(!runs(@"/usr/bin/ditto", diary, [box stringByAppendingPathComponent:@"diary"]));
        CHECK(!runs(@"/usr/bin/ditto", found, new));
        if (bad) printf("helper: %d failed\n", bad); else printf("helper: all passed\n");
    }
    return bad != 0;
}
