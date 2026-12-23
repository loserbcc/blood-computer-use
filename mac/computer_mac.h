// The macOS half of the computer package. Blood sends one JSON object and gets one back, so everything that decides
// what to do can be tested without a Mac.

#pragma once

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

/// Why something could not be done, as a sentence for whoever asked. What the functions it passes through hold is not
/// released (Blood builds without `-fobjc-arc-exceptions`), which is a few small objects for each refusal.
@interface BCRefusal : NSException
@end

_Noreturn void bc_refuse(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

// element.m

NSDictionary<NSString *, id> *bc_read(id element, NSArray<NSString *> *names);
id bc_value(id element, NSString *name);
/// An element that is a value of another, or nil when the value is something else.
id bc_element(id element, NSString *name);
NSArray *bc_elements(id element, NSString *name);
BOOL bc_can_set(id element, NSString *name);
BOOL bc_set(id element, NSString *name, id value);
void bc_set_point(id element, NSString *name, CGPoint point);
void bc_set_size(id element, NSString *name, CGSize size);
void bc_select_text(id element, NSUInteger start, NSUInteger length);
NSArray<NSString *> *bc_actions(id element);
AXError bc_act(id element, NSString *name);
id bc_answer(id element, NSString *name, id given);
pid_t bc_owner(id element);
/// The number the window server has for a window, or 0.
uint32_t bc_window_number(id element);
NSString *bc_text(id value);
BOOL bc_rect(NSDictionary *values, CGRect *rect);
CGRect bc_frame(id element);
NSArray<NSNumber *> *bc_whole(CGRect rect);
id bc_app(pid_t pid);

// windows.m

typedef struct {
    pid_t owner;
    CGRect bounds;
} BCServed;

/// What the window server knows of a window. Refuses one that is gone, or that is not to be used.
BCServed bc_served(uint32_t window);
NSArray *bc_windows(void);
uint32_t bc_base(uint32_t window);
BOOL bc_is_nameless(id window);
uint32_t bc_part(uint32_t window, const CGPoint *place);
NSArray *bc_apps(void);
NSDictionary *bc_open(NSString *path, NSArray<NSString *> *files);
void bc_raise(uint32_t window);
void bc_arrange(uint32_t window, NSString *how, NSArray<NSNumber *> *at, NSArray<NSNumber *> *size);
/// Whether an app has come to rest. Returns whether anything in it changed meanwhile.
BOOL bc_settle(pid_t app);
void bc_watch(pid_t app);
/// The app macOS holds answerable for this process, whose permissions it uses.
pid_t bc_host(void);

// controls.m

id bc_window(uint32_t window);
NSDictionary *bc_view(uint32_t window, NSNumber *within, BOOL is_whole);
NSArray *bc_menus(uint32_t window, NSString *named);
NSArray *bc_unfolded(NSNumber *ref);
NSString *bc_words(NSNumber *ref);
BOOL bc_perform(NSNumber *ref, NSString *deed);
BOOL bc_write(NSNumber *ref, NSString *words, NSString *place);
NSDictionary *bc_slide(uint32_t window, NSNumber *ref, double across, double down, NSString *end);
/// Keeps an app that is used from coming to the front by itself, and from getting what the person types. With 0 any app
/// may come.
void bc_keep_front(pid_t app);
/// The same for the app at `path`, which is about to be opened.
void bc_keep_front_from(NSString *path);
/// The person answered a question just now, so their last click was for that.
void bc_was_answered(void);
void bc_focus(uint32_t window, NSNumber *ref);
uint32_t bc_window_of(uint32_t window, NSNumber *ref);

// input.m

void bc_point(NSNumber *window, NSNumber *thing, NSArray<NSDictionary *> *moves, BOOL is_real);
void bc_scroll(NSNumber *window, CGPoint from, double across, double down, BOOL is_real);
void bc_strike(NSNumber *window, NSArray<NSDictionary *> *strokes, BOOL is_real);
void bc_enter(NSNumber *window, NSString *words, BOOL is_real);
/// Makes a window the one its app takes keys in, without bringing it up.
void bc_focus_quietly(uint32_t window);
/// Whether a window is on any desktop, and not only made.
BOOL bc_has_desktop(uint32_t window);
void *bc_symbol(const char *name);

// looking.m

NSDictionary *bc_look(NSNumber *window, NSArray<NSNumber *> *region, NSArray<NSDictionary *> *marks);
BOOL bc_is_locked(void);

// scripts.m

/// Starts a script, and returns the number it goes by.
NSNumber *bc_run(NSString *code, NSString *language);
NSDictionary *bc_ran(NSNumber *number);
void bc_halt(NSNumber *number);

// stage.m

/// Shows which app is being used, or that none is.
void bc_work(NSString *app, NSString *by);
/// Keeps showing it while the work takes long.
void bc_stay(void);
void bc_ghost(CGPoint point, uint32_t window);
void bc_ghost_drag(CGPoint point);
void bc_ghost_press(void);
BOOL bc_is_stopped(void);
void bc_stop(void);
void bc_resume(void);
/// Asks the person. Returns `yes`, `no` or, when nobody answered, `nothing`.
NSString *bc_confirm(NSString *title, NSString *words, NSString *yes);

// computer_mac.m

/// Lets the main thread go on with what it was waiting for in `pump`.
void bc_wake(void);
