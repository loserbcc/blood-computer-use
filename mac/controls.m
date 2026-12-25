// What is in a window: every control and word as Accessibility has them, by numbers that stay theirs from one look to the
// next, and doing things to them.

#import "computer_mac.h"

#define AX(name) ((__bridge NSString *)(name))

static const NSUInteger MOST_CONTROLS = 20000;
static const NSTimeInterval PATIENCE = 8;
static const NSUInteger LONGEST = 4000;
/// Of a list longer than this only the rows that show are read.
static const NSUInteger MANY_ROWS = 60;
/// An app that makes its tree only once asked gets this many looks to do so.
static const int LOOKS = 5;
/// A page may still be loading, and gets this many looks to come.
static const int PAGE_LOOKS = 10;
/// How long Chromium takes to make the whole trees of its pages, in microseconds. It waits two seconds before it begins.
static const useconds_t WAKING = 2400000;
/// How many things of a window are looked through for a menu that is open somewhere in it.
static const NSUInteger MOST_HOLDERS = 400;
static NSString *const EDITABLE = @"AXContentEditable";
static NSString *const SECRET = @"AXSecureTextField";
static NSString *const DATE = @"AXDateTimeArea";

static NSSet<NSString *> *skipped, *window_buttons, *writable, *selectable, *passive, *clipping, *floating, *nameless, *settable;
static NSArray<NSString *> *names, *menu_names;

/// What a number was given to.
@interface BCKnown : NSObject
@property id element;
@property uint32_t window;
@property NSString *role;
@property NSString *name;
@end

@implementation BCKnown
@end

static NSMapTable<id, NSNumber *> *refs;
static NSMutableDictionary<NSNumber *, BCKnown *> *known;
static NSMutableDictionary<NSNumber *, id> *windows;
/// The apps that were asked to make their trees.
static NSMutableSet<NSNumber *> *asked;
/// The windows of web apps that were waited for once, and had no page.
static NSMutableSet<NSNumber *> *pageless;
/// Whether an app shows pages with Chromium, by the number of its process.
static NSMutableDictionary<NSNumber *, NSNumber *> *chromium;
/// The ones of those that were woken.
static NSMutableSet<NSNumber *> *woken;
static NSInteger last_ref;
static NSObject *guard;

static NSSet *set_of(NSString *words) { return [NSSet setWithArray:[words componentsSeparatedByString:@" "]]; }

__attribute__((constructor)) static void make(void) {
    skipped = set_of(@"AXValueIndicator AXScrollBar AXSplitter AXGrowArea AXMenuBar");
    window_buttons = set_of(@"AXCloseButton AXMinimizeButton AXZoomButton AXFullScreenButton");
    writable = set_of(@"AXTextField AXTextArea AXComboBox AXSearchField");
    selectable = set_of(@"AXRow AXCell AXOutlineRow AXTab AXRadioButton AXGroup AXImage");
    // These hold others and do nothing themselves, so the app is not asked what they do.
    passive = set_of(@"AXStaticText AXHeading AXColumn AXToolbar AXSplitGroup AXTabGroup AXRadioGroup AXLayoutArea AXLayoutItem AXWebArea AXTable AXOutline AXWindow AXSheet AXPopover AXScrollArea");
    clipping = set_of(@"AXScrollArea AXWebArea");
    // These are drawn over their window, wherever in it they belong.
    floating = set_of(@"AXMenu AXPopover AXSheet AXDrawer AXWindow");
    nameless = set_of(@"AXRow AXCell AXGroup AXScrollArea");
    settable = set_of(@"AXSlider AXValueIndicator AXIncrementor AXColorWell AXDateTimeArea");
    names = @[
        AX(kAXRoleAttribute), AX(kAXSubroleAttribute), AX(kAXTitleAttribute), AX(kAXDescriptionAttribute), AX(kAXValueAttribute), AX(kAXPlaceholderValueAttribute), AX(kAXEnabledAttribute), AX(kAXFocusedAttribute),
        AX(kAXSelectedAttribute), AX(kAXDisclosingAttribute), AX(kAXExpandedAttribute), AX(kAXPositionAttribute), AX(kAXSizeAttribute), AX(kAXChildrenAttribute), AX(kAXTitleUIElementAttribute), AX(kAXURLAttribute),
        AX(kAXVerticalScrollBarAttribute), AX(kAXHorizontalScrollBarAttribute),
    ];
    menu_names = [names arrayByAddingObjectsFromArray:@[AX(kAXMenuItemCmdCharAttribute), AX(kAXMenuItemCmdModifiersAttribute), AX(kAXMenuItemMarkCharAttribute)]];
    refs = [NSMapTable strongToStrongObjectsMapTable];
    known = [NSMutableDictionary dictionary];
    windows = [NSMutableDictionary dictionary];
    asked = [NSMutableSet set];
    pageless = [NSMutableSet set];
    chromium = [NSMutableDictionary dictionary];
    woken = [NSMutableSet set];
    guard = [NSObject new];
}

static NSString *role_of(id element) { return bc_text(bc_value(element, AX(kAXRoleAttribute))); }
static BOOL is_row(NSString *role) { return [role isEqual:@"AXRow"] || [role isEqual:@"AXCell"]; }

// MARK: Dates

/// Which parts of a date a field shows, as bits. A field with a time only still holds a whole date.
typedef NS_OPTIONS(NSUInteger, Parts) { HAS_TIME = 1 << 2, HAS_SECONDS = 1 << 1, HAS_MONTH = 1 << 6, HAS_DAY = 1 << 5 };

static Parts parts_of(id element) {
    NSNumber *parts = bc_value(element, @"AXDateTimeComponents");
    return [parts isKindOfClass:NSNumber.class] ? parts.unsignedIntegerValue : HAS_TIME | HAS_MONTH | HAS_DAY;
}

static NSDateFormatter *formatter(NSString *pattern) {
    NSDateFormatter *made = [NSDateFormatter new];
    made.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    made.dateFormat = pattern;
    return made;
}

