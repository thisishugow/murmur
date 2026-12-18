#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static void require(BOOL condition, const char *reason) {
    if (!condition) {
        fprintf(stderr, "%s\n", reason);
        exit(1);
    }
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        NSRect bounds = NSMakeRect(0, 0, 560, 320);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:bounds styleMask:
            NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        window.title = @"Murmur Synthetic AX Fixture";
        [window center];

        NSTextView *editor = [[NSTextView alloc] initWithFrame:NSMakeRect(20, 112, 520, 185)];
        editor.string = @"SYNTHETIC_TEST_A";
        editor.accessibilityLabel = @"Synthetic editable text";
        [window.contentView addSubview:editor];

        NSSecureTextField *secure = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(20, 54, 520, 30)];
        secure.accessibilityLabel = @"Synthetic secure field";
        secure.stringValue = @"SYNTHETIC_PASSWORD";
        [window.contentView addSubview:secure];
        [window makeFirstResponder:editor];
        editor.selectedRange = NSMakeRange(editor.string.length, 0);

        if (argc > 1 && strcmp(argv[1], "--window") == 0) {
            [app setActivationPolicy:NSApplicationActivationPolicyRegular];
            [window makeKeyAndOrderFront:nil];
            [NSRunningApplication.currentApplication activateWithOptions:0];
            if (argc > 2 && strcmp(argv[2], "--auto-close") == 0) {
                [NSTimer scheduledTimerWithTimeInterval:4 repeats:NO block:^(NSTimer *timer) {
                    (void)timer;
                    [app terminate:nil];
                }];
            }
            [app run];
            return 0;
        }

        require([editor.accessibilityRole isEqualToString:NSAccessibilityTextAreaRole], "Incorrect NSTextView role");
        require(![editor.accessibilitySubrole isEqualToString:NSAccessibilitySecureTextFieldSubrole], "NSTextView must not be classified as secure");
        id secureObject = NSAccessibilityUnignoredDescendant(secure);
        NSString *secureRole = [secureObject accessibilityRole] ?: @"<nil>";
        NSString *secureSubrole = [secureObject accessibilitySubrole] ?: @"<nil>";

        [editor setAccessibilitySelectedText:@"測試🙂"];
        require([editor.string isEqualToString:@"SYNTHETIC_TEST_A測試🙂"], "Selected text setter did not insert exactly once");
        NSRange range = editor.selectedRange;
        require(NSEqualRanges(range, NSMakeRange(editor.string.length, 0))
            || NSEqualRanges(range, NSMakeRange(@"SYNTHETIC_TEST_A".length, @"測試🙂".length)), "Unexpected native selection after insertion");
        NSString *subrole = editor.accessibilitySubrole ?: @"<nil>";
        printf("NSTextView role=AXTextArea subrole=%s, native AX selector inserted once, no Return; NSSecureTextField role=%s subrole=%s; cross-process AX trust=%d\n",
            subrole.UTF8String, secureRole.UTF8String, secureSubrole.UTF8String, AXIsProcessTrusted());
    }
    return 0;
}
