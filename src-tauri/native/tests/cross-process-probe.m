// 僅供獨立 fixture 使用。正式 Murmur 不編譯這個執行入口。
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
static NSPasteboard *fixtureBoard;
static void post_unicode_comparison(pid_t pid, CGEventRef key);
#define MURMUR_PASTEBOARD fixtureBoard
#define MURMUR_POST_PASTE post_unicode_comparison
#include "../macos.m"

// 供早期 Unicode 對照重現。這個探針永遠不向 general pasteboard 送 Cmd+V。
static void post_unicode_comparison(pid_t pid, CGEventRef key) {
    if (CGEventGetType(key) != kCGEventKeyDown) return;
    NSString *sample = [fixtureBoard stringForType:NSPasteboardTypeString];
    UniChar text[KeyboardTextLimit];
    if (!sample.length || sample.length > KeyboardTextLimit) return;
    [sample getCharacters:text range:NSMakeRange(0, sample.length)];
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, 0xff, true);
    CGEventRef up = CGEventCreateKeyboardEvent(NULL, 0xff, false);
    if (down && up) {
        CGEventSetFlags(down, 0);
        CGEventSetFlags(up, 0);
        CGEventKeyboardSetUnicodeString(down, sample.length, text);
        CGEventSetIntegerValueField(down, kCGEventSourceUserData,
            CGEventGetIntegerValueField(key, kCGEventSourceUserData));
        CGEventPostToPid(pid, down);
        CGEventPostToPid(pid, up);
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
}

static void receive_fill(void *context, int result) {
    *(int *)context = result;
}

static BOOL position_unverified(FillResult result) {
    return result == FillAXRangeUnverified || result == FillAXValueUnavailable
        || result == FillWebPositionUnverified || result == FillWebMarkersUnavailable;
}