/// The date a field holds, in one way whatever the person's own is, such as “2026-12-27” or “12:00”.
static NSString *date_in(id element) {
    NSDate *date = bc_value(element, AX(kAXValueAttribute));
    if (![date isKindOfClass:NSDate.class]) return nil;
    Parts parts = parts_of(element);
    NSMutableArray *patterns = [NSMutableArray array];
    if (parts & HAS_MONTH) [patterns addObject:parts & HAS_DAY ? @"yyyy-MM-dd" : @"yyyy-MM"];
    if (parts & HAS_TIME) [patterns addObject:parts & HAS_SECONDS ? @"HH:mm:ss" : @"HH:mm"];
    return patterns.count ? [formatter([patterns componentsJoinedByString:@" "]) stringFromDate:date] : nil;
}

/// The date in some words, however a person would write it, or nil if none of `parts` is in them. The rest stays as it is
/// in `before`.
static NSDate *date_of(NSString *words, NSDate *before, Parts parts) {
    NSCalendar *calendar = NSCalendar.currentCalendar;
    const NSCalendarUnit days = NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay, times = NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
    NSDictionary<NSString *, NSNumber *> *ways = @{
        @"yyyy-MM-dd HH:mm:ss": @(days | times), @"yyyy-MM-dd HH:mm": @(days | times), @"yyyy-MM-dd h:mm a": @(days | times), @"yyyy-MM-dd": @(days),
        @"HH:mm:ss": @(times), @"HH:mm": @(times), @"h:mm a": @(times), @"h:mma": @(times), @"h a": @(times), @"ha": @(times),
    };
    NSDate *found = nil;
    NSCalendarUnit said = 0;
    for (NSString *pattern in ways) {
        NSDate *read = [formatter(pattern) dateFromString:words];
        if (read) found = read, said = ways[pattern].unsignedIntegerValue;
    }
    if (!found) {
        NSTextCheckingResult *match = [[NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeDate error:NULL] firstMatchInString:words options:0 range:NSMakeRange(0, words.length)];
        if (match.range.length != words.length) return nil;
        found = match.date;
        // Words without a time are read as noon, and it cannot be told from one that was said.
        BOOL has_time = [words rangeOfString:@"\\d:\\d|\\d ?[ap]\\.?m|noon|midnight" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound;
        said = has_time ? days | times : days;
    }
    said &= (parts & HAS_MONTH ? days : 0) | (parts & HAS_TIME ? times : 0);
    if (!said) return nil;
    NSDateComponents *whole = [calendar components:days | times fromDate:before], *new = [calendar components:said fromDate:found];
    for (NSNumber *unit in @[@(NSCalendarUnitYear), @(NSCalendarUnitMonth), @(NSCalendarUnitDay), @(NSCalendarUnitHour), @(NSCalendarUnitMinute), @(NSCalendarUnitSecond)]) {
        if (said & unit.unsignedIntegerValue) [whole setValue:[new valueForComponent:unit.unsignedIntegerValue] forComponent:unit.unsignedIntegerValue];
    }
    return [calendar dateFromComponents:whole];
}

/// The first `LONGEST` units of some words, without cutting a letter in two.
static NSString *cut(NSString *words) {
    return words.length > LONGEST ? [words substringToIndex:[words rangeOfComposedCharacterSequenceAtIndex:LONGEST].location] : words;
}

/// Looks again for a moment until something is so.
static BOOL comes_true(BOOL (^is_so)(void)) {
    for (int n = 0; n < 12; n++) {
        if (is_so()) return YES;
        usleep(20000);
    }
    return NO;
}

// MARK: Finding

id bc_window(uint32_t number) {
    pid_t owner = bc_served(number).owner;
    @synchronized(guard) {
        id window = windows[@(number)];
        if (window && bc_window_number(window) == number) return window;
    }
    for (id window in bc_elements(bc_app(owner), AX(kAXWindowsAttribute))) {
        if (bc_window_number(window) != number) continue;
        @synchronized(guard) { windows[@(number)] = window; }
        return window;
    }
    bc_refuse(@"The window w%u does not answer. It may be on another desktop: raise it first, or look again.", number);
}

static NSNumber *number(id element, uint32_t window, NSString *role, NSString *name) {
    @synchronized(guard) {
        NSNumber *ref = [refs objectForKey:element];
        if (!ref) {
            ref = @(++last_ref);
            [refs setObject:ref forKey:element];
        }
        BCKnown *one = [BCKnown new];
        one.element = element;
        one.window = window;
        one.role = role;
        one.name = name;
        known[ref] = one;
        return ref;
    }
}

/// The first words inside something, which rows are told apart by.
static NSString *first_words(id element) {
    NSMutableArray *ahead = [NSMutableArray arrayWithObject:element];
    for (int n = 0; n < 12 && ahead.count; n++) {
        id next = ahead.lastObject;
        [ahead removeLastObject];
        NSDictionary *values = bc_read(next, @[AX(kAXRoleAttribute), AX(kAXTitleAttribute), AX(kAXDescriptionAttribute), AX(kAXValueAttribute), AX(kAXChildrenAttribute)]);
        NSString *role = bc_text(values[AX(kAXRoleAttribute)]);
        if ([role isEqual:@"AXStaticText"] || [role isEqual:@"AXTextField"]) {
            NSString *words = bc_text(values[AX(kAXValueAttribute)]) ?: bc_text(values[AX(kAXTitleAttribute)]) ?: bc_text(values[AX(kAXDescriptionAttribute)]);
            if (words) return cut(words);
        }
        [ahead addObjectsFromArray:[values[AX(kAXChildrenAttribute)] reverseObjectEnumerator].allObjects ?: @[]];
    }
    return nil;
}

/// What a number was given to, if it is still that thing.
static BCKnown *found(NSNumber *ref) {
    BCKnown *one;
    @synchronized(guard) { one = known[ref]; }
    if (!one) bc_refuse(@"There is no e%@. Look at the window again.", ref);
    NSDictionary *values = bc_read(one.element, @[AX(kAXRoleAttribute), AX(kAXTitleAttribute), AX(kAXDescriptionAttribute)]);
    NSString *role = bc_text(values[AX(kAXRoleAttribute)]);
    if (!role) bc_refuse(@"e%@ is gone. Look at the window again.", ref);
    // Lists put other things into rows they already have.
    NSString *now = is_row(role) ? first_words(one.element) : bc_text(values[AX(kAXTitleAttribute)]) ?: bc_text(values[AX(kAXDescriptionAttribute)]);
    if (![role isEqual:one.role] || (one.name && now && ![now isEqual:one.name])) bc_refuse(@"e%@ is now “%@”. Look at the window again.", ref, now ?: role);
    return one;
}

// MARK: Reading

/// The words of an editor that keeps them out of its value, as those made of web pages do.
static NSString *marked(id element) {
    id range = bc_answer(element, @"AXTextMarkerRangeForUIElement", element);
    id start = range ? nil : bc_value(element, @"AXStartTextMarker"), end = range ? nil : bc_value(element, @"AXEndTextMarker");
    if (start && end) range = bc_answer(element, @"AXTextMarkerRangeForUnorderedTextMarkers", @[start, end]);
    NSString *words = range ? bc_text(bc_answer(element, @"AXStringForTextMarkerRange", range)) : nil;
    if (words) return words;
    id visible = bc_value(element, AX(kAXVisibleCharacterRangeAttribute));
    return visible ? bc_text(bc_answer(element, AX(kAXStringForRangeParameterizedAttribute), visible)) : nil;
}

static NSString *words_in(id element) { return bc_text(bc_value(element, AX(kAXValueAttribute))) ?: date_in(element) ?: marked(element) ?: @""; }

/// What something without a name shows: the words or pictures in it, or its help.
static NSString *guessed(id element, NSArray *children) {
    NSMutableArray *words = [NSMutableArray array];
    for (id child in [children subarrayWithRange:NSMakeRange(0, MIN(children.count, 6u))]) {
        NSDictionary *values = bc_read(child, @[AX(kAXRoleAttribute), AX(kAXTitleAttribute), AX(kAXDescriptionAttribute), AX(kAXValueAttribute)]);
        NSString *role = bc_text(values[AX(kAXRoleAttribute)]);
        if (![role isEqual:@"AXStaticText"] && ![role isEqual:@"AXImage"]) continue;
        NSString *said = bc_text(values[AX(kAXValueAttribute)]) ?: bc_text(values[AX(kAXTitleAttribute)]) ?: bc_text(values[AX(kAXDescriptionAttribute)]);
        if (said) [words addObject:said];
    }
    if (words.count) return [words componentsJoinedByString:@" "];
    NSString *help = bc_text(bc_value(element, AX(kAXHelpAttribute)));
    if (help) return help;
    // Nothing else tells the start of an event from its end. Those that begin so were given by nobody.
    if ([role_of(element) isEqual:DATE]) {
        NSString *given = bc_text(bc_value(element, AX(kAXIdentifierAttribute)));
        return [given hasPrefix:@"_NS"] ? nil : given;
    }
    // The name of one of Apple's own symbols says what a button with only a picture does.
    NSString *symbol = bc_text(bc_value(element, AX(kAXIdentifierAttribute)));
    if (!symbol || symbol.length > 60 || ![NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]) return nil;
    return [symbol stringByReplacingOccurrencesOfString:@"." withString:@" "];
}

/// The things in a long list that show, by what the app says of them.
static NSArray *showing(id element, NSString *role, NSArray *children) {
    if (children.count <= MANY_ROWS) return children;
    BOOL is_table = [role isEqual:@"AXTable"] || [role isEqual:@"AXOutline"];
    NSSet *visible = [NSSet setWithArray:bc_elements(element, is_table ? AX(kAXVisibleRowsAttribute) : AX(kAXVisibleChildrenAttribute))];
    if (!visible.count) return children;
    NSSet *rows = is_table ? [NSSet setWithArray:bc_elements(element, AX(kAXRowsAttribute))] : [NSSet setWithArray:children];
    return [children filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id child, NSDictionary *bindings) {
        (void)bindings;
        return ![rows containsObject:child] || [visible containsObject:child];
    }]];
}

