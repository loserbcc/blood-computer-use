// The pointer and the keys. They go to one window, wherever it is, while the person's own pointer and keys stay theirs;
// or, when it is asked for, to the whole screen as the person's would.

#import "computer_mac.h"
#import <Carbon/Carbon.h>
#import <dlfcn.h>
#import <stdatomic.h>

void bc_refuse(NSString *format, ...) {
    va_list values;
    va_start(values, format);
    NSString *words = [[NSString alloc] initWithFormat:format arguments:values];
    va_end(values);
    @throw [[BCRefusal alloc] initWithName:@"BCRefusal" reason:words userInfo:nil];
}

// MARK: The window server's own ways

// macOS offers these by no public name. Without them an app in the background may leave clicks be, so each is looked up
// when it is first needed and done without when it is not there.
static void (*sky_post)(pid_t, CGEventRef);
static void (*sky_set_field)(CGEventRef, uint32_t, int64_t);
static void (*sky_set_place)(CGEventRef, double, double);
static int32_t (*sky_record)(const void *, const uint8_t *);
static uint32_t (*sky_connection)(void);
static int32_t (*sky_window_owner)(uint32_t, uint32_t, uint32_t *);
static int32_t (*sky_process)(uint32_t, void *);
static CFArrayRef (*sky_desktops)(uint32_t, int32_t, CFArrayRef);
static int32_t (*sky_front)(const void *, uint32_t, uint32_t);
static int32_t (*sky_keyboard)(void *, uint32_t *);

void *bc_symbol(const char *name) {
    static void *library;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY); });
    return dlsym(RTLD_DEFAULT, name) ?: library ? dlsym(library, name) : NULL;
}

static void find_symbols(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sky_post = bc_symbol("SLEventPostToPid");
        sky_set_field = bc_symbol("SLEventSetIntegerValueField");
        sky_set_place = bc_symbol("CGEventSetWindowLocation");
        sky_record = bc_symbol("SLPSPostEventRecordTo");
        sky_connection = bc_symbol("CGSMainConnectionID");
        sky_window_owner = bc_symbol("SLSGetWindowOwner");
        sky_process = bc_symbol("SLSGetConnectionPSN");
        sky_desktops = bc_symbol("SLSCopySpacesForWindows");
        sky_front = bc_symbol("_SLPSSetFrontProcessWithOptions");
        sky_keyboard = bc_symbol("SLPSGetKeyFocusProcess");
    });
}

BOOL bc_has_desktop(uint32_t window) {
    find_symbols();
    if (!sky_desktops || !sky_connection) return YES;
    const int32_t every = 7;
    NSArray *desktops = CFBridgingRelease(sky_desktops(sky_connection(), every, (__bridge CFArrayRef)@[@(window)]));
    return desktops.count > 0;
}

/// The window that was last given the keys behind the others, until the person goes to another app.
static _Atomic uint32_t keyed;

static void forget_when_apps_change(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:nil usingBlock:^(NSNotification *change) { keyed = 0; }];
    });
}

void bc_focus_quietly(uint32_t window) {
    find_symbols();
    forget_when_apps_change();
    if (!sky_record || !sky_connection || !sky_window_owner || !sky_process) return;
    uint32_t owner = 0;
    uint8_t serial[8] = {0}, bytes[0xF8] = {0};
    if (sky_window_owner(sky_connection(), window, &owner) || !owner || sky_process(owner, serial)) return;
    // The record the window server itself sends to an app whose window becomes the key one.
    bytes[0x04] = 0xF8;
    bytes[0x08] = 0x0D;
    bytes[0x8A] = 0x01;
    memcpy(bytes + 0x3C, &window, sizeof window);
    sky_record(serial, bytes);
    // An app behind others believes it only once its window is pressed, so it is, at no place at all. An open popover would
    // close when anything but itself is pressed.
    uint32_t base = bc_base(window);
    if (atomic_exchange(&keyed, base) == base) return;
    window = bc_part(base, NULL);
    memcpy(bytes + 0x3C, &window, sizeof window);
    bytes[0x8A] = 0;
    bytes[0x3A] = 0x10;
    memset(bytes + 0x20, 0xFF, 0x10);
    for (uint8_t kind = kCGEventLeftMouseDown; kind <= kCGEventLeftMouseUp; kind++) {
        bytes[0x08] = kind;
        sky_record(serial, bytes);
    }
}

