// One thing in an app as Accessibility has it, and what can be asked of it. An `id` here is an `AXUIElementRef`, which
// compares equal to another for the same thing.

#import "computer_mac.h"

#define RAW(element) ((__bridge AXUIElementRef)(element))

static BOOL is_element(id value) { return value && CFGetTypeID((__bridge CFTypeRef)value) == AXUIElementGetTypeID(); }

id bc_app(pid_t pid) { return CFBridgingRelease(AXUIElementCreateApplication(pid)); }

/// Reads many at once, as each question goes to the app and back.
NSDictionary<NSString *, id> *bc_read(id element, NSArray<NSString *> *names) {
    CFArrayRef values = NULL;
    AXError error = AXUIElementCopyMultipleAttributeValues(RAW(element), (__bridge CFArrayRef)names, 0, &values);
    NSArray *list = CFBridgingRelease(values);
    if (error != kAXErrorSuccess || list.count != names.count) return @{};
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    [list enumerateObjectsUsingBlock:^(id value, NSUInteger n, BOOL *stop) {
        // What it does not have comes back as an error in its place.
        CFTypeRef raw = (__bridge CFTypeRef)value;
        BOOL is_error = value == NSNull.null || (CFGetTypeID(raw) == AXValueGetTypeID() && AXValueGetType(raw) == kAXValueTypeAXError);
        if (!is_error) found[names[n]] = value;
    }];
    return found;
}

id bc_value(id element, NSString *name) {
    CFTypeRef value = NULL;
    AXError error = AXUIElementCopyAttributeValue(RAW(element), (__bridge CFStringRef)name, &value);
    id found = CFBridgingRelease(value);
    return error == kAXErrorSuccess ? found : nil;
}

id bc_element(id element, NSString *name) {
    id value = bc_value(element, name);
    return is_element(value) ? value : nil;
}

NSArray *bc_elements(id element, NSString *name) {
    id value = bc_value(element, name);
    return [value isKindOfClass:NSArray.class] ? value : @[];
}

BOOL bc_can_set(id element, NSString *name) {
    Boolean answer = false;
    return AXUIElementIsAttributeSettable(RAW(element), (__bridge CFStringRef)name, &answer) == kAXErrorSuccess && answer;
}

BOOL bc_set(id element, NSString *name, id value) {
    return AXUIElementSetAttributeValue(RAW(element), (__bridge CFStringRef)name, (__bridge CFTypeRef)value) == kAXErrorSuccess;
}

void bc_set_point(id element, NSString *name, CGPoint point) {
    bc_set(element, name, CFBridgingRelease(AXValueCreate(kAXValueTypeCGPoint, &point)));
}

void bc_set_size(id element, NSString *name, CGSize size) {
    bc_set(element, name, CFBridgingRelease(AXValueCreate(kAXValueTypeCGSize, &size)));
}

void bc_select_text(id element, NSUInteger start, NSUInteger length) {
    CFRange range = CFRangeMake((CFIndex)start, (CFIndex)length);
    bc_set(element, (__bridge NSString *)kAXSelectedTextRangeAttribute, CFBridgingRelease(AXValueCreate(kAXValueTypeCFRange, &range)));
}

NSArray<NSString *> *bc_actions(id element) {
    CFArrayRef names = NULL;
    AXError error = AXUIElementCopyActionNames(RAW(element), &names);
    NSArray *found = CFBridgingRelease(names);
    return error == kAXErrorSuccess && found ? found : @[];
}

AXError bc_act(id element, NSString *name) { return AXUIElementPerformAction(RAW(element), (__bridge CFStringRef)name); }

id bc_answer(id element, NSString *name, id given) {
    CFTypeRef value = NULL;
    AXError error = AXUIElementCopyParameterizedAttributeValue(RAW(element), (__bridge CFStringRef)name, (__bridge CFTypeRef)given, &value);
    id found = CFBridgingRelease(value);
    return error == kAXErrorSuccess ? found : nil;
}

pid_t bc_owner(id element) {
    pid_t owner = 0;
    AXUIElementGetPid(RAW(element), &owner);
    return owner;
}

uint32_t bc_window_number(id element) {
    static AXError (*ask)(AXUIElementRef, CGWindowID *);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ ask = bc_symbol("_AXUIElementGetWindow"); });
    CGWindowID number = 0;
    return ask && ask(RAW(element), &number) == kAXErrorSuccess ? number : 0;
}

/// The words of a value, or nil when it has none.
NSString *bc_text(id value) {
    NSString *words = nil;
    if ([value isKindOfClass:NSString.class]) words = value;
    else if ([value isKindOfClass:NSAttributedString.class]) words = [value string];
    else if ([value isKindOfClass:NSURL.class]) words = [value absoluteString];
    else if ([value isKindOfClass:NSNumber.class]) words = [value stringValue];
    return words.length ? words : nil;
}

BOOL bc_rect(NSDictionary *values, CGRect *rect) {
    CFTypeRef position = (__bridge CFTypeRef)values[(__bridge NSString *)kAXPositionAttribute], size = (__bridge CFTypeRef)values[(__bridge NSString *)kAXSizeAttribute];
    if (!position || !size || CFGetTypeID(position) != AXValueGetTypeID() || CFGetTypeID(size) != AXValueGetTypeID()) return NO;
    return AXValueGetValue(position, kAXValueTypeCGPoint, &rect->origin) && AXValueGetValue(size, kAXValueTypeCGSize, &rect->size);
}

CGRect bc_frame(id element) {
    CGRect rect = CGRectZero;
    bc_rect(bc_read(element, @[(__bridge NSString *)kAXPositionAttribute, (__bridge NSString *)kAXSizeAttribute]), &rect);
    return rect;
}

NSArray<NSNumber *> *bc_whole(CGRect rect) {
    return @[@(lround(rect.origin.x)), @(lround(rect.origin.y)), @(lround(rect.size.width)), @(lround(rect.size.height))];
}