static BOOL can_write(id element) {
    if (bc_can_set(element, AX(kAXValueAttribute)) || bc_can_set(element, AX(kAXSelectedTextAttribute))) return YES;
    return bc_can_set(element, AX(kAXSelectedTextRangeAttribute)) && bc_can_set(element, AX(kAXFocusedAttribute));
}

static NSArray<NSString *> *abilities(id element, NSString *role, NSString *kind, NSDictionary *values) {
    static NSDictionary<NSString *, NSString *> *deeds;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        deeds = @{AX(kAXPressAction): @"press", AX(kAXPickAction): @"press", AX(kAXConfirmAction): @"confirm", AX(kAXCancelAction): @"cancel", AX(kAXIncrementAction): @"step", @"AXOpen": @"open"};
    });
    NSMutableOrderedSet *can = [NSMutableOrderedSet orderedSet];
    BOOL is_editable = [kind isEqual:EDITABLE];
    if (([writable containsObject:role] || is_editable) && can_write(element)) [can addObject:@"type"];
    if (![passive containsObject:role] || is_editable) {
        for (NSString *action in bc_actions(element)) if (deeds[action]) [can addObject:deeds[action]];
    }
    if ([settable containsObject:role] && bc_can_set(element, AX(kAXValueAttribute))) [can addObject:@"set"];
    if ([selectable containsObject:role] && values[AX(kAXSelectedAttribute)] && bc_can_set(element, AX(kAXSelectedAttribute))) [can addObject:@"select"];
    if ([role isEqual:@"AXScrollArea"] && (values[AX(kAXVerticalScrollBarAttribute)] || values[AX(kAXHorizontalScrollBarAttribute)])) [can addObject:@"scroll"];
    return can.array;
}

