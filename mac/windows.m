// The windows and apps there are, and what is done to a whole one of them. Nothing here comes to the front unless it is
// asked to.

#import "computer_mac.h"
#import <libproc.h>

#define AX(name) ((__bridge NSString *)(name))

pid_t bc_host(void) {
    pid_t (*responsible)(pid_t) = bc_symbol("responsibility_get_pid_responsible_for_pid");
    pid_t host = responsible ? responsible(getpid()) : 0;
    return host > 0 ? host : getpid();
}

/// Whether a process is this program, also when it was started a second time, as what it asks the person must not be
/// answered by whoever is asked about.
static BOOL is_own(pid_t pid) {
    if (pid == getpid()) return YES;
    static char own[PROC_PIDPATHINFO_MAXSIZE];
    static dispatch_once_t once;
    dispatch_once(&once, ^{ proc_pidpath(getpid(), own, sizeof own); });
    char path[PROC_PIDPATHINFO_MAXSIZE] = "";
    return proc_pidpath(pid, path, sizeof path) > 0 && strcmp(path, own) == 0;
}

// MARK: Windows

BCServed bc_served(uint32_t window) {
    // Unlike a list with it, this also has a window that is minimized or hidden.
    const void *number = (const void *)(uintptr_t)window;
    CFArrayRef numbers = CFArrayCreate(NULL, &number, 1, NULL);
    NSArray<NSDictionary *> *list = CFBridgingRelease(CGWindowListCreateDescriptionFromArray(numbers));
    CFRelease(numbers);
    NSDictionary *info = list.firstObject;
    BCServed served = {.owner = [info[AX(kCGWindowOwnerPID)] intValue]};
    NSDictionary *box = info[AX(kCGWindowBounds)];
    if (!served.owner || !box || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)box, &served.bounds)) bc_refuse(@"There is no window w%u any more.", window);
    if (is_own(served.owner)) bc_refuse(@"That window belongs to the program that is asking.");
    return served;
}

// What an app hangs on a window, such as a popover or a sheet, is a window of its own, and a click on it that is sent to
// the window below counts as one outside it.

/// The window another hangs on, or 0.
static uint32_t parent_of(uint32_t window) {
    static uint32_t (*connection)(void);
    static CFTypeRef (*query)(uint32_t, CFArrayRef, int32_t), (*result)(CFTypeRef);
    static bool (*advance)(CFTypeRef);
    static uint32_t (*parent)(CFTypeRef);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        connection = bc_symbol("SLSMainConnectionID");
        query = bc_symbol("SLSWindowQueryWindows");
        result = bc_symbol("SLSWindowQueryResultCopyWindows");
        advance = bc_symbol("SLSWindowIteratorAdvance");
        parent = bc_symbol("SLSWindowIteratorGetParentID");
    });
    if (!connection || !query || !result || !advance || !parent) return 0;
    id found = CFBridgingRelease(query(connection(), (__bridge CFArrayRef)@[@(window)], 1));
    id each = found ? CFBridgingRelease(result((__bridge CFTypeRef)found)) : nil;
    return each && advance((__bridge CFTypeRef)each) ? parent((__bridge CFTypeRef)each) : 0;
}

/// The window all the ones a window hangs on lead to.
uint32_t bc_base(uint32_t window) {
    for (uint32_t above = parent_of(window); above; above = parent_of(window)) window = above;
    return window;
}

/// The foremost of what hangs on a window, at a place on the screen when one is given, or the window itself.
uint32_t bc_part(uint32_t window, const CGPoint *place) {
    NSArray<NSDictionary *> *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenAboveWindow | kCGWindowListExcludeDesktopElements, window));
    pid_t owner = bc_served(window).owner;
    for (NSDictionary *info in all) {
        CGRect frame;
        if ([info[AX(kCGWindowOwnerPID)] intValue] != owner || [info[AX(kCGWindowAlpha)] doubleValue] == 0) continue;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[AX(kCGWindowBounds)], &frame) || (place && !CGRectContainsPoint(frame, *place))) continue;
        uint32_t number = [info[AX(kCGWindowNumber)] unsignedIntValue];
        if (bc_base(number) == window) return number;
    }
    return window;
}

