// AppleScript, and JavaScript for Automation. A script runs in a process of its own, so that it can be ended.

#import "computer_mac.h"

@interface BCScript : NSObject
@end

@implementation BCScript {
    @public NSTask *task;
    @public NSMutableData *said, *wrong;
    /// Entered until the script has ended and all it said was read.
    @public dispatch_group_t work;
}
@end

static NSMutableDictionary<NSNumber *, BCScript *> *scripts;

static void drain(NSPipe *pipe, NSMutableData *into, dispatch_group_t work) {
    // A program that waits to be heard would never end, so it is read as it speaks.
    dispatch_group_async(work, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [into appendData:[pipe.fileHandleForReading readDataToEndOfFile]];
    });
}

NSNumber *bc_run(NSString *code, NSString *language) {
    static NSUInteger count;
    BCScript *script = [BCScript new];
    script->task = [NSTask new];
    script->said = [NSMutableData data];
    script->wrong = [NSMutableData data];
    script->work = dispatch_group_create();
    NSPipe *said = [NSPipe pipe], *wrong = [NSPipe pipe];
    script->task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    script->task.arguments = [language isEqual:@"javascript"] ? @[@"-l", @"JavaScript", @"-e", code] : @[@"-e", code];
    script->task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    script->task.standardOutput = said;
    script->task.standardError = wrong;
    dispatch_group_t work = script->work;
    dispatch_group_enter(work);
    script->task.terminationHandler = ^(NSTask *ended) { dispatch_group_leave(work); };
    NSError *problem = nil;
    if (![script->task launchAndReturnError:&problem]) bc_refuse(@"The script could not be started: %@", problem.localizedDescription);
    drain(said, script->said, work);
    drain(wrong, script->wrong, work);
    @synchronized(BCScript.class) {
        scripts = scripts ?: [NSMutableDictionary dictionary];
        NSNumber *number = @(++count);
        scripts[number] = script;
        return number;
    }
}

static NSString *words_of(NSData *data) {
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:data encoding:NSMacOSRomanStringEncoding];
}

static BCScript *script_of(NSNumber *number) {
    @synchronized(BCScript.class) {
        BCScript *script = scripts[number ?: @0];
        if (!script) bc_refuse(@"There is no script %@ any more.", number);
        return script;
    }
}

/// How a script is doing. Once it has ended and was told of, it is forgotten.
NSDictionary *bc_ran(NSNumber *number) {
    BCScript *script = script_of(number);
    if (dispatch_group_wait(script->work, DISPATCH_TIME_NOW) != 0) return @{@"said": @"", @"wrong": @""};
    @synchronized(BCScript.class) { [scripts removeObjectForKey:number]; }
    return @{@"status": @(script->task.terminationStatus), @"said": words_of(script->said), @"wrong": words_of(script->wrong)};
}

void bc_halt(NSNumber *number) {
    BCScript *script = script_of(number);
    [script->task terminate];
    @synchronized(BCScript.class) { [scripts removeObjectForKey:number]; }
}