/// The keys that do the same as a menu item.
static NSString *shortcut(NSDictionary *values) {
    NSString *letter = bc_text(values[AX(kAXMenuItemCmdCharAttribute)]);
    if (!letter) return nil;
    NSInteger held = [values[AX(kAXMenuItemCmdModifiersAttribute)] integerValue];
    return [NSString stringWithFormat:@"%@%@%@%@%@", held & kAXMenuItemModifierControl ? @"ctrl+" : @"", held & kAXMenuItemModifierOption ? @"option+" : @"", held & kAXMenuItemModifierShift ? @"shift+" : @"", held & kAXMenuItemModifierNoCommand ? @"" : @"cmd+", letter.lowercaseString];
}

static NSString *title_of(NSDictionary *values) { return bc_text(values[AX(kAXTitleAttribute)]) ?: bc_text(values[AX(kAXDescriptionAttribute)]); }

typedef struct {
    uint32_t window;
    CGRect frame;
    /// Also what is scrolled out of view.
    BOOL is_whole;
    BOOL is_menu;
} Walk;

/// One thing on the way through a window: it, how deep it is, and what of the window may show it.
@interface BCStep : NSObject
@property id element;
@property NSUInteger depth;
@property CGRect clip;
@end

@implementation BCStep
@end

/// What there is to say of one thing, without what is not so.
static NSMutableDictionary *control_of(id element, NSString *role, NSDictionary *values, NSArray *children, Walk walk, id keyed) {
    NSString *kind = bc_text(values[AX(kAXSubroleAttribute)]);
    NSMutableDictionary *control = [NSMutableDictionary dictionary];
    control[@"role"] = [role hasPrefix:@"AX"] ? [role substringFromIndex:2] : role;
    control[@"kind"] = [kind hasPrefix:@"AX"] ? [kind substringFromIndex:2] : kind;
    BOOL is_secret = [kind isEqual:SECRET], is_disabled = [values[AX(kAXEnabledAttribute)] isEqual:@NO];
    if (is_secret) control[@"secret"] = @YES;
    if (is_disabled) control[@"disabled"] = @YES;
    // Cells often say they have the keyboard when only their list does, so the app is believed first.
    if (keyed ? [keyed isEqual:element] : [values[AX(kAXFocusedAttribute)] isEqual:@YES]) control[@"focused"] = @YES;
    if ([values[AX(kAXSelectedAttribute)] isEqual:@YES]) control[@"selected"] = @YES;
    id is_open = values[AX(kAXDisclosingAttribute)] ?: values[AX(kAXExpandedAttribute)] ?: [role isEqual:@"AXDisclosureTriangle"] ? values[AX(kAXValueAttribute)] : nil;
    if ([is_open isKindOfClass:NSNumber.class]) control[@"open"] = @([is_open boolValue]);
    control[@"hint"] = bc_text(values[AX(kAXPlaceholderValueAttribute)]);
    if ([role isEqual:@"AXLink"] || [role isEqual:@"AXWebArea"]) control[@"address"] = bc_text(values[AX(kAXURLAttribute)]);
    CGRect place;
    if (bc_rect(values, &place)) control[@"place"] = bc_whole(CGRectOffset(place, -walk.frame.origin.x, -walk.frame.origin.y));
    NSArray *can = is_disabled ? @[] : abilities(element, role, kind, values);
    if (can.count) control[@"can"] = can;
    if (!is_secret) {
        NSString *words = bc_text(values[AX(kAXValueAttribute)]) ?: [role isEqual:DATE] ? date_in(element) : nil;
        if (!words && ([writable containsObject:role] || [kind isEqual:EDITABLE])) words = marked(element);
        if (words.length > LONGEST) control[@"cut"] = @YES;
        control[@"value"] = cut(words);
    }
    NSString *name = title_of(values);
    id label = values[AX(kAXTitleUIElementAttribute)];
    if (!name && label) name = bc_text(bc_value(label, AX(kAXValueAttribute))) ?: bc_text(bc_value(label, AX(kAXTitleAttribute)));
    if (!name && can.count && ![nameless containsObject:role]) name = guessed(element, children);
    control[@"name"] = name;
    if (walk.is_menu) {
        control[@"keys"] = shortcut(values);
        if (bc_text(values[AX(kAXMenuItemMarkCharAttribute)])) control[@"selected"] = @YES;
    }
    control[@"id"] = number(element, walk.window, role, is_row(role) ? nil : title_of(values));
    return control;
}

/// Counts something out of view to what holds it.
static void count_left(NSArray<NSMutableDictionary *> *controls, NSUInteger depth) {
    for (NSMutableDictionary *holder in controls.reverseObjectEnumerator) {
        if ([holder[@"depth"] unsignedIntegerValue] >= depth) continue;
        holder[@"left"] = @([holder[@"left"] unsignedIntegerValue] + 1);
        return;
    }
}

/// Rows are told apart by the first words in them, as lists put other things into the same ones.
static void name_rows(NSArray<NSMutableDictionary *> *controls) {
    @synchronized(guard) {
        for (NSUInteger n = 0; n < controls.count; n++) {
            NSDictionary *row = controls[n];
            if (![row[@"role"] isEqual:@"Row"] && ![row[@"role"] isEqual:@"Cell"]) continue;
            for (NSUInteger m = n + 1; m < controls.count && [controls[m][@"depth"] integerValue] > [row[@"depth"] integerValue]; m++) {
                NSDictionary *inside = controls[m];
                if (![inside[@"role"] isEqual:@"StaticText"] && ![inside[@"role"] isEqual:@"TextField"]) continue;
                NSString *words = inside[@"value"] ?: inside[@"name"];
                if (!words) continue;
                known[row[@"id"]].name = words;
                break;
            }
        }
    }
}

