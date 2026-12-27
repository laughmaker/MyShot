#import <AppKit/AppKit.h>

// Linked into the NSH host. The capture helper is a separate accessory process,
// so setting its policy would change the wrong app's Dock tile.
@interface ShotWindowPolicy : NSObject
@end
@implementation ShotWindowPolicy
+ (void)load {
    @autoreleasepool {
        NSString *name = [NSString stringWithFormat:@"io.github.laughmaker.myshot.dock.%d", NSProcessInfo.processInfo.processIdentifier];
        [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(dockChanged:)
            name:name object:nil suspensionBehavior:NSNotificationSuspensionBehaviorCoalesce];
    }
}
+ (void)dockChanged:(NSNotification *)note {
    NSString *state = note.object;
    if (![state isKindOfClass:NSString.class] || !([state isEqual:@"show"] || [state isEqual:@"hide"])) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSApplicationActivationPolicy policy = [state isEqual:@"show"] ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyAccessory;
        if (NSApp.activationPolicy == policy) return;
        NSWindow *window = NSApp.keyWindow;
        BOOL wasKey = NSApp.isActive && window.isVisible && !window.isMiniaturized;
        if (![NSApp setActivationPolicy:policy]) return;
        if (wasKey) {
            [NSApp activate];
            [window makeKeyAndOrderFront:nil];
        }
    });
}
@end