// MARK: Where events go

/// Places are counted from `origin`. `corner` is that of the window that gets the event, which may hang on the one meant.
typedef struct {
    uint32_t window;
    pid_t owner;
    CGPoint origin, corner;
    BOOL is_real;
} Aim;

/// Without a window, places are the screen's and the person's own pointer and keys are used.
static Aim aim_at(NSNumber *window, BOOL is_real) {
    find_symbols();
    if (!window) return (Aim){.is_real = YES};
    BCServed served = bc_served(window.unsignedIntValue);
    return (Aim){window.unsignedIntValue, served.owner, served.bounds.origin, served.bounds.origin, is_real};
}

static CGPoint on_screen(CGPoint local, Aim aim) { return CGPointMake(aim.origin.x + local.x, aim.origin.y + local.y); }

/// The same, for the pointer: it goes to the window a thing is in, or to whatever of the window is in front at a place.
static Aim aim_at_place(NSNumber *window, NSNumber *thing, CGPoint local, BOOL is_real) {
    Aim aim = aim_at(window, is_real);
    if (is_real) return aim;
    CGPoint place = on_screen(local, aim);
    aim.window = thing ? bc_window_of(aim.window, thing) : bc_part(aim.window, &place);
    aim.corner = bc_served(aim.window).bounds.origin;
    return aim;
}

static CGEventSourceRef own_source(void) {
    static CGEventSourceRef source;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ source = CGEventSourceCreate(kCGEventSourceStatePrivate); });
    return source;
}

// MARK: The person's front

/// The app that is being used behind the others, and since when it has been, in seconds since the Mac started.
static _Atomic pid_t used;
static NSString *opening;
static _Atomic double used_at, answered_at;
static const double USED_FOR = 4, CLICKED_FOR = 0.5, LET_GO_FOR = 0.2;

void bc_was_answered(void) { answered_at = NSProcessInfo.processInfo.systemUptime; }

/// Whether the person brought an app to the front just now: with a click that did not answer a question, or with Command
/// and Tab.
static BOOL did_person_switch(void) {
    if (CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState) & kCGEventFlagMaskCommand) return YES;
    // An app is only switched to once Command is let go.
    if (CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGEventFlagsChanged) < LET_GO_FOR) return YES;
    double since = CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGEventLeftMouseDown);
    return since < CLICKED_FOR && NSProcessInfo.processInfo.systemUptime - since > answered_at;
}

static ProcessSerialNumber serial_of(pid_t app) {
    ProcessSerialNumber serial = {0};
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    GetProcessForPID(app, &serial);
#pragma clang diagnostic pop
    return serial;
}

static void bring_back(NSRunningApplication *app) {
    id window = bc_element(bc_app(app.processIdentifier), (__bridge NSString *)kAXFocusedWindowAttribute);
    ProcessSerialNumber serial = serial_of(app.processIdentifier);
    const uint32_t as_the_person = 0x200;
    if (!sky_front || sky_front(&serial, window ? bc_window_number(window) : 0, as_the_person)) [app activateWithOptions:0];
}

/// Whether an app has the keyboard, which macOS also gives to one behind the others: for as long as it has a menu open, or
/// shows a question.
static BOOL has_keyboard(pid_t app) {
    ProcessSerialNumber holder = {0}, own = serial_of(app);
    uint32_t connection = 0;
    BOOL is_known = sky_keyboard && !sky_keyboard(&holder, &connection) && own.lowLongOfPSN;
    return is_known && holder.lowLongOfPSN == own.lowLongOfPSN && holder.highLongOfPSN == own.highLongOfPSN;
}

/// Whether what the person types would go to the used app, or to a question of ours, and not to where they are.
static BOOL is_keyboard_taken(void) { return has_keyboard(used) || has_keyboard(getpid()); }

static CFMachPortRef keys;

/// Hands what the person types to the app they are in while the keyboard is taken. Nothing is kept.
static CGEventRef pass_key(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *none) {
    if (type == kCGEventTapDisabledByTimeout) CGEventTapEnable(keys, true);
    if (type != kCGEventKeyDown && type != kCGEventKeyUp) return event;
    pid_t front = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    BOOL is_switching = CGEventGetFlags(event) & kCGEventFlagMaskCommand && CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) == kVK_Tab;
    if (!front || front == used || is_switching || !is_keyboard_taken()) return event;
    CGEventPostToPid(front, event);
    return NULL;
}

