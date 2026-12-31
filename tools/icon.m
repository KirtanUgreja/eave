// Draws the app icon: the four edges of a trackpad, one lit, with a finger on it. usage: icon OUT.png SIZE
#import <AppKit/AppKit.h>
int main(int argc, char **argv) {
    if (argc != 3) return 2;
    @autoreleasepool {
        int n = atoi(argv[2]);
        NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:n pixelsHigh:n bitsPerSample:8
            samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:r];
        CGFloat u = n / 1024.0;
        NSColor *(^c)(int, CGFloat) = ^(int x, CGFloat a) {
            return [NSColor colorWithSRGBRed:(x >> 16) / 255.0 green:((x >> 8) & 255) / 255.0 blue:(x & 255) / 255.0 alpha:a]; };
        NSBezierPath *(^box)(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) = ^(CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat k) {
            return [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x * u, y * u, w * u, h * u) xRadius:k * u yRadius:k * u]; };
        [[[NSGradient alloc] initWithStartingColor:c(0x3d9bff, 1) endingColor:c(0x0b45d9, 1)] drawInBezierPath:box(100, 100, 824, 824, 186) angle:-90];
        // Four edges of a trackpad; the right one is lit, with a finger resting on it.
        [c(0xffffff, 0.5) setFill];
        [box(212, 352, 72, 320, 36) fill];
        [box(340, 700, 344, 72, 36) fill];
        [box(340, 252, 344, 72, 36) fill];
        [c(0xffffff, 1) setFill];
        [box(740, 332, 72, 360, 36) fill];
        [NSGraphicsContext saveGraphicsState];
        NSShadow *sh = [NSShadow new];
        sh.shadowColor = c(0x04207a, 0.45); sh.shadowBlurRadius = 36 * u; sh.shadowOffset = NSMakeSize(0, -12 * u);
        [sh set];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(682 * u, 418 * u, 188 * u, 188 * u)] fill];
        [NSGraphicsContext restoreGraphicsState];
        [c(0x1463f0, 1) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(730 * u, 466 * u, 92 * u, 92 * u)] fill];
        [[r representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[1]) atomically:YES];
    }
    return 0;
}