/// Everything in something, as `controls`. `part` says that there was more than could be read, `page` that there is a web
/// page, and `empty_page` that there is one with nothing in it.
static NSDictionary *walked(id root, Walk walk, id keyed) {
    NSMutableArray<NSMutableDictionary *> *controls = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    BOOL is_part = NO, has_page = NO, has_empty_page = NO;
    BCStep *first = [BCStep new];
    first.element = root;
    first.clip = CGRectInfinite;
    NSMutableArray<BCStep *> *ahead = [NSMutableArray arrayWithObject:first];
    NSTimeInterval end = NSProcessInfo.processInfo.systemUptime + PATIENCE;
    while (ahead.count) @autoreleasepool {
        BCStep *step = ahead.lastObject;
        [ahead removeLastObject];
        if ([seen containsObject:step.element]) continue;
        [seen addObject:step.element];
        if (controls.count >= MOST_CONTROLS || NSProcessInfo.processInfo.systemUptime > end) {
            is_part = YES;
            break;
        }
        NSDictionary *values = bc_read(step.element, walk.is_menu ? menu_names : names);
        NSString *role = bc_text(values[AX(kAXRoleAttribute)]), *kind = bc_text(values[AX(kAXSubroleAttribute)]);
        if (!role || [skipped containsObject:role] || (kind && [window_buttons containsObject:kind])) continue;
        NSArray *children = [values[AX(kAXChildrenAttribute)] isKindOfClass:NSArray.class] ? values[AX(kAXChildrenAttribute)] : @[];
        // An app with documents makes its File menu when first asked for it, and says only the next time what is in it.
        if (!children.count && [role isEqual:@"AXMenu"]) children = bc_elements(step.element, AX(kAXChildrenAttribute));
        CGRect place = CGRectNull, clip = [floating containsObject:role] ? CGRectInfinite : step.clip;
        BOOL has_place = bc_rect(values, &place);
        BOOL is_hidden = has_place && place.size.width > 0 && place.size.height > 0 && !CGRectIntersectsRect(place, clip);
        // A row out of view holds nothing in view.
        if (is_hidden && !walk.is_whole && controls.count) {
            count_left(controls, step.depth);
            continue;
        }
        NSMutableDictionary *control = control_of(step.element, role, values, children, walk, keyed);
        control[@"depth"] = @(step.depth);
        if (is_hidden) control[@"hidden"] = @YES;
        if ([role isEqual:@"AXWebArea"]) {
            has_page = YES;
            if (!children.count) has_empty_page = YES;
        }
        NSArray *shown = walk.is_whole ? children : showing(step.element, role, children);
        if (shown.count < children.count) control[@"left"] = @(children.count - shown.count);
        [controls addObject:control];
        CGRect inner = has_place && [clipping containsObject:role] ? CGRectIntersection(clip, place) : clip;
        for (id child in shown.reverseObjectEnumerator) {
            BCStep *next = [BCStep new];
            next.element = child;
            next.depth = step.depth + 1;
            next.clip = inner;
            [ahead addObject:next];
        }
    }
    name_rows(controls);
    return @{@"controls": controls, @"part": @(is_part), @"page": @(has_page), @"empty_page": @(has_empty_page)};
}

