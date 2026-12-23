// What the person sees of the work in their apps: a pointer over the window in use, an item in the menu bar that says
// which app that is and lets them stop it, and the questions they are asked.

#import "computer_mac.h"
#import <QuartzCore/QuartzCore.h>
#import <stdatomic.h>

static const NSTimeInterval IDLE = 20;
static const NSTimeInterval PATIENCE = 120;

static void on_main(dispatch_block_t block) { dispatch_async(dispatch_get_main_queue(), block); }

// MARK: The pointer

/// The pointer of the agent, with its name, as other people's have in a shared document.
@interface BCPointer : NSView
@property (copy) NSString *who;
@end

static const CGFloat ARROW = 24;

@implementation BCPointer {
    CALayer *hand, *tag;
    CAShapeLayer *arrow;
    CATextLayer *name;
    NSUInteger turn;
}

- (instancetype)init {
    self = [super initWithFrame:NSZeroRect];
    self.wantsLayer = YES;
    hand = [CALayer layer];
    hand.opacity = 0;
    arrow = [CAShapeLayer layer];
    CGMutablePathRef path = CGPathCreateMutable();
    CGPoint corners[] = {{0, 0}, {0, ARROW * 0.83}, {ARROW * 0.235, ARROW * 0.625}, {ARROW * 0.59, ARROW * 0.61}};
    CGPathAddLines(path, NULL, corners, 4);
    CGPathCloseSubpath(path);
    arrow.path = path;
    CGPathRelease(path);
    arrow.lineWidth = 2;
    arrow.lineJoin = kCALineJoinRound;
    tag = [CALayer layer];
    tag.cornerRadius = 9;
    tag.anchorPoint = CGPointZero;
    tag.position = CGPointMake(ARROW * 0.62, ARROW * 0.78);
    name = [CATextLayer layer];
    name.font = (__bridge CFTypeRef)[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
    name.fontSize = 11;
    [tag addSublayer:name];
    for (CALayer *part in @[tag, arrow]) {
        part.shadowOpacity = 0.3;
        part.shadowRadius = 3;
        part.shadowOffset = CGSizeMake(0, 1);
        [hand addSublayer:part];
    }
    [self.layer addSublayer:hand];
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)dress {
    CGFloat scale = self.window.backingScaleFactor;
    NSString *words = self.who.length ? self.who : @"Agent";
    CGFloat width = ceil([words sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold]}].width);
    arrow.fillColor = tag.backgroundColor = NSColor.controlAccentColor.CGColor;
    arrow.strokeColor = name.foregroundColor = NSColor.whiteColor.CGColor;
    arrow.contentsScale = name.contentsScale = scale;
    name.string = words;
    name.frame = CGRectMake(7, 2, width + 1, 14);
    tag.bounds = CGRectMake(0, 0, width + 14, 18);
}

/// Goes to a place in a slight bow, as a hand does.
- (void)goTo:(CGPoint)place in:(NSTimeInterval)duration {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self dress];
    CGPoint from = hand.opacity > 0 ? ((CALayer *)(hand.presentationLayer ?: hand)).position : CGPointMake(place.x + 60, place.y + 46);
    hand.position = place;
    if (duration > 0) {
        CGPoint middle = CGPointMake((from.x + place.x) / 2 + (from.y - place.y) * 0.12, (from.y + place.y) / 2 + (place.x - from.x) * 0.12);
        CGMutablePathRef way = CGPathCreateMutable();
        CGPathMoveToPoint(way, NULL, from.x, from.y);
        CGPathAddQuadCurveToPoint(way, NULL, middle.x, middle.y, place.x, place.y);
        CAKeyframeAnimation *glide = [CAKeyframeAnimation animationWithKeyPath:@"position"];
        glide.path = way;
        glide.calculationMode = kCAAnimationPaced;
        glide.duration = duration;
        glide.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.35 :0 :0.15 :1];
        [hand addAnimation:glide forKey:@"glide"];
        CGPathRelease(way);
    } else {
        [hand removeAnimationForKey:@"glide"];
    }
    [CATransaction commit];
    [self fadeTo:1];
    NSUInteger now = ++turn;
    const double rest = 8;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(rest * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (now == self->turn) [self fadeTo:0]; });
}

- (void)fadeTo:(float)opacity {
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(((CALayer *)(hand.presentationLayer ?: hand)).opacity);
    fade.duration = 0.18;
    hand.opacity = opacity;
    [hand addAnimation:fade forKey:@"fade"];
}

