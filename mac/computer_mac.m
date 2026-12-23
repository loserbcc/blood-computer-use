// Where Blood comes in: one JSON object is asked, and one is answered.

#import "computer_mac.h"
#import <poll.h>
#import <stdatomic.h>

@implementation BCRefusal
@end

static void allow(NSString *what) {
    // Asking puts the program on the list in System Settings, where the person turns it on.
    BOOL is_act = [what isEqual:@"act"];
    if (is_act) AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES});
    else CGRequestScreenCaptureAccess();
    NSString *page = is_act ? @"Privacy_Accessibility" : @"Privacy_ScreenCapture";
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" stringByAppendingString:page]]];
}

/// Waits, and says what time it is, in seconds since the Mac started.
static NSNumber *pause_for(double seconds) {
    if (seconds > 0) {
        bc_stay();
        [NSThread sleepForTimeInterval:seconds];
    }
    return @(NSProcessInfo.processInfo.systemUptime);
}

typedef id (^Deed)(NSDictionary *ask);

static CGPoint point_of(NSDictionary *ask) { return CGPointMake([ask[@"x"] doubleValue], [ask[@"y"] doubleValue]); }
static uint32_t window_of(NSDictionary *ask) { return [ask[@"window"] unsignedIntValue]; }
static double number_of(NSDictionary *ask, NSString *name) { return [ask[name] doubleValue]; }

static NSDictionary<NSString *, Deed> *deeds(void) {
    static NSDictionary *all;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        all = @{
            @"allowed": ^id(NSDictionary *ask) {
                NSString *host = [NSRunningApplication runningApplicationWithProcessIdentifier:bc_host()].localizedName;
                return @{@"act": @((BOOL)AXIsProcessTrusted()), @"see": @(CGPreflightScreenCaptureAccess()), @"host": host ?: NSProcessInfo.processInfo.processName};
            },
            @"allow": ^id(NSDictionary *ask) { allow(ask[@"what"]); return nil; },
            @"windows": ^id(NSDictionary *ask) { return bc_windows(); },
            @"apps": ^id(NSDictionary *ask) { return bc_apps(); },
            @"open": ^id(NSDictionary *ask) { return bc_open(ask[@"path"], ask[@"files"]); },
            @"raise": ^id(NSDictionary *ask) { bc_raise(window_of(ask)); return nil; },
            @"arrange": ^id(NSDictionary *ask) { bc_arrange(window_of(ask), ask[@"how"], ask[@"at"], ask[@"size"]); return nil; },
            @"settle": ^id(NSDictionary *ask) { return @(bc_settle(bc_served(window_of(ask)).owner)); },
            @"view": ^id(NSDictionary *ask) { return bc_view(window_of(ask), ask[@"within"], [ask[@"whole"] boolValue]); },
            @"menus": ^id(NSDictionary *ask) { return bc_menus(window_of(ask), ask[@"named"]); },
            @"unfolded": ^id(NSDictionary *ask) { return bc_unfolded(ask[@"thing"]); },
            @"words": ^id(NSDictionary *ask) { return bc_words(ask[@"thing"]); },
            @"perform": ^id(NSDictionary *ask) { return @(bc_perform(ask[@"thing"], ask[@"deed"])); },
            @"write": ^id(NSDictionary *ask) { return @(bc_write(ask[@"thing"], ask[@"text"], ask[@"place"])); },
            @"slide": ^id(NSDictionary *ask) { return bc_slide(window_of(ask), ask[@"thing"], number_of(ask, @"across"), number_of(ask, @"down"), ask[@"end"]); },
            @"focus": ^id(NSDictionary *ask) { bc_focus(window_of(ask), ask[@"thing"]); return nil; },
            @"point": ^id(NSDictionary *ask) { bc_point(ask[@"window"], ask[@"thing"], ask[@"moves"], [ask[@"real"] boolValue]); return nil; },
            @"scroll": ^id(NSDictionary *ask) { bc_scroll(ask[@"window"], point_of(ask), number_of(ask, @"across"), number_of(ask, @"down"), [ask[@"real"] boolValue]); return nil; },
            @"strike": ^id(NSDictionary *ask) { bc_strike(ask[@"window"], ask[@"strokes"], [ask[@"real"] boolValue]); return nil; },
            @"enter": ^id(NSDictionary *ask) { bc_enter(ask[@"window"], ask[@"text"], [ask[@"real"] boolValue]); return nil; },
            @"look": ^id(NSDictionary *ask) { return bc_look(ask[@"window"], ask[@"area"], ask[@"marks"]); },
            @"work": ^id(NSDictionary *ask) { bc_work(ask[@"app"], ask[@"by"]); return nil; },
            @"stop": ^id(NSDictionary *ask) { bc_stop(); return nil; },
            @"resume": ^id(NSDictionary *ask) { bc_resume(); return nil; },
            @"pause": ^id(NSDictionary *ask) { return pause_for(number_of(ask, @"seconds")); },
            @"run": ^id(NSDictionary *ask) { return bc_run(ask[@"code"], ask[@"language"]); },
            @"ran": ^id(NSDictionary *ask) { return bc_ran(ask[@"script"]); },
            @"halt": ^id(NSDictionary *ask) { bc_halt(ask[@"script"]); return nil; },
            @"confirm": ^id(NSDictionary *ask) { return bc_confirm(ask[@"title"], ask[@"text"], ask[@"yes"]); },
        };
    });
    return all;
}

