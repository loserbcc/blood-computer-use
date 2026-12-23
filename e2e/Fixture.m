// An app with one of each control. It writes down what it is told, so a test can tell what an app got from what its
// window says.

#import <AppKit/AppKit.h>

static void note(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void note(NSString *format, ...) {
    va_list values;
    va_start(values, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:values];
    va_end(values);
    FILE *log = fopen("/tmp/computer-use-fixture.log", "a");
    fprintf(log, "%s\n", line.UTF8String);
    fclose(log);
}

/// Draws itself and tells accessibility nothing, as games and drawing apps do.
@interface Canvas : NSView
@end

@implementation Canvas
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)drawRect:(NSRect)rect {
    [NSColor.systemTealColor setFill];
    NSRectFill(self.bounds);
}
- (void)note:(NSString *)what at:(NSEvent *)event {
    // From the corner of the window, as in a picture of it. Title bars are not as high on every macOS.
    NSPoint place = event.locationInWindow;
    note(@"canvas %@ %.0f,%.0f", what, place.x, self.window.frame.size.height - place.y);
}
- (void)mouseDown:(NSEvent *)event { [self note:[NSString stringWithFormat:@"down%ld", event.clickCount] at:event]; }
- (void)mouseUp:(NSEvent *)event { [self note:@"up" at:event]; }
- (void)mouseDragged:(NSEvent *)event { [self note:@"drag" at:event]; }
- (void)rightMouseDown:(NSEvent *)event { [self note:@"right" at:event]; }
- (void)scrollWheel:(NSEvent *)event { if (event.scrollingDeltaY) note(@"canvas wheel %@", event.scrollingDeltaY < 0 ? @"down" : @"up"); }
- (void)keyDown:(NSEvent *)event { note(@"canvas key %@", event.charactersIgnoringModifiers); }
@end

@interface Fixture : NSObject <NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate>
@end

@implementation Fixture {
    NSWindow *window;
    NSWindow *other;
    NSTextField *count;
    NSTextField *later;
    NSTextField *details;
    NSInteger counted;
}

- (id)add:(NSView *)view named:(NSString *)name at:(NSRect)place {
    view.frame = place;
    view.accessibilityLabel = name;
    [window.contentView addSubview:view];
    return view;
}

- (NSButton *)button:(NSString *)title does:(SEL)action at:(NSRect)place {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.frame = place;
    [window.contentView addSubview:button];
    return button;
}

- (NSTextField *)words:(NSString *)words at:(NSRect)place {
    NSTextField *label = [NSTextField labelWithString:words];
    label.frame = place;
    [window.contentView addSubview:label];
    return label;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self makeMenus];
    window = [[NSWindow alloc] initWithContentRect:NSMakeRect(120, 160, 720, 560) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    window.title = @"Fixture";
    window.releasedWhenClosed = NO;

    NSTextField *name = [self add:[NSTextField new] named:@"Name" at:NSMakeRect(20, 510, 200, 24)];
    name.delegate = self;
    name.target = self;
    name.action = @selector(enterName:);
    [self add:[NSSecureTextField new] named:@"Password" at:NSMakeRect(20, 476, 200, 24)];
    NSScrollView *scroll = [NSTextView scrollableTextView];
    [self add:scroll named:@"" at:NSMakeRect(20, 380, 200, 84)];
    ((NSTextView *)scroll.documentView).accessibilityLabel = @"Notes";

    [self button:@"Count" does:@selector(count:) at:NSMakeRect(240, 508, 100, 28)].menu = [self menuFor:@[@"Reset"]];
    count = [self words:@"Counted 0" at:NSMakeRect(350, 512, 120, 20)];
    [self button:@"Send" does:@selector(press:) at:NSMakeRect(240, 474, 100, 28)];
    [self button:@"Dimmed" does:@selector(press:) at:NSMakeRect(350, 474, 100, 28)].enabled = NO;
    NSButton *agree = [NSButton checkboxWithTitle:@"Agree" target:self action:@selector(toggle:)];
    agree.frame = NSMakeRect(240, 444, 100, 24);
    [window.contentView addSubview:agree];
    [self button:@"Later" does:@selector(later:) at:NSMakeRect(350, 440, 100, 28)];
    later = [self words:@"" at:NSMakeRect(460, 446, 120, 20)];
    [self button:@"New Window" does:@selector(open:) at:NSMakeRect(460, 508, 120, 28)];
    [self button:@"New Event" does:@selector(popOver:) at:NSMakeRect(460, 474, 120, 28)];

    NSPopUpButton *size = [self add:[NSPopUpButton new] named:@"Size" at:NSMakeRect(240, 408, 120, 28)];
    [size addItemsWithTitles:@[@"Small", @"Medium", @"Large"]];
    size.target = self;
    size.action = @selector(pick:);
    NSComboBox *city = [self add:[NSComboBox new] named:@"City" at:NSMakeRect(370, 408, 140, 26)];
    [city addItemsWithObjectValues:@[@"Oslo", @"Lima"]];
    NSSlider *volume = [self add:[NSSlider sliderWithValue:5 minValue:0 maxValue:10 target:self action:@selector(slide:)] named:@"Volume" at:NSMakeRect(240, 376, 120, 24)];
    volume.numberOfTickMarks = 11;
    volume.allowsTickMarkValuesOnly = YES;
    NSStepper *copies = [self add:[NSStepper new] named:@"Copies" at:NSMakeRect(370, 376, 24, 28)];
    copies.maxValue = 99;
    copies.target = self;
    copies.action = @selector(slide:);
    NSButton *more = [self button:@"" does:@selector(unfold:) at:NSMakeRect(410, 376, 24, 24)];
    more.bezelStyle = NSBezelStyleDisclosure;
    more.buttonType = NSButtonTypePushOnPushOff;
    more.accessibilityLabel = @"Details";
    details = [self words:@"All the details" at:NSMakeRect(440, 380, 140, 20)];
    details.hidden = YES;

    NSTableView *table = [NSTableView new];
    [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"row"]];
    table.headerView = nil;
    table.dataSource = self;
    table.delegate = self;
    table.target = self;
    table.doubleAction = @selector(openRow:);
    table.accessibilityLabel = @"Rows";
    NSScrollView *rows = [NSScrollView new];
    rows.documentView = table;
    rows.hasVerticalScroller = YES;
    [self add:rows named:@"" at:NSMakeRect(20, 20, 300, 330)];
    [self add:[Canvas new] named:@"" at:NSMakeRect(340, 20, 360, 330)];

    [window orderFrontRegardless];
    note(@"ready");
}