/// Watches the keys for as long as an app is used, on a thread of its own so that they never wait for anything.
static void watch_keys(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp), pass_key, NULL);
        if (!keys) return;
        NSThread *thread = [[NSThread alloc] initWithBlock:^{
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(NULL, keys, 0), kCFRunLoopCommonModes);
            [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
                BOOL is_used = NSProcessInfo.processInfo.systemUptime - used_at < USED_FOR;
                if (!is_used && CGEventTapIsEnabled(keys) && !is_keyboard_taken()) CGEventTapEnable(keys, false);
            }];
            CFRunLoopRun();
        }];
        thread.qualityOfService = NSQualityOfServiceUserInteractive;
        [thread start];
    });
    if (keys && !CGEventTapIsEnabled(keys)) CGEventTapEnable(keys, true);
}

/// An app may bring itself to the front, as many do to show an alert, and would then get what the person types. While an
/// app is used behind the others, the front goes straight back to where the person is.
static void keep_front(pid_t app, NSString *path) {
    static NSRunningApplication *front;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        find_symbols();
        front = NSWorkspace.sharedWorkspace.frontmostApplication;
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *change) {
            NSRunningApplication *now = change.userInfo[NSWorkspaceApplicationKey];
            BOOL is_used = now.processIdentifier == used || [now.bundleURL.path isEqual:opening];
            BOOL is_by_itself = is_used && NSProcessInfo.processInfo.systemUptime - used_at < USED_FOR && !did_person_switch();
            if (is_by_itself && front && !front.isTerminated && front.processIdentifier != now.processIdentifier) bring_back(front);
            else front = now;
        }];
    });
    used = app;
    dispatch_async(dispatch_get_main_queue(), ^{ opening = path; });
    used_at = NSProcessInfo.processInfo.systemUptime;
    if (app) watch_keys();
}

void bc_keep_front(pid_t app) { keep_front(app, nil); }

void bc_keep_front_from(NSString *path) { keep_front(0, path); }

static CGEventFlags flags_of(NSArray<NSString *> *mods) {
    CGEventFlags flags = 0;
    if ([mods containsObject:@"command"]) flags |= kCGEventFlagMaskCommand;
    if ([mods containsObject:@"shift"]) flags |= kCGEventFlagMaskShift;
    if ([mods containsObject:@"option"]) flags |= kCGEventFlagMaskAlternate;
    if ([mods containsObject:@"control"]) flags |= kCGEventFlagMaskControl;
    return flags;
}

// MARK: The pointer

static void deliver_pointer(CGEventRef event, CGMouseButton button, Aim aim) {
    if (aim.is_real) return CGEventPost(kCGHIDEventTap, event);
    CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointer, aim.window);
    CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, aim.window);
    if (!sky_post || !sky_set_field || !sky_set_place) return CGEventPostToPid(aim.owner, event);
    const uint32_t button_number = 3, subtype = 7, target_process = 40, target_window = 51;
    const int64_t trackpad = 3;
    sky_set_field(event, button_number, button == kCGMouseButtonRight ? 1 : 0);
    sky_set_field(event, subtype, trackpad);
    // Apps made of web pages trust only an event that says whose it is, and which window's.
    sky_set_field(event, target_process, aim.owner);
    sky_set_field(event, target_window, aim.window);
    CGPoint place = CGEventGetLocation(event);
    sky_set_place(event, place.x - aim.corner.x, place.y - aim.corner.y);
    sky_post(aim.owner, event);
}

static CGPoint place_of(NSDictionary *move) { return CGPointMake([move[@"x"] doubleValue], [move[@"y"] doubleValue]); }