/// The arrow dips and a ring opens where it clicks.
- (void)press {
    CABasicAnimation *dip = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    dip.toValue = @0.8;
    dip.duration = 0.09;
    dip.autoreverses = YES;
    [arrow addAnimation:dip forKey:@"dip"];
    CAShapeLayer *ring = [CAShapeLayer layer];
    const CGFloat reach = 20;
    CGPathRef circle = CGPathCreateWithEllipseInRect(CGRectMake(-reach, -reach, reach * 2, reach * 2), NULL);
    ring.path = circle;
    CGPathRelease(circle);
    ring.position = hand.position;
    ring.fillColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.28].CGColor;
    ring.strokeColor = NSColor.controlAccentColor.CGColor;
    ring.lineWidth = 1.5;
    ring.opacity = 0;
    [self.layer insertSublayer:ring below:hand];
    CABasicAnimation *open = [CABasicAnimation animationWithKeyPath:@"transform.scale"], *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    open.fromValue = @0.2;
    open.toValue = @1;
    fade.fromValue = @1;
    fade.toValue = @0;
    CAAnimationGroup *both = [CAAnimationGroup animation];
    both.animations = @[open, fade];
    both.duration = 0.45;
    both.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{ [ring removeFromSuperlayer]; }];
    [ring addAnimation:both forKey:@"open"];
    [CATransaction commit];
}

@end

static NSPanel *panel;
static BCPointer *pointer;

static void make_panel(void) {
    if (panel) return;
    panel = [[NSPanel alloc] initWithContentRect:NSZeroRect styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:YES];
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = NO;
    panel.ignoresMouseEvents = YES;
    // To a screen reader it would be an empty dialog as large as the screen.
    panel.accessibilityElement = NO;
    panel.accessibilityHidden = YES;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle | NSWindowCollectionBehaviorFullScreenAuxiliary;
    panel.contentView = pointer = [BCPointer new];
}

/// Puts the panel right over what the point is on: the window, or a menu, sheet or popover of the same app, and so under
/// whatever covers that.
static void stack_panel(CGPoint point, uint32_t window) {
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    NSNumber *owner = nil;
    for (NSDictionary *one in all) if ([one[(id)kCGWindowNumber] unsignedIntValue] == window) owner = one[(id)kCGWindowOwnerPID];
    for (NSDictionary *one in all) {
        CGRect frame;
        if (!owner || ![one[(id)kCGWindowOwnerPID] isEqual:owner] || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)one[(id)kCGWindowBounds], &frame) || !CGRectContainsPoint(frame, point)) continue;
        panel.level = [one[(id)kCGWindowLayer] integerValue];
        return [panel orderWindow:NSWindowAbove relativeTo:[one[(id)kCGWindowNumber] integerValue]];
    }
    panel.level = window ? NSNormalWindowLevel : NSStatusWindowLevel;
    [panel orderWindow:NSWindowAbove relativeTo:window];
}

/// Whether the pointer is in front of a window.
static BOOL is_over(uint32_t window) {
    if (!panel.isVisible) return NO;
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenBelowWindow, (CGWindowID)panel.windowNumber));
    for (NSDictionary *one in all) if ([one[(id)kCGWindowNumber] unsignedIntValue] == window) return YES;
    return NO;
}

/// Takes the pointer to a place, counted from the top of the screen, and returns once it is there. Nobody has to wait for
/// long: the way across a whole screen takes a quarter of a second.
void bc_ghost(CGPoint point, uint32_t window) {
    static CGPoint last;
    static double at;
    double now = NSProcessInfo.processInfo.systemUptime, far = hypot(point.x - last.x, point.y - last.y);
    BOOL is_still = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion || (far < 4 && now - at < 8);
    double duration = is_still ? 0 : MIN(0.28, 0.12 + far / 5000);
    last = point;
    at = now;
    on_main(^{
        make_panel();
        CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
        for (NSScreen *screen in NSScreen.screens) {
            if (!NSPointInRect(NSMakePoint(point.x, top - point.y), screen.frame)) continue;
            [panel setFrame:screen.frame display:NO];
            // It goes down to a lower window only once it is there. One that sets off behind the window it was on is not
            // drawn, and stays that way until something else moves.
            if (!is_over(window)) stack_panel(point, window);
            return [pointer goTo:CGPointMake(point.x - NSMinX(screen.frame), point.y - (top - NSMaxY(screen.frame))) in:duration];
        }
    });
    usleep((useconds_t)(duration * 1e6));
    on_main(^{ stack_panel(point, window); });
}

/// Keeps the pointer with a drag, one short way after another.
void bc_ghost_drag(CGPoint point) {
    on_main(^{
        CGRect screen = panel.frame;
        CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
        [pointer goTo:CGPointMake(point.x - CGRectGetMinX(screen), point.y - (top - CGRectGetMaxY(screen))) in:0];
    });
}

void bc_ghost_press(void) { on_main(^{ [pointer press]; }); }

// MARK: The menu bar

static atomic_bool is_stopped;

@interface BCWorking : NSObject
@end

@implementation BCWorking {
    NSStatusItem *item;
    NSUInteger turn;
}

+ (instancetype)shared {
    static BCWorking *one;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ one = [self new]; });
    return one;
}