/// Whether an app shows pages with Chromium, as Chrome, Brave and Electron apps do. Each has a helper that draws them.
static BOOL is_chromium(pid_t owner) {
    @synchronized(guard) {
        NSNumber *known_already = chromium[@(owner)];
        if (known_already) return known_already.boolValue;
    }
    NSString *const renderer = @"Helper (Renderer).app";
    NSString *frameworks = [[NSRunningApplication runningApplicationWithProcessIdentifier:owner].bundleURL.path stringByAppendingPathComponent:@"Contents/Frameworks"];
    BOOL is_one = NO;
    for (NSString *name in frameworks ? [NSFileManager.defaultManager contentsOfDirectoryAtPath:frameworks error:NULL] : @[]) {
        if ([name hasSuffix:renderer]) is_one = YES;
        if (is_one || ![name hasSuffix:@".framework"]) continue;
        NSString *helpers = [[frameworks stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"Versions/Current/Helpers"];
        for (NSString *helper in [NSFileManager.defaultManager contentsOfDirectoryAtPath:helpers error:NULL]) if ([helper hasSuffix:renderer]) is_one = YES;
    }
    @synchronized(guard) { chromium[@(owner)] = @(is_one); }
    return is_one;
}

/// Has Chromium make the whole trees of its pages. Until then it has none, or only half of one once anything has read from
/// it, in which nothing can be pressed and words are taken without being written.
static void wake(pid_t owner, id app) {
    NSString *const whole = @"AXEnhancedUserInterface";
    if (!is_chromium(owner) || [bc_value(app, whole) isEqual:@YES]) return;
    @synchronized(guard) {
        if ([woken containsObject:@(owner)]) return;
        [woken addObject:@(owner)];
    }
    // It answers that it cannot do this, and does it.
    bc_set(app, whole, @YES);
    usleep(WAKING);
}

/// Whether an app has said next to nothing of a window.
static BOOL is_wanting(NSDictionary *walk) {
    if ([walk[@"empty_page"] boolValue]) return YES;
    int count = 0;
    for (NSDictionary *control in walk[@"controls"]) if ((control[@"name"] || control[@"value"]) && ++count == 2) return NO;
    return YES;
}

/// What Return presses in a window, or in the sheet over it.
static NSString *default_button(id window) {
    id around = window;
    for (id child in bc_elements(window, AX(kAXChildrenAttribute))) if ([role_of(child) isEqual:@"AXSheet"]) around = child;
    id button = bc_element(around, AX(kAXDefaultButtonAttribute));
    return button ? bc_text(bc_value(button, AX(kAXTitleAttribute))) : nil;
}

/// What is in the windows without a title that hang on one, such as the suggestions under a field. Most apps do not say that
/// they have them, and what is in them would be missed.
static NSArray<NSMutableDictionary *> *hanging_on(uint32_t number, id app, Walk walk, id keyed) {
    NSMutableArray *controls = [NSMutableArray array];
    for (id window in bc_elements(app, AX(kAXChildrenAttribute))) {
        uint32_t other = bc_is_nameless(window) ? bc_window_number(window) : 0;
        if (!other || other == number || bc_base(other) != number) continue;
        for (NSMutableDictionary *control in walked(window, walk, keyed)[@"controls"]) {
            control[@"depth"] = @([control[@"depth"] intValue] + 1);
            [controls addObject:control];
        }
    }
    return controls;
}

NSDictionary *bc_view(uint32_t number, NSNumber *within, BOOL is_whole) {
    id window = bc_window(number);
    pid_t owner = bc_served(number).owner;
    bc_watch(owner);
    bc_keep_front(owner);
    id app = bc_app(owner), root = within ? found(within).element : window;
    id keyed = bc_element(app, AX(kAXFocusedUIElementAttribute));
    wake(owner, app);
    NSDictionary *walk = walked(root, (Walk){number, bc_frame(window), is_whole, NO}, keyed);
    BOOL is_web = !within && is_chromium(owner);
    @synchronized(guard) { is_web = is_web && ![pageless containsObject:@(number)]; }
    for (int n = 0; is_web && n < PAGE_LOOKS && ![walk[@"page"] boolValue]; n++) {
        usleep(200000);
        walk = walked(root, (Walk){number, bc_frame(window), is_whole, NO}, keyed);
    }
    // Apps made of web pages say what is in them only to those who ask, and take a moment.
    for (NSString *name in within ? @[] : @[@"AXManualAccessibility", @"AXEnhancedUserInterface"]) {
        if (!is_wanting(walk) && (!is_web || [walk[@"page"] boolValue])) break;
        @synchronized(guard) {
            if ([asked containsObject:@(owner)] && [name isEqual:@"AXManualAccessibility"]) continue;
            [asked addObject:@(owner)];
        }
        bc_set(app, name, @YES);
        for (int n = 0; n < LOOKS && is_wanting(walk); n++) {
            usleep(200000);
            walk = walked(root, (Walk){number, bc_frame(window), is_whole, NO}, keyed);
        }
    }
    // A window without a page, such as one for downloads, is not waited for again.
    if (is_web && ![walk[@"page"] boolValue]) @synchronized(guard) { [pageless addObject:@(number)]; }
    NSArray *controls = walk[@"controls"];
    if (!within) controls = [controls arrayByAddingObjectsFromArray:hanging_on(number, app, (Walk){number, bc_frame(window), is_whole, NO}, keyed)];
    NSMutableDictionary *view = [@{
        @"app": [NSRunningApplication runningApplicationWithProcessIdentifier:owner].localizedName ?: @"", @"title": bc_text(bc_value(window, AX(kAXTitleAttribute))) ?: @"", @"place": bc_whole(bc_frame(window)),
        @"controls": controls, @"part": walk[@"part"],
    } mutableCopy];
    view[@"default_button"] = default_button(window);
    return view;
}

NSString *bc_words(NSNumber *ref) {
    BCKnown *one = found(ref);
    if ([bc_text(bc_value(one.element, AX(kAXSubroleAttribute))) isEqual:SECRET]) bc_refuse(@"What is in a password field is not shown.");
    NSString *words = words_in(one.element);
    if (words.length) return words;
    NSMutableArray *said = [NSMutableArray array];
    for (NSDictionary *control in walked(one.element, (Walk){one.window, CGRectZero, YES, NO}, nil)[@"controls"]) {
        NSString *part = control[@"value"] ?: control[@"name"];
        if (part) [said addObject:part];
    }
    return [said componentsJoinedByString:@"\n"];
}

// MARK: Menus

NSArray *bc_menus(uint32_t window, NSString *named) {
    id bar = bc_element(bc_app(bc_served(window).owner), AX(kAXMenuBarAttribute));
    if (!bar) bc_refuse(@"That app has no menus.");
    NSMutableArray *all = [bc_elements(bar, AX(kAXChildrenAttribute)) mutableCopy];
    // The first is the Apple menu, which is every app's.
    if (all.count) [all removeObjectAtIndex:0];
    NSMutableArray *menus = [NSMutableArray array], *titles = [NSMutableArray array];
    for (id item in all) {
        NSString *title = bc_text(bc_value(item, AX(kAXTitleAttribute)));
        if (named && title && [title localizedCaseInsensitiveCompare:named] == NSOrderedSame) return walked(item, (Walk){window, CGRectZero, YES, YES}, nil)[@"controls"];
        if (!title) continue;
        [titles addObject:title];
        [menus addObject:@{@"id": number(item, window, @"AXMenuBarItem", title), @"depth": @0, @"role": @"MenuBarItem", @"name": title}];
    }
    if (named) bc_refuse(@"There is no menu “%@”. There are %@.", named, [titles componentsJoinedByString:@", "]);
    return menus;
}

/// The menu that is open somewhere in a window. That of a list in a web page is several groups down from the window, beside
/// the page and not in it, so pages are not looked through.
static id menu_in(id window) {
    NSMutableArray *ahead = [NSMutableArray arrayWithObject:window];
    for (NSUInteger n = 0; n < ahead.count && n < MOST_HOLDERS; n++) {
        for (id child in bc_elements(ahead[n], AX(kAXChildrenAttribute))) {
            NSString *role = role_of(child);
            if ([role isEqual:@"AXMenu"] && !CGRectIsEmpty(bc_frame(child))) return child;
            if (role && ![skipped containsObject:role] && ![role isEqual:@"AXWebArea"] && ![role isEqual:@"AXMenu"]) [ahead addObject:child];
        }
    }
    return nil;
}

/// The items of the menu that is open, such as that of a pop-up button. It belongs to its button, or to the app while it
/// is open, or to its window when it is that of a web page.
NSArray *bc_unfolded(NSNumber *ref) {
    BCKnown *one = found(ref);
    // Chromium has a menu in the button of a list whether it is open or not, and the one that opens is another.
    BOOL is_web = is_chromium(bc_owner(one.element));
    NSSet *kinds = is_web ? [NSSet set] : set_of(@"AXMenu AXList AXScrollArea");
    for (int n = 0; n < 40; n++) {
        id menu = nil;
        for (id child in bc_elements(one.element, AX(kAXChildrenAttribute))) if (!menu && [kinds containsObject:role_of(child) ?: @""]) menu = child;
        if (!menu) for (id child in bc_elements(bc_app(bc_owner(one.element)), AX(kAXChildrenAttribute))) if (!menu && [role_of(child) isEqual:@"AXMenu"]) menu = child;
        // This asks for much more, so it is not done each time.
        if (!menu && n % 8 == 4) menu = menu_in(bc_window(one.window));
        if (menu) return walked(menu, (Walk){one.window, CGRectZero, YES, YES}, nil)[@"controls"];
        usleep(25000);
    }
    return @[];
}

// MARK: Doing

/// Whether the app took it. NO means that nothing was done, so another way may be tried.
static BOOL act(id element, NSNumber *ref, NSArray<NSString *> *actions) {
    NSArray *there = bc_actions(element);
    for (NSString *action in actions) {
        if (![there containsObject:action]) continue;
        AXError error = bc_act(element, action);
        if (error == kAXErrorInvalidUIElement) bc_refuse(@"e%@ is gone. Look at the window again.", ref);
        // When it cannot complete, it was sent, and the app is busy with what it started, such as a dialog.
        return error == kAXErrorSuccess || error == kAXErrorCannotComplete;
    }
    return NO;
}

/// Shows the person where something is about to be done.
static void show_place(BCKnown *one, BOOL is_press) {
    CGRect frame = bc_frame(one.element);
    if (CGRectIsEmpty(frame) || CGRectIsNull(frame)) return;
    bc_ghost(CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame)), one.window);
    if (is_press) bc_ghost_press();
}

