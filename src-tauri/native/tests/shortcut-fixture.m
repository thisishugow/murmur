#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdint.h>

int murmur_shortcut_capture_start(void *window, void (*handler)(uint8_t,uint16_t,uint8_t,uint8_t));
void murmur_shortcut_capture_stop(void);

@interface FixtureApplication : NSApplication
@property(nonatomic, weak) NSWindow *fixture;
@property(nonatomic) NSUInteger menuActions;
@end

@implementation FixtureApplication
- (BOOL)isActive { return YES; }
- (NSWindow *)keyWindow { return self.fixture; }
- (void)fixtureSave:(id)sender { (void)sender; self.menuActions++; }
- (void)sendEvent:(NSEvent *)event {
    // 重現 Tao 0.38 的 Command keyUp 分流，事件僅在本程序內合成。
    if (event.type == NSEventTypeKeyUp && (event.modifierFlags & NSEventModifierFlagCommand)) {
        [self.keyWindow sendEvent:event];
    } else {
        [super sendEvent:event];
    }
}
@end

@interface FixtureWindow : NSWindow
@property(nonatomic) NSUInteger forwardedKeyUps;
@end

@implementation FixtureWindow
- (BOOL)isVisible { return YES; }
- (BOOL)isKeyWindow { return YES; }
- (void)sendEvent:(NSEvent *)event {
    if (event.type == NSEventTypeKeyUp) self.forwardedKeyUps++;
    [super sendEvent:event];
}
@end

typedef struct { uint8_t kind; uint16_t key; uint8_t mods; } Input;
static Input observed[8];
static size_t count;

static void require(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "%s\n", message);
        exit(1);
    }
}

static void receive(uint8_t kind, uint16_t key, uint8_t mods, uint8_t repeat) {
    require(count < 8 && !repeat, "Unexpected duplicated or repeated event.");
    observed[count++] = (Input){kind, key, mods};
}

static void send_key(FixtureApplication *app, NSEventType type, unsigned short key, NSString *text, NSEventModifierFlags mods) {
    NSEvent *event = [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:mods
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:0 context:nil
        characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:key];
    [app postEvent:event atStart:YES];
    NSEvent *queued = [app nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]
        inMode:NSDefaultRunLoopMode dequeue:YES];
    require(queued && queued.type == type && queued.keyCode == key && queued.modifierFlags == mods,
        "The fixture must process its own synthetic keyboard event.");
    [app sendEvent:queued];
}

int main(void) {
    @autoreleasepool {
        FixtureApplication *app = (FixtureApplication *)[FixtureApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyProhibited];
        FixtureWindow *window = [[FixtureWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 200)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        app.fixture = window;

        NSMenu *main = [[NSMenu alloc] initWithTitle:@"Synthetic Menu"];
        NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"Synthetic" action:NULL keyEquivalent:@""];
        [main addItem:top];
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Synthetic"];
        [main setSubmenu:menu forItem:top];
        NSMenuItem *save = [menu addItemWithTitle:@"Synthetic save" action:@selector(fixtureSave:) keyEquivalent:@"s"];
        save.target = app;
        app.mainMenu = main;

        for (int chord = 0; chord < 3; ++chord) {
            BOOL control = chord == 2;
            NSString *text = chord == 1 ? @"s" : @"j";
            unsigned short key = chord == 1 ? 0x01 : 0x26;
            unsigned short modifierKey = control ? 0x3b : 0x37;
            NSEventModifierFlags modifier = control ? NSEventModifierFlagControl : NSEventModifierFlagCommand;
            uint8_t modifierBit = control ? 1 : 8;
            for (int modifierFirst = 0; modifierFirst < 2; ++modifierFirst) {
                count = 0;
                require(murmur_shortcut_capture_start((__bridge void *)window, receive) == 0, "Could not start fixture capture.");
                send_key(app, NSEventTypeFlagsChanged, modifierKey, @"", modifier);
                send_key(app, NSEventTypeKeyDown, key, text, modifier);
                if (modifierFirst) send_key(app, NSEventTypeFlagsChanged, modifierKey, @"", 0);
                send_key(app, NSEventTypeKeyUp, key, text, modifierFirst ? 0 : modifier);
                if (!modifierFirst) send_key(app, NSEventTypeFlagsChanged, modifierKey, @"", 0);
                murmur_shortcut_capture_stop();

                require(count == 4, "The capture bridge lost a modifier, key-down or key-up event.");
                require(observed[0].kind == 3 && observed[0].mods == modifierBit, "Missing initial modifier.");
                require(observed[1].kind == 1 && observed[1].key == key && observed[1].mods == modifierBit, "Missing main key press.");
                Input releasedKey = observed[modifierFirst ? 3 : 2];
                Input releasedModifier = observed[modifierFirst ? 2 : 3];
                require(releasedKey.kind == 2 && releasedKey.key == key && releasedKey.mods == (modifierFirst ? 0 : modifierBit),
                    "Main key release was not captured.");
                require(releasedModifier.kind == 3 && releasedModifier.mods == 0, "Missing final modifier release.");
                require(window.forwardedKeyUps == 0 && app.menuActions == 0, "A captured chord reached the menu or WebView.");
                printf("%s+%s: %s release captured\n", control ? "Ctrl" : "Command", text.UTF8String,
                    modifierFirst ? "modifier-first" : "key-first");
            }
        }

        send_key(app, NSEventTypeKeyDown, 0x01, @"s", NSEventModifierFlagCommand);
        send_key(app, NSEventTypeKeyUp, 0x01, @"s", NSEventModifierFlagCommand);
        require(app.menuActions == 1 && window.forwardedKeyUps == 1, "Capture did not restore normal menu and window dispatch.");
        printf("normal menu and window dispatch restored; listen=%d post=%d\n",
            CGPreflightListenEventAccess(), CGPreflightPostEventAccess());
    }
}