/// The same with every half of a character replaced, which JSON has no way to say.
static id whole_words(id value) {
    if ([value isKindOfClass:NSString.class]) {
        NSData *words = [value dataUsingEncoding:NSUTF16LittleEndianStringEncoding allowLossyConversion:YES];
        const uint16_t *units = words.bytes;
        NSUInteger count = words.length / 2;
        NSMutableString *whole = [NSMutableString string];
        for (NSUInteger n = 0; n < count; n++) {
            BOOL is_pair = CFStringIsSurrogateHighCharacter(units[n]) && n + 1 < count && CFStringIsSurrogateLowCharacter(units[n + 1]);
            BOOL is_half = !is_pair && (CFStringIsSurrogateHighCharacter(units[n]) || CFStringIsSurrogateLowCharacter(units[n]));
            unichar replacement = 0xFFFD;
            [whole appendString:[NSString stringWithCharacters:is_half ? &replacement : units + n length:is_pair ? 2 : 1]];
            if (is_pair) n++;
        }
        return whole;
    }
    if ([value isKindOfClass:NSArray.class]) {
        NSMutableArray *whole = [NSMutableArray array];
        for (id one in value) [whole addObject:whole_words(one)];
        return whole;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *whole = [NSMutableDictionary dictionary];
        for (id key in value) whole[key] = whole_words(value[key]);
        return whole;
    }
    return value;
}

static NSData *encoded(id answer) {
    NSData *words = [NSJSONSerialization dataWithJSONObject:answer options:0 error:nil];
    return words ?: [NSJSONSerialization dataWithJSONObject:whole_words(answer) options:0 error:nil];
}

static NSData *answer_to(NSData *words) {
    @autoreleasepool {
        id answer = nil;
        @try {
            NSMutableDictionary *ask = [NSJSONSerialization JSONObjectWithData:words options:NSJSONReadingMutableContainers error:nil];
            // Whatever is null was not given.
            [ask removeObjectsForKeys:[ask allKeysForObject:NSNull.null]];
            Deed deed = deeds()[ask[@"do"]];
            if (!deed) bc_refuse(@"macOS is not asked for “%@”.", ask[@"do"]);
            answer = @{@"value": deed(ask) ?: NSNull.null};
        } @catch (NSException *problem) {
            answer = @{@"problem": problem.reason ?: problem.name};
        }
        return encoded(answer);
    }
}

// MARK: The main thread

// The menu bar, the pointer drawn over windows and what apps say of their changes all need the main thread to listen.
// In a program without a window of its own that thread is the one that asks, so it listens while it waits.

void bc_wake(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSEvent *event = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
        [NSApp postEvent:event atStart:NO];
    });
}

static void pump(BOOL (^is_done)(void)) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // A program from the command line has no place in the Dock.
        if (!NSApp && !NSBundle.mainBundle.bundleIdentifier) [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApplication.sharedApplication finishLaunching];
    });
    while (!is_done()) {
        @autoreleasepool {
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantFuture inMode:NSDefaultRunLoopMode dequeue:YES];
            if (event) [NSApp sendEvent:event];
        }
    }
}

static _Thread_local void *kept;
static _Thread_local size_t kept_length;

/// Answers a JSON request, and returns how long the answer is. `computer_mac_take` then copies it.
size_t computer_mac_ask(const uint8_t *request, size_t length) {
    NSData *words = [NSData dataWithBytes:request length:length];
    __block NSData *answer = nil;
    NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    if (!session) {
        answer = [NSJSONSerialization dataWithJSONObject:@{@"problem": @"Nobody is signed in at this Mac's screen, so there are no windows to use."} options:0 error:nil];
    } else if (NSThread.isMainThread) {
        __block atomic_bool is_done = false;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            answer = answer_to(words);
            atomic_store(&is_done, true);
            bc_wake();
        });
        pump(^BOOL { return atomic_load(&is_done); });
    } else {
        answer = answer_to(words);
    }
    free(kept);
    kept_length = answer.length;
    kept = malloc(MAX(kept_length, 1));
    memcpy(kept, answer.bytes, kept_length);
    return kept_length;
}

/// Copies the answer to what this thread asked last.
void computer_mac_take(uint8_t *answer, size_t length) { memcpy(answer, kept, MIN(length, kept_length)); }

bool computer_mac_is_stopped(void) { return bc_is_stopped(); }

/// Whether there is something to read, or nothing will come any more.
bool computer_mac_has_input(int32_t file) {
    struct pollfd wanted = {.fd = file, .events = POLLIN};
    return poll(&wanted, 1, 0) > 0;
}

/// Waits until there is something to read, while the menu bar item keeps working. For the main thread.
void computer_mac_await_input(int32_t file) {
    // A file is always ready, and at its end a source would never say so.
    if (computer_mac_has_input(file)) return;
    __block BOOL is_there = NO;
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)file, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{
        if (!is_there) bc_wake();
        is_there = YES;
    });
    dispatch_resume(source);
    pump(^BOOL { return is_there; });
    dispatch_source_cancel(source);
}