BOOL bc_perform(NSNumber *ref, NSString *deed) {
    static NSDictionary<NSString *, NSArray *> *actions;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        actions = @{@"press": @[AX(kAXPressAction), AX(kAXPickAction)], @"menu": @[AX(kAXShowMenuAction)], @"open": @[@"AXOpen"], @"increment": @[AX(kAXIncrementAction)], @"decrement": @[AX(kAXDecrementAction)], @"reveal": @[@"AXScrollToVisible"]};
    });
    BCKnown *one = found(ref);
    id element = one.element;
    bc_keep_front(bc_served(one.window).owner);
    if (![deed isEqual:@"reveal"]) show_place(one, YES);
    if (actions[deed]) return act(element, ref, actions[deed]);
    if ([deed isEqual:@"select"]) return bc_can_set(element, AX(kAXSelectedAttribute)) && bc_set(element, AX(kAXSelectedAttribute), @YES);
    for (NSString *name in @[AX(kAXDisclosingAttribute), AX(kAXExpandedAttribute)]) if (bc_can_set(element, name) && bc_set(element, name, @([deed isEqual:@"expand"]))) return YES;
    return NO;
}

static BOOL write_number(id element, NSNumber *ref, NSNumber *before, NSString *words) {
    NSScanner *scanner = [NSScanner scannerWithString:words];
    double wanted;
    if (![scanner scanDouble:&wanted] || !scanner.isAtEnd) bc_refuse(@"e%@ takes a number.", ref);
    bc_set(element, AX(kAXValueAttribute), @(wanted));
    return comes_true(^BOOL {
        NSNumber *now = bc_value(element, AX(kAXValueAttribute));
        return [now isKindOfClass:NSNumber.class] && (fabs(now.doubleValue - wanted) < 0.001 || ![now isEqual:before]);
    });
}

static void write_date(id element, NSNumber *ref, NSDate *before, NSString *words) {
    Parts parts = parts_of(element);
    NSDate *wanted = date_of(words, before, parts);
    if (!wanted) bc_refuse(@"e%@ takes %@.", ref, parts & HAS_MONTH ? parts & HAS_TIME ? @"a date and a time, such as 2026-12-27 12:00" : @"a date, such as 2026-12-27" : @"a time, such as 12:00");
    bc_set(element, AX(kAXValueAttribute), wanted);
    if (!comes_true(^BOOL { return [bc_value(element, AX(kAXValueAttribute)) isEqual:wanted]; })) bc_refuse(@"e%@ did not take that, and now has “%@”.", ref, date_in(element));
}