static void send_move(NSString *kind, NSDictionary *move, CGPoint local, CGPoint last, Aim aim) {
    static NSDictionary<NSString *, NSNumber *> *types;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        types = @{@"hover": @(kCGEventMouseMoved), @"down": @(kCGEventLeftMouseDown), @"drag": @(kCGEventLeftMouseDragged), @"up": @(kCGEventLeftMouseUp),
                  @"right_down": @(kCGEventRightMouseDown), @"right_up": @(kCGEventRightMouseUp)};
    });
    CGMouseButton button = [kind hasPrefix:@"right"] ? kCGMouseButtonRight : kCGMouseButtonLeft;
    CGEventRef event = CGEventCreateMouseEvent(aim.is_real ? NULL : own_source(), types[kind].unsignedIntValue, on_screen(local, aim), button);
    if (!event) return;
    CGEventSetIntegerValueField(event, kCGMouseEventClickState, MAX(1, [move[@"clicks"] integerValue]));
    CGEventFlags flags = flags_of(move[@"mods"]);
    if ([kind isEqual:@"drag"]) {
        // Drawing apps want every point there is, and how far it is from the last.
        flags |= kCGEventFlagMaskNonCoalesced;
        CGEventSetIntegerValueField(event, kCGMouseEventDeltaX, lround(local.x - last.x));
        CGEventSetIntegerValueField(event, kCGMouseEventDeltaY, lround(local.y - last.y));
    }
    CGEventSetFlags(event, flags);
    deliver_pointer(event, button, aim);
    CFRelease(event);
}

void bc_point(NSNumber *window, NSNumber *thing, NSArray<NSDictionary *> *moves, BOOL is_real) {
    if (!moves.count) return;
    CGPoint last = place_of(moves[0]), before = CGPointZero;
    Aim aim = aim_at_place(window, thing, last, is_real);
    bc_ghost(on_screen(last, aim), aim.window);
    if (aim.is_real) {
        CGEventRef now = CGEventCreate(NULL);
        before = CGEventGetLocation(now);
        CFRelease(now);
    } else {
        bc_focus_quietly(aim.window);
        usleep(15000);
    }
    static NSDictionary<NSString *, NSNumber *> *pauses;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ pauses = @{@"hover": @20000, @"down": @30000, @"right_down": @30000, @"drag": @8000, @"up": @60000, @"right_up": @60000}; });
    for (NSDictionary *move in moves) {
        CGPoint local = place_of(move);
        if ([move[@"kind"] hasSuffix:@"down"]) bc_ghost_press();
        if ([move[@"kind"] isEqual:@"drag"]) bc_ghost_drag(on_screen(local, aim));
        send_move(move[@"kind"], move, local, last, aim);
        last = local;
        usleep(pauses[move[@"kind"]].unsignedIntValue);
    }
    if (aim.is_real) {
        CGWarpMouseCursorPosition(before);
        CGAssociateMouseAndMouseCursorPosition(true);
    }
}

void bc_scroll(NSNumber *window, CGPoint from, double across, double down, BOOL is_real) {
    Aim aim = aim_at_place(window, nil, from, is_real);
    if (!aim.is_real) bc_focus_quietly(aim.window);
    CGPoint place = on_screen(from, aim);
    const double most = 120;
    int steps = MAX(1, (int)ceil(MAX(fabs(across), fabs(down)) / most));
    for (int n = 0; n < steps; n++) {
        CGEventRef event = CGEventCreateScrollWheelEvent2(aim.is_real ? NULL : own_source(), kCGScrollEventUnitPixel, 2, (int32_t)(-down / steps), (int32_t)(-across / steps), 0);
        if (!event) return;
        CGEventSetLocation(event, place);
        deliver_pointer(event, kCGMouseButtonLeft, aim);
        CFRelease(event);
        usleep(8000);
    }
}

// MARK: Keys

/// Which key types which letter on the keyboard in use. Input sources may only be read on the main thread, so when that
/// is busy this is empty and the keys of an American keyboard are used.
static NSDictionary<NSString *, NSNumber *> *layout(void) {
    __block NSDictionary *found = @{};
    void (^read)(void) = ^{
        TISInputSourceRef source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
        if (!source) return;
        CFDataRef data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData);
        NSMutableDictionary *codes = [NSMutableDictionary dictionary];
        const uint16_t letters_end = 51;
        for (uint16_t code = 0; data && code < letters_end; code++) {
            UInt32 dead = 0;
            UniCharCount length = 0;
            UniChar units[4];
            UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(data), code, kUCKeyActionDown, 0, LMGetKbdType(), kUCKeyTranslateNoDeadKeysMask, &dead, 4, &length, units);
            NSString *letter = [NSString stringWithCharacters:units length:length];
            if (length && !codes[letter]) codes[letter] = @(code);
        }
        CFRelease(source);
        found = codes;
    };
    if (NSThread.isMainThread) {
        read();
        return found;
    }
    dispatch_semaphore_t gate = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        read();
        dispatch_semaphore_signal(gate);
    });
    return dispatch_semaphore_wait(gate, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2)) ? @{} : found;
}