- (void)show:(NSString *)title about:(NSString *)about offer:(NSString *)offer does:(SEL)action {
    item = item ?: [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    item.button.image = [NSImage imageWithSystemSymbolName:@"cursorarrow" accessibilityDescription:nil];
    item.button.imagePosition = NSImageLeading;
    item.button.title = [@" " stringByAppendingString:title];
    item.button.accessibilityLabel = about;
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:about action:nil keyEquivalent:@""];
    [menu addItemWithTitle:offer action:action keyEquivalent:@""].target = self;
    item.menu = menu;
}

- (void)hide {
    if (item) [NSStatusBar.systemStatusBar removeStatusItem:item];
    item = nil;
    [panel orderOut:nil];
}

- (void)workIn:(NSString *)app by:(NSString *)who {
    NSUInteger now = ++turn;
    // Once stopped, this stays until the person lets it go on.
    if (atomic_load(&is_stopped)) return;
    if (!app) return [self hide];
    [self show:app about:[NSString stringWithFormat:@"%@ is using %@", who, app] offer:@"Stop" does:@selector(stop)];
    [self leaveAfter:now];
}

- (void)stay {
    if (item && !atomic_load(&is_stopped)) [self leaveAfter:++turn];
}

/// Who asks does not always say when it is done.
- (void)leaveAfter:(NSUInteger)now {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(IDLE * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (now == self->turn && !atomic_load(&is_stopped)) [self hide];
    });
}

- (void)stop {
    atomic_store(&is_stopped, true);
    [panel orderOut:nil];
    [self show:@"Stopped" about:@"Your apps are not being used" offer:@"Let It Go On" does:@selector(resume)];
}

- (void)resume {
    atomic_store(&is_stopped, false);
    [self hide];
}

@end

void bc_work(NSString *app, NSString *who) {
    on_main(^{
        make_panel();
        pointer.who = who;
        [BCWorking.shared workIn:app by:who];
    });
}
void bc_stay(void) { on_main(^{ [BCWorking.shared stay]; }); }
/// Holds from now on, even when the main thread is busy.
void bc_stop(void) {
    atomic_store(&is_stopped, true);
    on_main(^{ [BCWorking.shared stop]; });
}
void bc_resume(void) { on_main(^{ [BCWorking.shared resume]; }); }
BOOL bc_is_stopped(void) { return atomic_load(&is_stopped); }

// MARK: Questions

@interface NSWindow (BCPreventsActivation)
- (void)_setPreventsActivation:(BOOL)prevents;
@end

/// The icon of the app that the program works for, or a pointer when it is no app.
static NSImage *face(void) {
    NSImage *icon = [NSRunningApplication runningApplicationWithProcessIdentifier:bc_host()].icon;
    if (icon) return icon;
    NSImageSymbolConfiguration *size = [NSImageSymbolConfiguration configurationWithPointSize:44 weight:NSFontWeightRegular];
    NSImageSymbolConfiguration *color = [NSImageSymbolConfiguration configurationWithHierarchicalColor:NSColor.controlAccentColor];
    return [[NSImage imageWithSystemSymbolName:@"cursorarrow.rays" accessibilityDescription:nil] imageWithSymbolConfiguration:[size configurationByApplyingConfiguration:color]];
}

NSString *bc_confirm(NSString *title, NSString *words, NSString *yes) {
    __block NSModalResponse answer = NSModalResponseAbort;
    dispatch_semaphore_t gate = dispatch_semaphore_create(0);
    on_main(^{
        NSAlert *alert = [NSAlert new];
        alert.messageText = title;
        alert.informativeText = words;
        alert.icon = face();
        // It comes up while the person may be typing elsewhere, so it takes neither their keys nor Return for a yes.
        [alert addButtonWithTitle:@"Don’t Allow"].keyEquivalent = @"\e";
        [alert addButtonWithTitle:yes].keyEquivalent = @"";
        // An answer must not bring this program to the front either: that would close the menu that the answer is about.
        alert.window.styleMask |= NSWindowStyleMaskNonactivatingPanel;
        // AppKit tells the window server of that style only when a window is made, and an alert makes its own.
        if ([alert.window respondsToSelector:@selector(_setPreventsActivation:)]) [alert.window _setPreventsActivation:YES];
        alert.window.level = NSModalPanelWindowLevel;
        alert.window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
        NSTimer *timer = [NSTimer timerWithTimeInterval:PATIENCE repeats:NO block:^(NSTimer *own) {
            (void)own;
            [NSApp abortModal];
        }];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSModalPanelRunLoopMode];
        answer = [alert runModal];
        bc_was_answered();
        [timer invalidate];
        [alert.window orderOut:nil];
        dispatch_semaphore_signal(gate);
    });
    dispatch_semaphore_wait(gate, DISPATCH_TIME_FOREVER);
    return answer == NSAlertSecondButtonReturn ? @"yes" : answer == NSAlertFirstButtonReturn ? @"no" : @"nothing";
}