/// Whether a window is not one of its own to a person, as the list under a field is not.
BOOL bc_is_nameless(id window) { return [bc_text(bc_value(window, AX(kAXSubroleAttribute))) isEqual:AX(kAXUnknownSubrole)]; }

/// The windows of an app as it has them itself.
static NSArray<NSMutableDictionary *> *known_windows(NSRunningApplication *app) {
    NSMutableArray *known = [NSMutableArray array];
    for (id window in bc_elements(bc_app(app.processIdentifier), AX(kAXWindowsAttribute))) {
        uint32_t number = bc_window_number(window);
        NSDictionary *values = bc_read(window, @[AX(kAXTitleAttribute), AX(kAXPositionAttribute), AX(kAXSizeAttribute), AX(kAXMinimizedAttribute)]);
        CGRect place;
        if (!number || !bc_rect(values, &place) || (bc_is_nameless(window) && bc_base(number) != number)) continue;
        NSString *state = [values[AX(kAXMinimizedAttribute)] isEqual:@YES] ? @"minimized" : app.isHidden ? @"hidden" : @"shown";
        [known addObject:[@{@"id": @(number), @"app": app.localizedName ?: @"An app", @"title": bc_text(values[AX(kAXTitleAttribute)]) ?: @"", @"place": bc_whole(place), @"state": state} mutableCopy]];
    }
    return known;
}

NSArray *bc_windows(void) {
    NSArray<NSDictionary *> *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    NSMutableDictionary<NSNumber *, NSMutableArray<NSDictionary *> *> *served = [NSMutableDictionary dictionary];
    NSMutableArray<NSRunningApplication *> *apps = [NSMutableArray array];
    for (NSDictionary *info in all) {
        CGRect bounds;
        NSNumber *owner = info[AX(kCGWindowOwnerPID)];
        NSDictionary *box = info[AX(kCGWindowBounds)];
        if ([info[AX(kCGWindowLayer)] intValue] != 0 || [info[AX(kCGWindowAlpha)] doubleValue] == 0 || !box) continue;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)box, &bounds) || bounds.size.width < 60 || bounds.size.height < 40) continue;
        if (!served[owner]) {
            served[owner] = [NSMutableArray array];
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:owner.intValue];
            if (app && app.activationPolicy != NSApplicationActivationPolicyProhibited && !is_own(owner.intValue)) [apps addObject:app];
        }
        [served[owner] addObject:@{@"id": info[AX(kCGWindowNumber)], @"title": bc_text(info[AX(kCGWindowName)]) ?: @"", @"place": bc_whole(bounds)}];
    }
    NSMutableArray<NSArray *> *found = [NSMutableArray array];
    for (NSUInteger n = 0; n < apps.count; n++) [found addObject:@[]];
    NSLock *lock = [NSLock new];
    // An app that does not answer holds up only itself.
    dispatch_apply(apps.count, DISPATCH_APPLY_AUTO, ^(size_t n) {
        @autoreleasepool {
            NSRunningApplication *app = apps[n];
            NSArray *list = known_windows(app);
            if (!list.count) {
                // Those on other desktops are only known to the window server, which also knows many that were never shown.
                NSMutableArray *away = [NSMutableArray array];
                for (NSDictionary *one in served[@(app.processIdentifier)]) {
                    if (![one[@"title"] length] || !bc_has_desktop([one[@"id"] unsignedIntValue])) continue;
                    NSMutableDictionary *window = [one mutableCopy];
                    window[@"app"] = app.localizedName ?: @"An app";
                    window[@"state"] = @"away";
                    [away addObject:window];
                }
                list = away;
            }
            [lock lock];
            found[n] = list;
            [lock unlock];
        }
    });
    NSMutableArray<NSMutableDictionary *> *list = [NSMutableArray array];
    NSString *front = NSWorkspace.sharedWorkspace.frontmostApplication.localizedName;
    BOOL has_front = NO;
    for (NSArray<NSMutableDictionary *> *windows in found) for (NSMutableDictionary *window in windows) {
        if (!has_front && [window[@"app"] isEqual:front] && [window[@"state"] isEqual:@"shown"]) {
            window[@"state"] = @"front";
            has_front = YES;
        }
        [list addObject:window];
    }
    return list;
}

