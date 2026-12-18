// 僅由準備腳本串接至臨時原生副本，不參與正式編譯。
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
#include <fcntl.h>
#include <unistd.h>

static BOOL murmur_fixture_is_native_paste(void) {
    const char *scenario = getenv("MURMUR_FIXTURE_CASE");
    return scenario && strcmp(scenario, "native-paste") == 0;
}

static pid_t murmur_fixture_pid(void) {
    const char *value = getenv("MURMUR_FIXTURE_PID");
    return value ? (pid_t)strtol(value, NULL, 10) : 0;
}

int murmur_fixture_active(pid_t expected) {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (expected <= 0 || front.processIdentifier != expected || ![front.bundleIdentifier isEqualToString:@"com.github.Electron"]) return 0;
    AXUIElementRef app = AXUIElementCreateApplication(expected);
    CFTypeRef window = NULL, title = NULL;
    if (AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &window) == kAXErrorSuccess && window
        && CFGetTypeID(window) == AXUIElementGetTypeID()) AXUIElementCopyAttributeValue(window, kAXTitleAttribute, &title);
    NSString *windowTitle = title && CFGetTypeID(title) == CFStringGetTypeID() ? (__bridge NSString *)title : nil;
    int matched = murmur_fixture_is_native_paste()
        ? [windowTitle isEqualToString:[NSString stringWithFormat:@"MURMUR_SYNTHETIC_AX_FIXTURE_NATIVE_%d", expected]]
        : [windowTitle containsString:@"MURMUR_SYNTHETIC_AX_FIXTURE"];
    if (title) CFRelease(title);
    if (window) CFRelease(window);
    CFRelease(app);
    return matched;
}

#if defined(MURMUR_FIXTURE_REAL_PASTE)
static NSInteger murmur_fixture_initial_clipboard_count;
static BOOL murmur_fixture_prepared;
static BOOL murmur_fixture_claimed;
static BOOL murmur_fixture_sent_down;

static BOOL murmur_fixture_general_allowed(pid_t expected, BOOL requireEmpty) {
    const char *consent = getenv("MURMUR_FIXTURE_ALLOW_GENERAL_PASTEBOARD");
    if (!consent || strcmp(consent, "isolated-native-paste") != 0 || !murmur_fixture_active(expected)) return NO;

    AXUIElementRef app = AXUIElementCreateApplication(expected);
    CFTypeRef editor = NULL, identifier = NULL, value = NULL;
    BOOL matched = NO;
    if (AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute, &editor) == kAXErrorSuccess && editor
        && CFGetTypeID(editor) == AXUIElementGetTypeID()) {
        pid_t owner = 0;
        if (AXUIElementGetPid(editor, &owner) == kAXErrorSuccess && owner == expected
            && AXUIElementCopyAttributeValue(editor, CFSTR("AXDOMIdentifier"), &identifier) == kAXErrorSuccess
            && identifier && CFGetTypeID(identifier) == CFStringGetTypeID()
            && CFEqual(identifier, CFSTR("murmur-synthetic-native-paste-editor"))) {
            matched = !requireEmpty || (AXUIElementCopyAttributeValue(editor, kAXValueAttribute, &value) == kAXErrorSuccess
                && value && CFGetTypeID(value) == CFStringGetTypeID()
                && (CFStringGetLength(value) == 0 || CFEqual(value, CFSTR("SYNTHETIC_PLACEHOLDER"))));
        }
    }
    if (value) CFRelease(value);
    if (identifier) CFRelease(identifier);
    if (editor) CFRelease(editor);
    CFRelease(app);
    return matched;
}
#endif

int murmur_fixture_prepare(pid_t expected) {
    if (!murmur_fixture_is_native_paste()) return murmur_fixture_active(expected);
#if defined(MURMUR_FIXTURE_REAL_PASTE)
    const BOOL ax = AXIsProcessTrusted();
    const BOOL listen = CGPreflightListenEventAccess();
    const BOOL post = CGPreflightPostEventAccess();
    printf("fixture-permissions ax=%d listen=%d post=%d\n", ax, listen, post);
    fflush(stdout);
    if (access(MURMUR_FIXTURE_ONCE_PATH, F_OK) == 0 || !ax || !listen || !post
        || !murmur_fixture_general_allowed(expected, YES)) return 0;
    // 只取得版本中繼資料，不讀舊的項目或其中任何表示內容。
    murmur_fixture_initial_clipboard_count = NSPasteboard.generalPasteboard.changeCount;
    murmur_fixture_prepared = YES;
    puts("fixture-native-preflight-ready");
    fflush(stdout);
    return 1;
#else
    return 0;
#endif
}

int murmur_result_on_clipboard(void);

void murmur_fixture_check_clipboard(void) {
#if defined(MURMUR_FIXTURE_REAL_PASTE)
    if (!murmur_fixture_is_native_paste() || !murmur_fixture_claimed) return;
    if (!murmur_result_on_clipboard()) {
        puts("fixture-clipboard-owner-lost");
    } else {
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        NSInteger count = board.changeCount;
        NSArray<NSPasteboardItem *> *items = board.pasteboardItems;
        // 讀取已鎖定該版本的項目。失去擁有權時不向剪貼簿要求新項目的文字。
        if (items.count != 1 || board.changeCount != count || !murmur_result_on_clipboard()) {
            puts("fixture-clipboard-owner-lost");
        } else {
            NSString *value = [items.firstObject stringForType:NSPasteboardTypeString];
            BOOL matches = [value isEqualToString:@"Murmur 貼上測試"] && board.changeCount == count
                && murmur_result_on_clipboard();
            puts(matches ? "fixture-clipboard-sample-verified" : "fixture-clipboard-sample-unverified");
        }
    }
    fflush(stdout);
#endif
}