/// Writes into a field as an input method would. NO means that the field still has what it had, and is ready to be typed
/// in.
BOOL bc_write(NSNumber *ref, NSString *words, NSString *place) {
    BCKnown *one = found(ref);
    id element = one.element;
    NSDictionary *values = bc_read(element, @[AX(kAXRoleAttribute), AX(kAXSubroleAttribute), AX(kAXValueAttribute)]);
    id value = values[AX(kAXValueAttribute)];
    if ([value isKindOfClass:NSNumber.class] && ![writable containsObject:bc_text(values[AX(kAXRoleAttribute)]) ?: @""]) return write_number(element, ref, value, words);
    show_place(one, NO);
    if ([value isKindOfClass:NSDate.class]) {
        write_date(element, ref, value, words);
        return YES;
    }
    bc_focus(one.window, ref);
    if ([bc_text(values[AX(kAXSubroleAttribute)]) isEqual:SECRET]) {
        bc_select_text(element, 0, [bc_value(element, AX(kAXNumberOfCharactersAttribute)) unsignedIntegerValue]);
        return NO;
    }
    NSString *before = words_in(element), *wanted = words;
    NSRange part = NSMakeRange(0, before.length);
    if ([place isEqual:@"append"]) {
        part = NSMakeRange(before.length, 0);
        wanted = [before stringByAppendingString:words];
    } else if ([place isEqual:@"prepend"]) {
        part = NSMakeRange(0, 0);
        wanted = [words stringByAppendingString:before];
    }
    if (!words.length && !before.length) return YES;
    bc_select_text(element, part.location, part.length);
    BOOL (^is_there)(void) = ^BOOL { return comes_true(^BOOL { return [words_in(element) isEqual:wanted]; }); };
    // Put in this way, the app hears of it as it does of typing.
    if (bc_can_set(element, AX(kAXSelectedTextAttribute)) && bc_set(element, AX(kAXSelectedTextAttribute), words) && is_there()) return YES;
    if (bc_can_set(element, AX(kAXValueAttribute)) && [words_in(element) isEqual:before] && bc_set(element, AX(kAXValueAttribute), wanted) && is_there()) return YES;
    NSString *now = words_in(element);
    if (![now isEqual:before]) bc_refuse(@"The field took it and now has “%@”.", now.length > 200 ? [now substringToIndex:[now rangeOfComposedCharacterSequenceAtIndex:200].location] : now);
    bc_select_text(element, part.location, part.length);
    return NO;
}

/// What a person would scroll in a window without saying what.
static id largest_area(id window) {
    NSMutableArray *ahead = [NSMutableArray arrayWithObject:window];
    id largest = nil;
    CGFloat most = 0;
    for (int n = 0; n < 400 && ahead.count; n++) {
        id element = ahead.firstObject;
        [ahead removeObjectAtIndex:0];
        NSDictionary *values = bc_read(element, @[AX(kAXRoleAttribute), AX(kAXPositionAttribute), AX(kAXSizeAttribute), AX(kAXChildrenAttribute)]);
        if (![bc_text(values[AX(kAXRoleAttribute)]) isEqual:@"AXScrollArea"]) {
            [ahead addObjectsFromArray:values[AX(kAXChildrenAttribute)] ?: @[]];
            continue;
        }
        CGRect place;
        if (bc_rect(values, &place) && place.size.width * place.size.height > most) {
            largest = element;
            most = place.size.width * place.size.height;
        }
    }
    return largest;
}

/// Moves what scrolls, by screens or to one end, and says how many screens are above and below it now. Nil when it has no
/// bar to be moved by.
NSDictionary *bc_slide(uint32_t window, NSNumber *ref, double across, double down, NSString *end) {
    id area = ref ? found(ref).element : largest_area(bc_window(window));
    while (area && ![role_of(area) isEqual:@"AXScrollArea"]) area = bc_element(area, AX(kAXParentAttribute));
    BOOL is_down = across == 0;
    id bar = area ? bc_element(area, is_down ? AX(kAXVerticalScrollBarAttribute) : AX(kAXHorizontalScrollBarAttribute)) : nil;
    NSNumber *start = bar && bc_can_set(bar, AX(kAXValueAttribute)) ? bc_value(bar, AX(kAXValueAttribute)) : nil;
    if (![start isKindOfClass:NSNumber.class]) return nil;
    CGRect inside = CGRectNull, frame = bc_frame(area);
    for (id child in bc_elements(area, AX(kAXChildrenAttribute))) if (![role_of(child) isEqual:@"AXScrollBar"]) inside = CGRectUnion(inside, bc_frame(child));
    double length = is_down ? frame.size.height : frame.size.width, whole = is_down ? inside.size.height : inside.size.width;
    if (length <= 0 || CGRectIsNull(inside) || whole <= length) return nil;
    double hidden = whole / length - 1, was = start.doubleValue, wanted = MIN(1, MAX(0, was + (is_down ? down : across) / hidden));
    if (end) wanted = [end isEqual:@"bottom"] ? 1 : 0;
    double (^where)(void) = ^double {
        NSNumber *now = bc_value(bar, AX(kAXValueAttribute));
        return [now isKindOfClass:NSNumber.class] ? now.doubleValue : was;
    };
    if (fabs(wanted - was) > 0.0001) {
        if (!bc_set(bar, AX(kAXValueAttribute), @(wanted))) return nil;
        // Some apps take the place and stay where they are.
        if (!comes_true(^BOOL { return fabs(where() - was) > 0.0001; })) return nil;
    }
    double now = where();
    return @{@"moved": @((BOOL)(now != was)), @"above": @(hidden * now), @"below": @(hidden * (1 - now))};
}

/// The window a thing is in: the one it was found in, or what hangs on that, such as a popover.
uint32_t bc_window_of(uint32_t window, NSNumber *ref) {
    uint32_t part = bc_window_number(found(ref).element);
    return part && bc_base(part) == window ? part : window;
}

/// Has keys sent to an app go to this window of it, and to one thing in it, while the person's own keys stay where they
/// are.
void bc_focus(uint32_t number, NSNumber *ref) {
    id window = bc_window(number), app = bc_app(bc_served(number).owner);
    BOOL (^has_keys)(void) = ^BOOL { return [bc_element(app, AX(kAXFocusedWindowAttribute)) isEqual:window]; };
    if (!has_keys()) {
        if (!bc_set(window, AX(kAXMainAttribute), @YES)) bc_focus_quietly(number);
        comes_true(has_keys);
    }
    // To accessibility the window of an app behind others looks as if it had the keys. Only once the window server says
    // so do its shortcuts and menus work on what is in it.
    if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != bc_served(number).owner) {
        bc_focus_quietly(ref ? bc_window_of(number, ref) : number);
        usleep(15000);
    }
    if (!ref) return;
    id element = found(ref).element;
    BOOL (^is_focused)(void) = ^BOOL { return [bc_value(element, AX(kAXFocusedAttribute)) isEqual:@YES]; };
    if (is_focused()) return;
    bc_set(element, AX(kAXFocusedAttribute), @YES);
    comes_true(is_focused);
}