void bc_raise(uint32_t number) {
    id window = bc_window(number);
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:bc_served(number).owner];
    bc_keep_front(0);
    if (app.isHidden) [app unhide];
    bc_set(window, AX(kAXMinimizedAttribute), @NO);
    bc_set(window, AX(kAXMainAttribute), @YES);
    bc_act(window, AX(kAXRaiseAction));
    // Only an app in front may put another there, so the system is asked to.
    if (app.bundleURL) [NSWorkspace.sharedWorkspace openApplicationAtURL:app.bundleURL configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
    else [app activateWithOptions:0];
    for (int n = 0; n < 50 && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != app.processIdentifier; n++) usleep(20000);
}

void bc_arrange(uint32_t number, NSString *how, NSArray<NSNumber *> *at, NSArray<NSNumber *> *size) {
    id window = bc_window(number);
    if ([how isEqual:@"move"]) {
        if (!at) bc_refuse(@"Say where to with at: [x, y] on the screen.");
        bc_set_point(window, AX(kAXPositionAttribute), CGPointMake(at[0].doubleValue, at[1].doubleValue));
    } else if ([how isEqual:@"resize"]) {
        if (!size) bc_refuse(@"Say how large with size: [width, height].");
        bc_set_size(window, AX(kAXSizeAttribute), CGSizeMake(size[0].doubleValue, size[1].doubleValue));
    } else if ([how isEqual:@"minimize"]) {
        bc_set(window, AX(kAXMinimizedAttribute), @YES);
    } else if ([how isEqual:@"restore"]) {
        [[NSRunningApplication runningApplicationWithProcessIdentifier:bc_served(number).owner] unhide];
        bc_set(window, AX(kAXMinimizedAttribute), @NO);
    } else if ([how isEqual:@"full_screen"]) {
        bc_set(window, @"AXFullScreen", @(![bc_value(window, @"AXFullScreen") isEqual:@YES]));
    } else {
        id button = bc_element(window, [how isEqual:@"zoom"] ? AX(kAXZoomButtonAttribute) : AX(kAXCloseButtonAttribute));
        if (!button || bc_act(button, AX(kAXPressAction)) != kAXErrorSuccess) bc_refuse(@"That window does not do that.");
    }
}

// MARK: Apps

NSArray *bc_apps(void) {
    NSMutableSet<NSString *> *running = [NSMutableSet set];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.activationPolicy != NSApplicationActivationPolicyProhibited && !is_own(app.processIdentifier) && app.bundleURL.path) [running addObject:app.bundleURL.path];
    }
    NSFileManager *files = NSFileManager.defaultManager;
    NSMutableSet<NSString *> *paths = [running mutableCopy];
    for (NSString *folder in @[@"/Applications", @"/System/Applications", @"/System/Library/CoreServices", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"]]) {
        for (NSString *name in [files contentsOfDirectoryAtPath:folder error:nil]) {
            NSString *path = [folder stringByAppendingPathComponent:name];
            if ([name hasSuffix:@".app"]) {
                [paths addObject:path];
                continue;
            }
            if ([folder hasSuffix:@"CoreServices"]) continue;
            // Many keep their apps in a folder of their maker's.
            for (NSString *inside in [files contentsOfDirectoryAtPath:path error:nil]) if ([inside hasSuffix:@".app"]) [paths addObject:[path stringByAppendingPathComponent:inside]];
        }
    }
    NSMutableArray *apps = [NSMutableArray array];
    for (NSString *path in paths) {
        NSString *name = [files displayNameAtPath:path];
        if ([name hasSuffix:@".app"]) name = name.stringByDeletingPathExtension;
        [apps addObject:@{@"name": name, @"path": path, @"running": @([running containsObject:path])}];
    }
    return apps;
}

static NSURL *address_of(NSString *file) {
    NSURL *address = [file containsString:@"://"] ? [NSURL URLWithString:file] : nil;
    return address ?: [NSURL fileURLWithPath:file.stringByExpandingTildeInPath];
}