/// A popover that goes away with a click outside it, as that of an event in Calendar does.
- (void)popOver:(NSButton *)button {
    NSTextField *place = [NSTextField textFieldWithString:@""];
    place.frame = NSMakeRect(20, 20, 200, 24);
    place.accessibilityLabel = @"Location";
    NSViewController *inside = [NSViewController new];
    inside.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 128)];
    [inside.view addSubview:place];
    [inside.view addSubview:[self picker:@"Day" showing:NSDatePickerElementFlagYearMonthDay at:NSMakeRect(20, 56, 200, 24)]];
    [inside.view addSubview:[self picker:@"Time" showing:NSDatePickerElementFlagHourMinute at:NSMakeRect(20, 88, 200, 24)]];
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = inside;
    popover.behavior = NSPopoverBehaviorTransient;
    [popover showRelativeToRect:button.bounds ofView:button preferredEdge:NSRectEdgeMaxX];
}

- (NSDatePicker *)picker:(NSString *)name showing:(NSDatePickerElementFlags)parts at:(NSRect)frame {
    NSDatePicker *picker = [[NSDatePicker alloc] initWithFrame:frame];
    picker.datePickerElements = parts;
    picker.dateValue = [NSCalendar.currentCalendar dateWithEra:1 year:2026 month:3 day:14 hour:9 minute:0 second:0 nanosecond:0];
    picker.accessibilityLabel = name;
    return picker;
}

- (NSMenu *)menuFor:(NSArray<NSString *> *)titles {
    NSMenu *menu = [NSMenu new];
    for (NSString *title in titles) [menu addItemWithTitle:title action:@selector(take:) keyEquivalent:@""].target = self;
    return menu;
}

- (void)makeMenus {
    NSMenu *bar = [NSMenu new];
    NSMenu *app = [NSMenu new];
    [app addItemWithTitle:@"Quit Fixture" action:@selector(terminate:) keyEquivalent:@"q"];
    [bar addItemWithTitle:@"Fixture" action:nil keyEquivalent:@""].submenu = app;
    NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
    [file addItemWithTitle:@"Save" action:@selector(take:) keyEquivalent:@"s"].target = self;
    [file addItemWithTitle:@"Export" action:nil keyEquivalent:@""].submenu = [self menuFor:@[@"PNG", @"PDF"]];
    [bar addItemWithTitle:@"File" action:nil keyEquivalent:@""].submenu = file;
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [bar addItemWithTitle:@"Edit" action:nil keyEquivalent:@""].submenu = edit;
    NSApp.mainMenu = bar;
}

- (void)take:(NSMenuItem *)item { note(@"menu %@", item.title); }
- (void)press:(NSButton *)button { note(@"pressed %@", button.title); }
- (void)count:(id)sender {
    count.stringValue = [NSString stringWithFormat:@"Counted %ld", ++counted];
    note(@"counted %ld", counted);
}
- (void)toggle:(NSButton *)box { note(@"%@ %@", box.title, box.state ? @"on" : @"off"); }
- (void)pick:(NSPopUpButton *)menu { note(@"size %@", menu.titleOfSelectedItem); }
- (void)slide:(NSControl *)control { note(@"%@ %ld", control.accessibilityLabel, control.integerValue); }
- (void)enterName:(NSTextField *)field { note(@"entered %@", field.stringValue); }
- (void)controlTextDidChange:(NSNotification *)change { note(@"name %@", [change.object stringValue]); }
- (void)unfold:(NSButton *)more { details.hidden = !more.state; }
- (void)later:(id)sender { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ self->later.stringValue = @"Ready now"; }); }
- (void)open:(id)sender {
    other = [[NSWindow alloc] initWithContentRect:NSMakeRect(860, 400, 260, 120) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    other.title = @"Second";
    other.releasedWhenClosed = NO;
    NSButton *close = [NSButton buttonWithTitle:@"Done" target:other action:@selector(performClose:)];
    close.frame = NSMakeRect(80, 40, 100, 28);
    [other.contentView addSubview:close];
    [other orderFrontRegardless];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return 200; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row { return [NSTextField labelWithString:[NSString stringWithFormat:@"Row %ld", row + 1]]; }
- (void)tableViewSelectionDidChange:(NSNotification *)change { note(@"selected %ld", [change.object selectedRow] + 1); }
- (void)openRow:(NSTableView *)table { note(@"opened %ld", table.clickedRow + 1); }

@end

int main(void) {
    @autoreleasepool {
        Fixture *fixture = [Fixture new];
        NSApplication.sharedApplication.delegate = fixture;
        [NSApp run];
    }
}