static BOOL is_chromium_fixture(NSRunningApplication *front, pid_t expectedPid) {
    if (front.processIdentifier != expectedPid || !([front.bundleIdentifier isEqualToString:@"com.google.Chrome"]
        || [front.bundleIdentifier isEqualToString:@"com.github.Electron"])) return NO;
    AXUIElementRef app = AXUIElementCreateApplication(expectedPid);
    AXUIElementRef window = (AXUIElementRef)attribute(app, kAXFocusedWindowAttribute, AXUIElementGetTypeID());
    NSString *title = window ? CFBridgingRelease(attribute(window, kAXTitleAttribute, CFStringGetTypeID())) : nil;
    if (window) CFRelease(window);
    CFRelease(app);
    return [title containsString:@"MURMUR_SYNTHETIC_AX_FIXTURE"];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (!AXIsProcessTrusted()) {
            fputs("Test process has no Accessibility grant (exit 77).\n", stderr);
            return 77;
        }
        [NSApplication sharedApplication];
        BOOL chromium = argc == 4 && strcmp(argv[1], "--chromium") == 0;
        pid_t expectedPid = chromium ? (pid_t)strtol(argv[2], NULL, 10) : 0;
        const char *scenario = chromium ? argv[3] : argc == 2 ? argv[1] : "short";
        BOOL expectChange = strcmp(scenario, "--expect-change") == 0 || strcmp(scenario, "focus") == 0
            || strcmp(scenario, "app-switch") == 0 || strcmp(scenario, "caret") == 0;
        BOOL axBaseline = strcmp(scenario, "ax-baseline") == 0;
        BOOL cancelled = strcmp(scenario, "cancelled") == 0 || strcmp(scenario, "placeholder-noop") == 0;
        BOOL multilineSelection = strcmp(scenario, "replace-multiline") == 0;
        BOOL selection = strcmp(scenario, "selection") == 0 || multilineSelection;
        BOOL priorNewline = strcmp(scenario, "existing-newline") == 0 || strcmp(scenario, "existing-unverified") == 0 || multilineSelection;
        BOOL placeholderLiteral = strcmp(scenario, "placeholder-literal") == 0;
        BOOL placeholderIdentical = strcmp(scenario, "placeholder-identical") == 0;
        BOOL placeholder = placeholderLiteral || placeholderIdentical || strcmp(scenario, "placeholder") == 0
            || strcmp(scenario, "placeholder-noop") == 0;
        BOOL unsupported = strcmp(scenario, "too-long") == 0 || strcmp(scenario, "tab") == 0
            || strcmp(scenario, "ax-byte-overflow") == 0;
        NSString *hintText = @"SYNTHETIC_PLACEHOLDER";
        NSString *originalText = placeholder ? (placeholderLiteral ? hintText : @"")
            : priorNewline ? @"SYNTHETIC_TEST_A\nSECOND" : @"SYNTHETIC_TEST_A";
        NSString *fixtureID = @"com.colosscious.murmur.synthetic-ax-fixture";
        if (!chromium) {
            puts("Bring only Murmur Synthetic AX Fixture to the foreground within three seconds.");
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 3.0, false);
        }
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (!(chromium ? is_chromium_fixture(front, expectedPid) : [front.bundleIdentifier isEqualToString:fixtureID])) {
            fputs("The standalone synthetic fixture is not in the foreground.\n", stderr);
            return 1;
        }

        char *selected = NULL;
        size_t length = 0;
        FillResult captured = capture_target(0, &selected, &length, UINT16_MAX, 0, front.processIdentifier);
        if (captured != FillOK) {
            fprintf(stderr, "Native fixture capture status: %d\n", captured);
            if (priorNewline && position_unverified(captured)) return 78;
            return 1;
        }
        CFRange expectedSelection = multilineSelection ? CFRangeMake(14, 6)
            : selection ? CFRangeMake(4, 5) : CFRangeMake(placeholder ? 0 : originalText.length, 0);
        BOOL rangeMatches = same_range(original.range, expectedSelection)
            || (priorNewline && same_range(original.range, CFRangeMake(originalText.length - 1, 0)));
        BOOL valueMatches = CFEqual(original.value, (__bridge CFStringRef)originalText)
            || (placeholder && CFEqual(original.value, (__bridge CFStringRef)hintText));
        if (!valueMatches || !rangeMatches) {
            fprintf(stderr, "Fixture target mismatch: value_matches=%d range={%ld,%ld}\n",
                CFEqual(original.value, (__bridge CFStringRef)originalText), original.range.location, original.range.length);
            murmur_release_target();
            fputs("The focused fixture field does not contain the expected synthetic value and selection.\n", stderr);
            return 1;
        }
        AXUIElementRef fixtureField = (AXUIElementRef)CFRetain(target);
        if (chromium && (!keyboardInsertion || !CGPreflightPostEventAccess())) {
            murmur_release_target();
            CFRelease(fixtureField);
            fputs("No detected Chromium keyboard route or posting permission.\n", stderr);
            return 1;
        }
        if (expectChange) {
            puts("Fixture captured");
            fflush(stdout);
        }
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, expectChange ? (chromium ? 2.0 : 4.0) : 0.1, false);
        NSString *sample = @"測試🙂";
        if (placeholderIdentical) sample = hintText;
        if (strcmp(scenario, "multiline") == 0) sample = @"前🙂\n後é";
        if (strcmp(scenario, "long") == 0 || strcmp(scenario, "too-long") == 0) {
            NSUInteger repeats = strcmp(scenario, "too-long") == 0 ? KeyboardTextLimit - 1 : KeyboardTextLimit - 2;
            sample = [[@"" stringByPaddingToLength:repeats withString:@"x" startingAtIndex:0] stringByAppendingString:@"🙂"];
        }
        if (strcmp(scenario, "ax-byte-limit") == 0 || strcmp(scenario, "ax-byte-overflow") == 0) {
            NSString *suffix = unsupported ? @"xx🙂" : @"x🙂";
            sample = [[@"" stringByPaddingToLength:3325 withString:@"測" startingAtIndex:0] stringByAppendingString:suffix];
        }
        if (strcmp(scenario, "tab") == 0) sample = @"前\t後";
        const char *text = sample.UTF8String;
        int first = -1;
        int second = -1;
        fixtureBoard = [NSPasteboard pasteboardWithUniqueName];
        if (axBaseline) {
            AXError status = verify_target() == FillOK ? AXUIElementSetAttributeValue(fixtureField, kAXSelectedTextAttribute,
                (__bridge CFStringRef)sample) : kAXErrorFailure;
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1.2, false);
            first = status == kAXErrorSuccess ? FillUnchanged : FillRejected;
        } else {
            if (!murmur_stage_result(text, strlen(text))) return 1;
            murmur_insert(text, strlen(text), receive_fill, &first);
            murmur_insert(text, strlen(text), receive_fill, &second);
            if (first < 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 3.2, false);
        }
        Field observed = {0};
        BOOL readable = read_content(fixtureField, &observed) == FillOK;
        BOOL unchanged = observed.value && (CFEqual(observed.value, (__bridge CFStringRef)originalText)
            || (placeholder && CFEqual(observed.value, (__bridge CFStringRef)hintText)));
        NSString *expected = [originalText stringByReplacingCharactersInRange:
            NSMakeRange(expectedSelection.location, expectedSelection.length) withString:sample];
        BOOL once = !unchanged && observed.value && CFEqual(observed.value, (__bridge CFStringRef)expected);
        printf("Native fixture first=%d repeat=%d unchanged=%d inserted_once=%d selection_read=%d range={%ld,%ld}\n",
            first, second, unchanged, once, readable, observed.range.location, observed.range.length);
        clear_field(&observed);
        CFRelease(fixtureField);
        [fixtureBoard releaseGlobally];
        if (axBaseline) return first == FillUnchanged && unchanged ? 0 : 1;
        if (cancelled) return (first == FillUnchanged || first == FillUnconfirmed) && second != FillOK && unchanged ? 0 : 1;
        if (placeholderIdentical) return first == FillPlaceholderConflict && second != FillOK && unchanged ? 0 : 1;
        if (unsupported) return first == FillKeyboardText && second != FillOK && unchanged ? 0 : 1;
        if (priorNewline && position_unverified((FillResult)first) && second != FillOK && unchanged) return 78;
        return expectChange ? (first != FillOK && second != FillOK && unchanged ? 0 : 1)
            : (first == FillOK && second != FillOK && once ? 0 : 1);
    }
}