static void deliver_key(CGEventRef event, Aim aim) {
    if (aim.is_real) CGEventPost(kCGHIDEventTap, event); else CGEventPostToPid(aim.owner, event);
}

void bc_strike(NSNumber *window, NSArray<NSDictionary *> *strokes, BOOL is_real) {
    Aim aim = aim_at(window, is_real);
    NSDictionary<NSString *, NSNumber *> *codes = layout();
    for (NSDictionary *stroke in strokes) {
        // Letters are on other keys on other keyboards, and shortcuts go by the letter.
        NSString *letter = [stroke[@"types"] lowercaseString];
        BOOL is_letter = letter.length == 1 && [letter characterAtIndex:0] > ' ' && [letter characterAtIndex:0] < 127;
        NSNumber *key = (is_letter ? codes[letter] : nil) ?: (NSNumber *)stroke[@"code"];
        CGKeyCode code = key.unsignedShortValue;
        CGEventFlags flags = flags_of(stroke[@"mods"]);
        // The arrows, as a keyboard sends them.
        if (code >= kVK_LeftArrow && code <= kVK_UpArrow) flags |= kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn;
        for (int is_down = 1; is_down >= 0; is_down--) {
            CGEventRef event = CGEventCreateKeyboardEvent(aim.is_real ? NULL : own_source(), code, is_down);
            if (!event) continue;
            CGEventSetFlags(event, flags);
            deliver_key(event, aim);
            CFRelease(event);
            usleep(12000);
        }
        usleep(20000);
    }
}

/// An event takes this many units of text at most.
enum { MOST_UNITS = 20 };

static void send_piece(NSString *piece, CGKeyCode code, Aim aim) {
    UniChar units[MOST_UNITS];
    [piece getCharacters:units range:NSMakeRange(0, piece.length)];
    for (int is_down = 1; is_down >= 0; is_down--) {
        CGEventRef event = CGEventCreateKeyboardEvent(aim.is_real ? NULL : own_source(), code, is_down);
        if (!event) continue;
        CGEventSetFlags(event, 0);
        if (is_down) CGEventKeyboardSetUnicodeString(event, piece.length, units);
        deliver_key(event, aim);
        CFRelease(event);
        usleep(1500);
    }
}

/// Whether what has the keys takes words. An app that listens for keys itself, as a calculator or a game does, hears
/// only the first letter of several that come at once.
static BOOL takes_words(Aim aim) {
    pid_t owner = aim.owner ?: NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    id keyed = bc_element(bc_app(owner), (__bridge NSString *)kAXFocusedUIElementAttribute);
    return keyed && bc_value(keyed, (__bridge NSString *)kAXSelectedTextRangeAttribute);
}

/// Types words, whatever keys they are on.
void bc_enter(NSNumber *window, NSString *words, BOOL is_real) {
    Aim aim = aim_at(window, is_real);
    NSDictionary<NSString *, NSNumber *> *codes = takes_words(aim) ? nil : layout();
    [[words componentsSeparatedByString:@"\n"] enumerateObjectsUsingBlock:^(NSString *line, NSUInteger n, BOOL *stop) {
        if (n) bc_strike(window, @[@{@"code": @(kVK_Return), @"types": @"\r", @"mods": @[]}], is_real);
        NSMutableString *piece = [NSMutableString string];
        [line enumerateSubstringsInRange:NSMakeRange(0, line.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *letter, NSRange range, NSRange around, BOOL *end) {
            // A letter is never cut in two.
            if (letter.length > MOST_UNITS) return;
            if (codes) return send_piece(letter, codes[letter.lowercaseString].unsignedShortValue, aim);
            if (piece.length + letter.length > MOST_UNITS) {
                send_piece(piece, 0, aim);
                piece.string = @"";
            }
            [piece appendString:letter];
        }];
        if (piece.length) send_piece(piece, 0, aim);
    }];
}
