// Pictures of windows, also of those behind others.

#import "computer_mac.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>

static const int64_t PATIENCE = 10 * NSEC_PER_SEC;

BOOL bc_is_locked(void) {
    NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    return [session[@"CGSSessionScreenIsLocked"] boolValue];
}

/// Draws a mark over a picture, with its lower left corner there.
static void draw_mark(NSDictionary *mark, CGPoint corner) {
    NSArray<NSNumber *> *place = mark[@"place"];
    CGRect frame = CGRectMake(corner.x, corner.y, place[2].doubleValue, place[3].doubleValue);
    [NSColor.systemPinkColor setStroke];
    [[NSBezierPath bezierPathWithRect:NSInsetRect(frame, 0.5, 0.5)] stroke];
    NSDictionary *style = @{NSFontAttributeName: [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: NSColor.whiteColor};
    NSAttributedString *label = [[NSAttributedString alloc] initWithString:mark[@"label"] attributes:style];
    CGSize size = label.size;
    // It stands on the edge, so that most of a short name can still be read.
    CGRect tag = CGRectMake(CGRectGetMinX(frame), CGRectGetMaxY(frame) - size.height * 0.4, size.width + 4, size.height);
    [NSColor.systemPinkColor setFill];
    NSRectFill(tag);
    [label drawAtPoint:CGPointMake(CGRectGetMinX(tag) + 2, CGRectGetMinY(tag))];
}

/// Waits for what macOS answers on a queue of its own.
static id waited(void (^start)(void (^done)(id value, NSError *error))) {
    dispatch_semaphore_t gate = dispatch_semaphore_create(0);
    __block id result = nil;
    __block NSError *problem = nil;
    start(^(id value, NSError *error) {
        result = value;
        problem = error;
        dispatch_semaphore_signal(gate);
    });
    if (dispatch_semaphore_wait(gate, dispatch_time(DISPATCH_TIME_NOW, PATIENCE))) bc_refuse(@"The picture did not come in 10 seconds.");
    if (!result) bc_refuse(@"The picture could not be taken: %@", problem.localizedDescription ?: @"macOS gave no reason");
    return result;
}

API_AVAILABLE(macos(14)) static NSDictionary *look(NSNumber *window, NSArray<NSNumber *> *region, NSArray<NSDictionary *> *marks) {
    if (!CGPreflightScreenCaptureAccess()) bc_refuse(@"macOS does not allow pictures of windows yet. The person can allow Screen Recording for %@ in System Settings, under Privacy & Security. What is in windows can be read without it.", [NSRunningApplication runningApplicationWithProcessIdentifier:bc_host()].localizedName ?: @"this app");
    if (bc_is_locked()) bc_refuse(@"The screen is locked, so windows have no picture. What is in them can still be read and used.");
    SCShareableContent *content = waited(^(void (^done)(id, NSError *)) {
        [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO completionHandler:^(SCShareableContent *found, NSError *error) { done(found, error); }];
    });
    SCContentFilter *filter = nil;
    CGSize size = CGSizeZero;
    if (window) {
        for (SCWindow *one in content.windows) if (one.windowID == window.unsignedIntValue) {
            filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:one];
            size = one.frame.size;
        }
        if (!filter) bc_refuse(@"There is no window w%@ any more.", window);
    } else {
        SCDisplay *screen = content.displays.firstObject;
        for (SCDisplay *one in content.displays) if (one.displayID == CGMainDisplayID()) screen = one;
        if (!screen) bc_refuse(@"There is no screen.");
        filter = [[SCContentFilter alloc] initWithDisplay:screen excludingWindows:@[]];
        size = screen.frame.size;
    }
    CGRect all = {CGPointZero, size}, part = all;
    if (region) part = CGRectIntersection(CGRectMake(region[0].doubleValue, region[1].doubleValue, region[2].doubleValue, region[3].doubleValue), all);
    if (CGRectIsNull(part) || part.size.width < 1 || part.size.height < 1) bc_refuse(@"That part is outside the picture, which is %.0f wide and %.0f high.", size.width, size.height);

    // A part is looked at closely, so it keeps every pixel of a sharp screen. The whole has one to a point, so that a
    // place in the picture is a place in the window.
    double pixels = region ? 2 : 1;
    SCStreamConfiguration *configuration = [SCStreamConfiguration new];
    configuration.width = (size_t)(size.width * pixels);
    configuration.height = (size_t)(size.height * pixels);
    configuration.scalesToFit = YES;
    configuration.showsCursor = NO;
    configuration.ignoreShadowsSingleWindow = YES;
    id picture = waited(^(void (^done)(id, NSError *)) {
        [SCScreenshotManager captureImageWithFilter:filter configuration:configuration completionHandler:^(CGImageRef found, NSError *error) { done((__bridge id)found, error); }];
    });
    CGImageRef image = (__bridge CGImageRef)picture;
    double scale = CGImageGetWidth(image) / size.width;
    CGImageRef cut = CGImageCreateWithImageInRect(image, CGRectMake(part.origin.x * scale, part.origin.y * scale, part.size.width * scale, part.size.height * scale));
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)(part.size.width * pixels) pixelsHigh:(NSInteger)(part.size.height * pixels)
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    bitmap.size = part.size;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    NSGraphicsContext.currentContext = context;
    context.imageInterpolation = NSImageInterpolationHigh;
    CGContextDrawImage(context.CGContext, CGRectMake(0, 0, part.size.width, part.size.height), cut);
    CGImageRelease(cut);
    for (NSDictionary *mark in marks) {
        NSArray<NSNumber *> *place = mark[@"place"];
        draw_mark(mark, CGPointMake(place[0].doubleValue - part.origin.x, part.size.height - (place[1].doubleValue - part.origin.y) - place[3].doubleValue));
    }
    [NSGraphicsContext restoreGraphicsState];
    NSData *jpeg = [bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.85}];
    return @{@"jpeg": [jpeg base64EncodedStringWithOptions:0], @"width": @(bitmap.pixelsWide), @"height": @(bitmap.pixelsHigh)};
}

NSDictionary *bc_look(NSNumber *window, NSArray<NSNumber *> *region, NSArray<NSDictionary *> *marks) {
    if (@available(macOS 14, *)) return look(window, region, marks);
    bc_refuse(@"Pictures of windows need macOS 14 or later. What is in windows can be read without them.");
}