/// Opens an app behind the others, and returns once it runs.
NSDictionary *bc_open(NSString *path, NSArray<NSString *> *files) {
    NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
    configuration.activates = NO;
    configuration.addsToRecentItems = NO;
    NSURL *app = [NSURL fileURLWithPath:path];
    bc_keep_front_from(path);
    dispatch_semaphore_t gate = dispatch_semaphore_create(0);
    __block NSRunningApplication *opened = nil;
    __block NSError *problem = nil;
    void (^hear)(NSRunningApplication *, NSError *) = ^(NSRunningApplication *found, NSError *error) {
        opened = found;
        problem = error;
        dispatch_semaphore_signal(gate);
    };
    if (files.count) {
        NSMutableArray<NSURL *> *addresses = [NSMutableArray array];
        for (NSString *file in files) [addresses addObject:address_of(file)];
        [NSWorkspace.sharedWorkspace openURLs:addresses withApplicationAtURL:app configuration:configuration completionHandler:hear];
    } else {
        [NSWorkspace.sharedWorkspace openApplicationAtURL:app configuration:configuration completionHandler:hear];
    }
    if (dispatch_semaphore_wait(gate, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC))) bc_refuse(@"It did not open in 30 seconds.");
    if (problem) bc_refuse(@"It did not open: %@", problem.localizedDescription);
    return @{@"app": opened.localizedName ?: app.lastPathComponent.stringByDeletingPathExtension};
}

// MARK: Rest

static NSMutableDictionary<NSNumber *, id> *observers;
static NSMutableDictionary<NSNumber *, NSNumber *> *last_heard;
static NSLock *changes;

__attribute__((constructor)) static void make_changes(void) {
    observers = [NSMutableDictionary dictionary];
    last_heard = [NSMutableDictionary dictionary];
    changes = [NSLock new];
}

static void hear(AXObserverRef observer, AXUIElementRef element, CFStringRef kind, void *context) {
    (void)observer, (void)kind, (void)context;
    NSNumber *app = @(bc_owner((__bridge id)element));
    [changes lock];
    last_heard[app] = @(NSProcessInfo.processInfo.systemUptime);
    [changes unlock];
}

/// Hears from now on that something changed in an app, so that a look comes once it has come to rest.
void bc_watch(pid_t app) {
    [changes lock];
    BOOL is_watched = observers[@(app)] != nil;
    [changes unlock];
    if (is_watched) return;
    AXObserverRef made = NULL;
    if (AXObserverCreate(app, hear, &made) != kAXErrorSuccess) return;
    id observer = CFBridgingRelease(made);
    NSArray *kinds = @[
        AX(kAXFocusedUIElementChangedNotification), AX(kAXFocusedWindowChangedNotification), AX(kAXMainWindowChangedNotification), AX(kAXWindowCreatedNotification), AX(kAXSheetCreatedNotification),
        AX(kAXUIElementDestroyedNotification), AX(kAXCreatedNotification), AX(kAXValueChangedNotification), AX(kAXTitleChangedNotification), AX(kAXSelectedTextChangedNotification),
        AX(kAXSelectedRowsChangedNotification), AX(kAXSelectedChildrenChangedNotification), AX(kAXRowCountChangedNotification), AX(kAXRowExpandedNotification), AX(kAXRowCollapsedNotification),
        AX(kAXMenuOpenedNotification), AX(kAXMenuClosedNotification), AX(kAXLayoutChangedNotification), @"AXLoadComplete",
    ];
    id whole = bc_app(app);
    for (NSString *kind in kinds) AXObserverAddNotification(made, (__bridge AXUIElementRef)whole, (__bridge CFStringRef)kind, NULL);
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), kCFRunLoopCommonModes);
    [changes lock];
    // Those of apps that have quit hear nothing any more.
    for (NSNumber *old in observers.allKeys) if (![NSRunningApplication runningApplicationWithProcessIdentifier:old.intValue]) [observers removeObjectForKey:old];
    observers[@(app)] = observer;
    [changes unlock];
}

BOOL bc_settle(pid_t app) {
    const NSTimeInterval quiet = 0.04, least = 0.06, longest = 0.8, just_before = 0.3;
    NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
    while (true) {
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        [changes lock];
        NSTimeInterval heard = last_heard[@(app)].doubleValue;
        [changes unlock];
        if (now - start >= longest || (now - start >= least && now - heard >= quiet)) return heard > start - just_before;
        usleep(10000);
    }
}
