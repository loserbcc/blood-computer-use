// What the person sees of the work in their apps: a pointer over the window in use, an item in the menu bar that says
// which app that is and lets them stop it, and the questions they are asked.

#import "computer_mac.h"
#import <QuartzCore/QuartzCore.h>
#import <stdatomic.h>

static const NSTimeInterval IDLE = 20;
static const NSTimeInterval PATIENCE = 120;

static void on_main(dispatch_block_t block) { dispatch_async(dispatch_get_main_queue(), block); }

// MARK: The pointer

@interface BCPointer : NSView
@end

@implementation BCPointer {
    CAShapeLayer *arrow;
    NSUInteger turn;
}

- (instancetype)init {
    self = [super initWithFrame:NSMakeRect(0, 0, 22, 26)];
    self.wantsLayer = YES;
    self.alphaValue = 0;
    arrow = [CAShapeLayer layer];
    CGMutablePathRef path = CGPathCreateMutable();
    CGPoint corners[] = {{3, 3}, {3, 19.5}, {7.6, 15.4}, {14.6, 15.2}};
    CGPathAddLines(path, NULL, corners, 4);
    CGPathCloseSubpath(path);
    arrow.path = path;
    CGPathRelease(path);
    arrow.lineWidth = 2;
    arrow.lineJoin = kCALineJoinRound;
    arrow.shadowOpacity = 0.28;
    arrow.shadowRadius = 2.5;
    arrow.shadowOffset = CGSizeMake(0, 1);
    [self.layer addSublayer:arrow];
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)goTo:(NSPoint)point {
    arrow.fillColor = NSColor.controlAccentColor.CGColor;
    arrow.strokeColor = NSColor.whiteColor.CGColor;
    // The tip is where the arrow starts.
    NSPoint place = NSMakePoint(point.x - 3, point.y - 3);
    if (self.alphaValue == 0) [self setFrameOrigin:NSMakePoint(place.x + 28, place.y + 28)];
    NSUInteger now = ++turn;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 0 : 0.2;
        context.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.25 :0.9 :0.3 :1];
        [self.animator setFrameOrigin:place];
        self.animator.alphaValue = 1;
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (now == self->turn) self.animator.alphaValue = 0;
    });
}

@end

@interface BCFlipped : NSView
@end

@implementation BCFlipped
- (BOOL)isFlipped { return YES; }
@end

static NSPanel *panel;
static BCPointer *pointer;

/// Draws the pointer over a window, under whatever covers that window. `point` is on the screen, counted from its top.
void bc_ghost(CGPoint point, uint32_t window) {
    on_main(^{
        if (!panel) {
            panel = [[NSPanel alloc] initWithContentRect:NSZeroRect styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:YES];
            panel.opaque = NO;
            panel.backgroundColor = NSColor.clearColor;
            panel.hasShadow = NO;
            panel.ignoresMouseEvents = YES;
            panel.hidesOnDeactivate = NO;
            panel.releasedWhenClosed = NO;
            panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle | NSWindowCollectionBehaviorFullScreenAuxiliary;
            pointer = [BCPointer new];
            panel.contentView = [BCFlipped new];
            [panel.contentView addSubview:pointer];
        }
        CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
        for (NSScreen *screen in NSScreen.screens) {
            if (!NSPointInRect(NSMakePoint(point.x, top - point.y), screen.frame)) continue;
            [panel setFrame:screen.frame display:NO];
            panel.level = window ? NSNormalWindowLevel : NSStatusWindowLevel;
            [panel orderWindow:NSWindowAbove relativeTo:window];
            [pointer goTo:NSMakePoint(point.x - NSMinX(screen.frame), point.y - (top - NSMaxY(screen.frame)))];
            return;
        }
    });
}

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

void bc_work(NSString *app, NSString *who) { on_main(^{ [BCWorking.shared workIn:app by:who]; }); }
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
