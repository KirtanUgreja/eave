// Eave's only way online: a small app inside Eave.app, with nothing to see.
//
// Eave holds the Accessibility permission, so macOS refuses it every connection (`seal` in edge_mac.m).
// macOS starts this as an app of its own, which is why it has none of Eave's permissions. It does one
// errand and ends: it asks GitHub for the newest version's number or, if Eave left a note called
// "fetch", brings that version. The two share one folder. Eave trusts nothing it finds there: it reads
// a number, or checks a signature.
#import <Foundation/Foundation.h>
#include <stdlib.h>
#include <unistd.h>

#define RELEASES "https://github.com/KirtanUgreja/eave/releases/latest"

extern int sandbox_init(const char *profile, uint64_t flags, char **error);

// Has macOS keep this process from reading the home folder, from writing anywhere but `box`, and from
// starting anything but the unzipper, which is held to the same.
static bool seal(const char *home_dir, const char *box_dir, const char *app_dir) {
    char home[PATH_MAX], box[PATH_MAX], app[PATH_MAX];
    if (!home_dir || !realpath(home_dir, home) || !realpath(box_dir, box) || !realpath(app_dir, app)) return false;
    if (strpbrk(home, "\"\\") || strpbrk(box, "\"\\") || strpbrk(app, "\"\\")) return false;
    // It may be kept in the home folder itself, and still has to read its own parts.
    NSString *own = [@(app) hasSuffix:@".app"] ? [NSString stringWithFormat:@" (subpath \"%s\")", app] : @"";
    NSString *profile = [NSString stringWithFormat:@"(version 1)(allow default)"
        "(deny file-read-data (subpath \"%s\"))(allow file-read-data (subpath \"%s\")%@)"
        "(deny file-write*)(allow file-write* (subpath \"%s\"))"
        "(deny process-exec*)(allow process-exec (literal \"/usr/bin/ditto\"))", home, box, own, box];
    return sandbox_init(profile.UTF8String, 0, NULL) == 0;
}

// The number in ".../releases/tag/v1.2.3", which is where GitHub sends whoever asks for the latest release.
static NSString *tag_in(NSString *address) {
    NSRange r = [address rangeOfString:@"/releases/tag/v"];
    return r.length ? [address substringFromIndex:NSMaxRange(r)] : nil;
}

@interface Errand : NSObject <NSURLSessionTaskDelegate>
@end
@implementation Errand
// The number is in the address itself, so that page is never loaded.
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r
        newRequest:(NSURLRequest *)next completionHandler:(void (^)(NSURLRequest *))go {
    (void)s; (void)t; (void)r;
    go(tag_in(next.URL.absoluteString) ? nil : next);
}
@end

// Asks for `address` and waits. It says nothing about you: no cookies, nothing kept, and not even your language.
static NSData *ask(NSString *address, NSString *method, double most, NSHTTPURLResponse **answer) {
    NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    c.HTTPAdditionalHeaders = @{@"User-Agent": @"Eave", @"Accept-Language": @"en"};
    c.timeoutIntervalForRequest = 20;
    c.timeoutIntervalForResource = most;
    NSMutableURLRequest *q = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address]];
    q.HTTPMethod = method;
    __block NSData *got;
    __block NSURLResponse *reply;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    NSURLSession *s = [NSURLSession sessionWithConfiguration:c delegate:[Errand new] delegateQueue:nil];
    [[s dataTaskWithRequest:q completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        if (!e) { got = d; reply = r; }
        dispatch_semaphore_signal(done);
    }] resume];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    *answer = (NSHTTPURLResponse *)reply;
    return got;
}

static void look(NSString *box) {
    NSHTTPURLResponse *r;
    ask(@RELEASES, @"HEAD", 30, &r);
    [tag_in([r valueForHTTPHeaderField:@"Location"]) writeToFile:[box stringByAppendingPathComponent:@"newest"]
                                                      atomically:NO encoding:NSUTF8StringEncoding error:nil];
}

static void fetch(NSString *box) {
    NSHTTPURLResponse *r;
    NSData *d = ask(@RELEASES "/download/Eave.zip", @"GET", 300, &r);
    NSString *zip = [box stringByAppendingPathComponent:@"Eave.zip"];
    if (r.statusCode != 200 || ![d writeToFile:zip atomically:NO]) return;
    NSTask *t = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/ditto"]
        arguments:@[@"-x", @"-k", zip, box] error:nil terminationHandler:nil];
    [t waitUntilExit];
}

#ifndef EAVE_TEST
int main(void) {
    @autoreleasepool {
        alarm(330);  // whatever happens, it does not linger
        const char *home = getenv("HOME");
        NSString *box = [@(home ?: "") stringByAppendingPathComponent:@"Library/Caches/io.github.kirtanugreja.eave.updates"];
        if (!seal(home, box.fileSystemRepresentation, NSBundle.mainBundle.bundlePath.fileSystemRepresentation)) return 1;
        if (access([box stringByAppendingPathComponent:@"fetch"].fileSystemRepresentation, F_OK) == 0) fetch(box); else look(box);
    }
    return 0;
}
#endif