static NSPasteboard *murmur_fixture_board(NSString *text) {
    (void)text;
    if (murmur_fixture_is_native_paste()) {
#if defined(MURMUR_FIXTURE_REAL_PASTE)
        const char *preflight = getenv("MURMUR_FIXTURE_PREFLIGHT_ONLY");
        if ((preflight && strcmp(preflight, "1") == 0) || !murmur_fixture_prepared || murmur_fixture_claimed
            || ![text isEqualToString:@"Murmur 貼上測試"]
            || !murmur_fixture_general_allowed(murmur_fixture_pid(), YES)) return nil;
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        if (board.changeCount != murmur_fixture_initial_clipboard_count) return nil;
        int claim = open(MURMUR_FIXTURE_ONCE_PATH, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
        if (claim < 0) return nil;
        static const char record[] = "single general clipboard overwrite attempt claimed\n";
        ssize_t bytes = write(claim, record, sizeof(record) - 1);
        int persisted = fsync(claim);
        close(claim);
        murmur_fixture_claimed = YES;
        puts("fixture-general-write-claimed");
        fflush(stdout);
        if (bytes == (ssize_t)(sizeof(record) - 1) && persisted == 0
            && board.changeCount == murmur_fixture_initial_clipboard_count) return board;
#endif
        return nil;
    }
    static NSPasteboard *board;
    if (!board) board = [NSPasteboard pasteboardWithUniqueName];
    return board;
}

static void murmur_fixture_report_input_source(void) {
    TISInputSourceRef source = TISCopyCurrentKeyboardInputSource();
    CFStringRef identifier = source ? TISGetInputSourceProperty(source, kTISPropertyInputSourceID) : NULL;
    printf("fixture-source %s\n", identifier ? [(__bridge NSString *)identifier UTF8String] : "unknown");
    if (source) CFRelease(source);
}

static void murmur_fixture_post(pid_t pid, CGEventRef event) {
    pid_t expected = murmur_fixture_pid();
    if (pid != expected || !murmur_fixture_active(expected)
        || CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) != kVK_ANSI_V
        || CGEventGetFlags(event) != kCGEventFlagMaskCommand) return;
    const CGEventType type = CGEventGetType(event);
    if (type != kCGEventKeyDown && type != kCGEventKeyUp) return;
    if (murmur_fixture_is_native_paste()) {
#if defined(MURMUR_FIXTURE_REAL_PASTE)
        if (type == kCGEventKeyDown && !murmur_fixture_sent_down && murmur_fixture_claimed
            && murmur_fixture_general_allowed(expected, YES) && murmur_result_on_clipboard()) {
            murmur_fixture_sent_down = YES;
            CGEventPostToPid(pid, event);
            murmur_fixture_report_input_source();
            puts("fixture-native-paste-down");
            fflush(stdout);
        } else if (type == kCGEventKeyUp && murmur_fixture_sent_down && murmur_fixture_general_allowed(expected, NO)) {
            CGEventPostToPid(pid, event);
            puts("fixture-native-paste-up");
            fflush(stdout);
        }
#endif
        return;
    }
    if (type != kCGEventKeyDown) return;

    murmur_fixture_report_input_source();
    puts("fixture-cmd-v-shaped");
    fflush(stdout);
    if (strcmp(getenv("MURMUR_FIXTURE_CASE"), "unicode") == 0) {
        // 歷史 Unicode 路徑獨立比較。永遠不把 Cmd+V 發到使用者的 general pasteboard。
        UniChar text[] = {0x5408, 0x6210, 0x56de, 0x586b, 0xd83d, 0xde42};
        CGEventRef down = CGEventCreateKeyboardEvent(NULL, 0xff, true);
        CGEventRef up = CGEventCreateKeyboardEvent(NULL, 0xff, false);
        if (down && up) {
            CGEventSetFlags(down, 0);
            CGEventSetFlags(up, 0);
            CGEventKeyboardSetUnicodeString(down, sizeof(text) / sizeof(text[0]), text);
            CGEventSetIntegerValueField(down, kCGEventSourceUserData,
                CGEventGetIntegerValueField(event, kCGEventSourceUserData));
            CGEventPostToPid(pid, down);
            CGEventPostToPid(pid, up);
        }
        if (down) CFRelease(down);
        if (up) CFRelease(up);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 680 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        BOOL equal = [[murmur_fixture_board(nil) stringForType:NSPasteboardTypeString] isEqualToString:@"合成回填🙂"];
        if (equal && murmur_fixture_active(expected)) puts("fixture-consumed-named-result");
        fflush(stdout);
    });
}

#define MURMUR_PASTEBOARD murmur_fixture_board(value)
#define MURMUR_POST_PASTE murmur_fixture_post
#define MURMUR_TRACE_FILL(phase, reason) do { printf("fixture-phase %s %d\n", phase, reason); fflush(stdout); } while (0)
