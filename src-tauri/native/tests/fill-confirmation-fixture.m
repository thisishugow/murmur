// 只替換跨程序 AX 與鍵盤傳輸，使用正式橋接及獨立剪貼簿。
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <stdatomic.h>

static BOOL workspaceAvailable = YES;
static pid_t fixturePid;
static pid_t fixtureFrontPid;

@interface FixtureApplication : NSObject
@property(nonatomic, readonly) pid_t processIdentifier;
@property(nonatomic, readonly) NSString *localizedName;
@end
@implementation FixtureApplication
- (pid_t)processIdentifier { return fixtureFrontPid; }
- (NSString *)localizedName { return @"Fixture"; }
@end

@interface FixtureWorkspace : NSObject
+ (instancetype)sharedWorkspace;
@property(nonatomic, readonly) FixtureApplication *frontmostApplication;
@property(nonatomic, readonly) NSNotificationCenter *notificationCenter;
- (BOOL)openURL:(NSURL *)url;
@end
@implementation FixtureWorkspace
+ (instancetype)sharedWorkspace { return [self new]; }
- (FixtureApplication *)frontmostApplication { return [FixtureApplication new]; }
- (NSNotificationCenter *)notificationCenter { return workspaceAvailable ? NSNotificationCenter.defaultCenter : nil; }
- (BOOL)openURL:(NSURL *)url { (void)url; return NO; }
@end

typedef enum { NoOp, Immediate, Delayed, Diverged, PermissionQueryFailed, ReadOnly, Unreadable } WriteMode;
typedef enum { NoFocus, OriginalEditor, OtherEditor } FixtureFocus;
static _Atomic(WriteMode) behavior;
static atomic_size_t writes;
static atomic_size_t otherReads;
static atomic_size_t backgroundFocusReads;
static NSTextView *editor;
static NSObject *snapshotLock;
static NSString *snapshotValue;
static CFRange snapshotRange;
static AXUIElementRef fixtureElement;
static AXUIElementRef otherElement;
static AXUIElementRef fixtureWindow;
static AXUIElementRef otherWindow;
static AXUIElementRef fixtureWebArea;
static _Atomic(FixtureFocus) windowFocus;
static CFStringRef fieldRole = kAXTextAreaRole;
static CFStringRef fieldSubrole;
static BOOL simulateMarkers;
static BOOL noNumericRange;
static BOOL noFieldValue;
static BOOL differentSelectedText;
static NSString *fixturePlaceholder;
static NSString *markerValue;
static CFRange markerSelection;
static BOOL webEditable;
static BOOL fieldProtected;
static CFRunLoopSourceRef fixtureSource;
static _Atomic(FixtureFocus) fixtureFocus;
static atomic_bool fixtureTrust;
static BOOL listenAllowed = YES;
static BOOL postAllowed = YES;
static BOOL inputTapAvailable = YES;
static BOOL inputTapHealthy = YES;
static BOOL sourceAvailable = YES;
static BOOL replayFocusBaseline;
static AXError observerResult;
static AXError focusRegistration;
static AXError selectionRegistration;
static AXError valueRegistration;
static AXError windowRegistration;
static NSUInteger listenQueries;
static NSPasteboard *fixtureBoard;

static Boolean fixture_trusted(void) { return atomic_load(&fixtureTrust); }
static Boolean fixture_secure_entry(void) { return false; }
static CFRunLoopSourceRef fixture_observer_source(AXObserverRef observer) {
    (void)observer;
    return fixtureSource;
}

static AXError fixture_observer_create(pid_t pid, AXObserverCallback callback, AXObserverRef *observer) {
    (void)pid;
    (void)callback;
    if (observerResult == kAXErrorSuccess) *observer = (AXObserverRef)CFRetain(CFSTR("Synthetic observer"));
    return observerResult;
}

static AXError fixture_add_notification(AXObserverRef observer, AXUIElementRef element, CFStringRef name, void *context) {
    (void)observer;
    (void)element;
    (void)context;
    if (CFEqual(name, kAXFocusedUIElementChangedNotification)) return focusRegistration;
    if (CFEqual(name, kAXFocusedWindowChangedNotification)) return windowRegistration;
    return CFEqual(name, kAXSelectedTextChangedNotification) ? selectionRegistration : valueRegistration;
}

static void discard_fixture_message(CFMachPortRef port, void *message, CFIndex size, void *context) {
    (void)port;
    (void)message;
    (void)size;
    (void)context;
}

static CFMachPortRef fixture_event_tap(CGEventTapLocation location, CGEventTapPlacement placement,
    CGEventTapOptions options, CGEventMask mask, CGEventTapCallBack callback, void *context) {
    (void)location;
    (void)placement;
    (void)options;
    (void)mask;
    (void)callback;
    (void)context;
    return inputTapAvailable ? CFMachPortCreate(NULL, discard_fixture_message, NULL, NULL) : NULL;
}

static void fixture_enable_tap(CFMachPortRef tap, bool enabled) { (void)tap; (void)enabled; }
static bool fixture_listen_allowed(void) { ++listenQueries; return listenAllowed; }
static CGEventFlags fixture_modifier_flags(CGEventSourceStateID state) { (void)state; return 0; }
static CFRunLoopSourceRef fixture_input_source(CFAllocatorRef allocator, CFMachPortRef port, CFIndex order) {
    return sourceAvailable ? CFMachPortCreateRunLoopSource(allocator, port, order) : NULL;
}

static AXError fixture_pid(AXUIElementRef element, pid_t *pid) {
    if (!CFEqual(element, fixtureElement) && !CFEqual(element, otherElement)
        && !CFEqual(element, fixtureWindow) && !CFEqual(element, otherWindow)
        && !CFEqual(element, fixtureWebArea)) return AXUIElementGetPid(element, pid);
    *pid = fixturePid;
    return kAXErrorSuccess;
}

static AXTextMarkerRangeRef fixture_markers(CFRange range) {
    CFIndex end = range.location + range.length;
    AXTextMarkerRef first = AXTextMarkerCreate(NULL, (const UInt8 *)&range.location, sizeof(range.location));
    AXTextMarkerRef last = AXTextMarkerCreate(NULL, (const UInt8 *)&end, sizeof(end));
    AXTextMarkerRangeRef markers = AXTextMarkerRangeCreate(NULL, first, last);
    CFRelease(first);
    CFRelease(last);
    return markers;
}

static AXError fixture_parameterized(AXUIElementRef element, CFStringRef name, CFTypeRef parameter, CFTypeRef *output) {
    (void)element;
    *output = NULL;
    if (simulateMarkers && CFEqual(name, CFSTR("AXTextMarkerRangeForUIElement"))) {
        *output = fixture_markers(CFRangeMake(0, (CFIndex)markerValue.length));
    } else if (simulateMarkers && CFEqual(name, CFSTR("AXStringForTextMarkerRange"))) {
        AXTextMarkerRangeRef range = (AXTextMarkerRangeRef)parameter;
        AXTextMarkerRef first = AXTextMarkerRangeCopyStartMarker(range);
        AXTextMarkerRef last = AXTextMarkerRangeCopyEndMarker(range);
        CFIndex start = 0, end = 0;
        memcpy(&start, AXTextMarkerGetBytePtr(first), sizeof(start));
        memcpy(&end, AXTextMarkerGetBytePtr(last), sizeof(end));
        CFRelease(first);
        CFRelease(last);
        if (start >= 0 && end >= start && end <= (CFIndex)markerValue.length) {
            *output = (__bridge_retained CFStringRef)[markerValue substringWithRange:NSMakeRange(start, end - start)];
        }
    }
    return *output ? kAXErrorSuccess : kAXErrorAttributeUnsupported;
}

static AXError fixture_copy(AXUIElementRef element, CFStringRef attribute, CFTypeRef *output) {
    *output = NULL;
    if (CFEqual(attribute, kAXFocusedUIElementAttribute)) {
        FixtureFocus focused = fixtureFocus;
        if (!NSThread.isMainThread) backgroundFocusReads++;
        if (focused == NoFocus) return kAXErrorNoValue;
        *output = CFRetain(focused == OriginalEditor ? fixtureElement : otherElement);
    } else if (CFEqual(attribute, kAXFocusedWindowAttribute)) {
        FixtureFocus focused = windowFocus;
        if (focused == NoFocus) return kAXErrorNoValue;
        *output = CFRetain(focused == OriginalEditor ? fixtureWindow : otherWindow);
    } else if (CFEqual(attribute, kAXWindowAttribute)) {
        *output = CFRetain(fixtureWindow);
    } else if (CFEqual(attribute, (__bridge CFStringRef)NSAccessibilityContainsProtectedContentAttribute) && fieldProtected) {
        *output = CFRetain(kCFBooleanTrue);
    } else if (CFEqual(attribute, kAXRoleAttribute)) {
        CFStringRef role = CFEqual(element, fixtureWebArea) ? CFSTR("AXWebArea") : fieldRole;
        if (!role) return kAXErrorCannotComplete;
        *output = CFRetain(role);
    } else if (CFEqual(attribute, kAXSubroleAttribute) && fieldSubrole) {
        *output = CFRetain(fieldSubrole);
    } else if (webEditable && CFEqual(attribute, CFSTR("AXEditableAncestor"))) {
        *output = CFRetain(element);
    } else if (webEditable && !CFEqual(element, fixtureWebArea) && CFEqual(attribute, kAXParentAttribute)) {
        *output = CFRetain(fixtureWebArea);
    } else if (simulateMarkers && CFEqual(attribute, CFSTR("AXSelectedTextMarkerRange"))) {
        *output = fixture_markers(markerSelection);
    } else if (fixturePlaceholder && CFEqual(attribute, CFSTR("AXPlaceholderValue"))) {
        *output = (__bridge_retained CFStringRef)fixturePlaceholder;
    } else if (differentSelectedText && CFEqual(attribute, kAXSelectedTextAttribute)) {
        *output = CFRetain(CFSTR("錯"));
    } else if (CFEqual(attribute, kAXSelectedTextRangeAttribute)) {
        if (noNumericRange) return kAXErrorNoValue;
        @synchronized(snapshotLock) {
            *output = AXValueCreate(kAXValueCFRangeType, &snapshotRange);
        }
    } else if (CFEqual(attribute, kAXValueAttribute)) {
        if (noFieldValue) return kAXErrorNoValue;
        // 另一欄位呈現相同文字，但驗證絕不能讀取它的值。
        if (CFEqual(element, otherElement)) otherReads++;
        if (behavior == Unreadable && writes > 0) return kAXErrorCannotComplete;
        @synchronized(snapshotLock) {
            *output = CFRetain((__bridge CFStringRef)snapshotValue);
        }
    } else {
        return kAXErrorAttributeUnsupported;
    }
    return kAXErrorSuccess;
}

static AXError fixture_writable(AXUIElementRef element, CFStringRef attribute, Boolean *output) {
    (void)element;
    if (behavior == PermissionQueryFailed) return kAXErrorAPIDisabled;
    *output = behavior != ReadOnly && CFEqual(attribute, kAXSelectedTextAttribute);
    return kAXErrorSuccess;
}

static void fixture_post(pid_t pid, CGEventRef event);
static Boolean fixture_post_allowed(void) { return postAllowed; }

#define AXIsProcessTrusted fixture_trusted
#define IsSecureEventInputEnabled fixture_secure_entry
#define AXObserverGetRunLoopSource fixture_observer_source
#define AXObserverCreate fixture_observer_create
#define AXObserverAddNotification fixture_add_notification
#define AXUIElementCopyAttributeValue fixture_copy
#define AXUIElementCopyParameterizedAttributeValue fixture_parameterized
#define AXUIElementGetPid fixture_pid
#define AXUIElementIsAttributeSettable fixture_writable
#define CGPreflightPostEventAccess fixture_post_allowed
#define CGPreflightListenEventAccess fixture_listen_allowed
#define CGEventTapCreate fixture_event_tap
#define CGEventTapEnable fixture_enable_tap
#define CFMachPortCreateRunLoopSource fixture_input_source
#define CGEventSourceFlagsState fixture_modifier_flags
#define MURMUR_PASTEBOARD fixtureBoard
#define MURMUR_INPUT_WATCH_HEALTHY inputTapHealthy
#define MURMUR_POST_PASTE fixture_post
#define NSWorkspace FixtureWorkspace
#ifndef MURMUR_NATIVE_FIXTURE_SOURCE
#define MURMUR_NATIVE_FIXTURE_SOURCE "../macos.m"
#endif
#include MURMUR_NATIVE_FIXTURE_SOURCE
#undef NSWorkspace

static void require(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "%s\n", message);
        exit(1);
    }
}

static void snapshot_editor(void) {
    @synchronized(snapshotLock) {
        snapshotValue = editor.string.copy;
        snapshotRange = CFRangeMake(editor.selectedRange.location, editor.selectedRange.length);
    }
}

static void fixture_post(pid_t pid, CGEventRef event) {
    require(pid == fixturePid && CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) == kVK_ANSI_V
        && CGEventGetFlags(event) == kCGEventFlagMaskCommand, "Unexpected paste event");
    if (CGEventGetType(event) != kCGEventKeyDown) return;
    writes++;
    if (behavior == Immediate || behavior == Diverged) {
        NSString *text = [fixtureBoard stringForType:NSPasteboardTypeString];
        [editor setAccessibilitySelectedText:behavior == Immediate ? text : @"UNRELATED"];
        snapshot_editor();
        focus_changed(axObserver, target, kAXValueChangedNotification, (void *)generation);
    } else if (behavior == Delayed) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 550 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            NSString *text = [fixtureBoard stringForType:NSPasteboardTypeString];
            require([text isEqualToString:@"編輯"], "Delayed recipient lost the result");
            [editor setAccessibilitySelectedText:text];
            snapshot_editor();
            focus_changed(axObserver, target, kAXSelectedTextChangedNotification, (void *)generation);
            if (replayFocusBaseline) {
                // 只重放修正前無條件拒絕焦點通知的守衛，後續仍由當前橋接收尾。
                invalidate(FillFocusChanged);
            } else {
                focus_changed(axObserver, target, kAXFocusedUIElementChangedNotification, (void *)generation);
            }
        });
    }
}

static void reset_fixture(WriteMode mode) {
    behavior = mode;
    const char *text = "編輯";
    require(murmur_stage_result(text, strlen(text)), "Could not stage synthetic result");
    writes = 0;
    otherReads = 0;
    backgroundFocusReads = 0;
    fixtureFrontPid = fixturePid;
    windowFocus = OriginalEditor;
    fixtureFocus = OriginalEditor;
    atomic_store(&fixtureTrust, true);
    editor.string = @"甲🙂乙";
    editor.selectedRange = NSMakeRange(1, 2);
    snapshot_editor();

    target = (AXUIElementRef)CFRetain(fixtureElement);
    targetPid = fixturePid;
#ifndef MURMUR_LISTEN_BASELINE
    // 舊有監看案例仍驗證指令模式的完整監聽路徑。
    commandMode = YES;
#endif
    original.role = (CFStringRef)CFRetain(kAXTextAreaRole);
    original.value = (__bridge_retained CFStringRef)editor.string.copy;
    original.range = snapshotRange;
    axObserver = (AXObserverRef)CFRetain(CFSTR("Synthetic observer"));
    workspaceObserver = [NSNotificationCenter.defaultCenter addObserverForName:@"SyntheticWorkspace"
        object:nil queue:nil usingBlock:^(NSNotification *note) { (void)note; }];
}

static void finished(void *context, int result) {
    *(int *)context = result;
}

static void run_until_result(int *result) {
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 3.3;
    while (*result < 0 && NSProcessInfo.processInfo.systemUptime < deadline) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.04, true);
    }
}

static void start_insert(int *result) {
    const char *text = "編輯";
    murmur_insert(text, strlen(text), finished, result);
}

static void verify_watch_registration(void) {
    const struct {
        AXError observer, focus, selection, value;
        FillResult expected;
    } cases[] = {
        {kAXErrorFailure, 0, 0, 0, FillAXObserver},
        {0, kAXErrorNotificationUnsupported, 0, 0, FillAXFocusUnsupported},
        {0, kAXErrorNotificationAlreadyRegistered, 0, 0, FillAXFocusWatch},
        {0, kAXErrorCannotComplete, 0, 0, FillAXFocusWatch},
        {0, 0, kAXErrorNotificationAlreadyRegistered, 0, FillAXSelectionWatch},
        {0, 0, 0, kAXErrorFailure, FillAXValueWatch},
        {0, 0, kAXErrorNotificationUnsupported, kAXErrorNotificationUnsupported, FillOK},
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i) {
        reset_fixture(Delayed);
        stop_observing();
        observerResult = cases[i].observer;
        focusRegistration = cases[i].focus;
        selectionRegistration = cases[i].selection;
        valueRegistration = cases[i].value;
        FillResult result = observe_target();
        require(result == cases[i].expected, "Wrong AX registration diagnosis.");
        if (result != FillOK) invalidate(result);
        int completed = -1;
        start_insert(&completed);
        run_until_result(&completed);
        require(completed == (int)result && writes == (result == FillOK ? 1 : 0),
            "Registration diagnostic changed whether paste can be sent.");
        printf("monitor-code %d\n", completed);
    }
    valueRegistration = selectionRegistration = kAXErrorSuccess;

    const struct { BOOL *available; FillResult expected; } monitors[] = {
        {&listenAllowed, FillListenPermission}, {&inputTapAvailable, FillTapCreate},
        {&sourceAvailable, FillTapSource}, {&inputTapHealthy, FillInputWatch}, {&workspaceAvailable, FillWatch},
    };
    for (size_t i = 0; i < sizeof(monitors) / sizeof(monitors[0]); ++i) {
        reset_fixture(NoOp);
        stop_observing();
        *monitors[i].available = NO;
        FillResult result = observe_target();
        require(result == monitors[i].expected, "Wrong input or workspace monitoring diagnosis.");
        invalidate(result);
        int completed = -1;
        start_insert(&completed);
        require(completed == (int)result && writes == 0, "Unavailable monitoring allowed a paste.");
        printf("monitor-code %d\n", completed);
        *monitors[i].available = YES;
    }

    reset_fixture(NoOp);
    inputTapHealthy = NO;
    int before = -1;
    start_insert(&before);
    require(before == FillInputWatch && writes == 0, "A disabled monitor allowed the write.");
    inputTapHealthy = YES;

    reset_fixture(NoOp);
    int after = -1;
    start_insert(&after);
    input_changed(NULL, kCGEventTapDisabledByTimeout, NULL, (void *)generation);
    require(after == FillWatchUnconfirmed && writes == 1, "Dispatched paste was misreported as refused or retried.");
    printf("monitor-code %d\n", after);
}

static void replay_focus_notification(void) {
    for (int baseline = 1; baseline >= 0; --baseline) {
        reset_fixture(Delayed);
        replayFocusBaseline = baseline != 0;
        int result = -1;
        start_insert(&result);
        run_until_result(&result);
        require(result == (baseline ? FillFocusUnconfirmed : FillOK) && writes == 1
            && [editor.string isEqualToString:@"甲編輯乙"], "Same-target replay did not produce the expected confirmation.");
        printf("focus-replay %s %d\n", baseline ? "old-guard" : "current", result);
        if (baseline) printf("monitor-code %d\n", result);
    }
}

static void verify_confirmation(void) {
    const WriteMode cases[] = {NoOp, Immediate, Delayed, Diverged, Unreadable};
    const int expected[] = {FillUnchanged, FillOK, FillOK, FillDifferent, FillUnreadable};
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i) {
        reset_fixture(cases[i]);
        int first = -1;
        int duplicate = -1;
        start_insert(&first);
        require(first < 0, "Dispatch must not complete verification.");
        require(cases[i] != Delayed || [editor.string isEqualToString:@"甲🙂乙"], "Delayed paste changed text too early.");
        start_insert(&duplicate);
        require(duplicate == FillUnconfirmed && writes == 1, "A pending write was sent again.");
        run_until_result(&first);
        require(first == expected[i] && writes == 1, "Unexpected confirmation outcome.");
        require(cases[i] == Diverged || [editor.string isEqualToString:first == FillOK ? @"甲編輯乙" : @"甲🙂乙"],
            "Verified text did not match the synthetic editor.");
    }

    const struct { WriteMode mode; FillResult result; NSUInteger attempts; } failures[] = {
        {PermissionQueryFailed, FillPermission, 0},
        {ReadOnly, FillReadOnly, 0},
    };
    for (size_t i = 0; i < sizeof(failures) / sizeof(failures[0]); ++i) {
        reset_fixture(failures[i].mode);
        int failed = -1;
        start_insert(&failed);
        require(failed == (int)failures[i].result, "AX query/write error mapped to the wrong result.");
        require(writes == failures[i].attempts && !target && [editor.string isEqualToString:@"甲🙂乙"],
            "A failed AX query/write changed the editor or kept the target.");
    }

    reset_fixture(NoOp);
    require(murmur_ax_permission(), "Permission snapshot did not report trusted.");
    atomic_store(&fixtureTrust, false);
    require(!murmur_ax_permission(), "Permission snapshot reused a previously trusted result.");
    int revoked = -1;
    start_insert(&revoked);
    require(revoked == FillPermission && writes == 0, "A revoked permission did not stop the write.");

    char *selected = NULL;
    size_t length = 0;
    require(murmur_capture_target(1, &selected, &length, 0, 0) == FillPermission && !selected && !length,
        "A revoked permission did not stop selection capture.");

    reset_fixture(NoOp);
    int revokedDuringReadback = -1;
    start_insert(&revokedDuringReadback);
    atomic_store(&fixtureTrust, false);
    run_until_result(&revokedDuringReadback);
    require(revokedDuringReadback == FillUnconfirmed && writes == 1 && !target,
        "A revoked permission did not stop confirmation, or the setter was retried.");

    reset_fixture(NoOp);
    int cancelled = -1;
    start_insert(&cancelled);
    murmur_release_target();
    require(cancelled == FillUnconfirmed && writes == 1 && !target, "Cancellation did not clear pending work.");
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.08, false);
    require(cancelled == FillUnconfirmed && writes == 1, "Late observation revived cancelled work.");

    reset_fixture(NoOp);
    int blurred = -1;
    start_insert(&blurred);
    fixtureFocus = NoFocus;
    focus_changed(axObserver, NULL, kAXFocusedUIElementChangedNotification, (void *)generation);
    require(blurred == FillFocusUnconfirmed && writes == 1 && !target, "Focus loss did not cancel confirmation.");

    reset_fixture(Immediate);
    int switched = -1;
    start_insert(&switched);
    // 等第一筆正確讀回捕捉原焦點，讓舊結果在主執行緒佇列中等待。
    for (int i = 0; i < 400 && backgroundFocusReads < 2; ++i) usleep(1000);
    require(backgroundFocusReads == 2, "Expected an in-flight readback with original focus.");
    fixtureFocus = OtherEditor;
    focus_changed(axObserver, target, kAXFocusedUIElementChangedNotification, (void *)generation);
    run_until_result(&switched);
    require(switched == FillFocusUnconfirmed && writes == 1 && !target && otherReads == 0,
        "A stale notification or read let an identical-looking editor confirm.");

    reset_fixture(NoOp);
    int noInput = -1;
    start_insert(&noInput);
    focus_changed(axObserver, target, kAXFocusedUIElementChangedNotification, (void *)generation);
    run_until_result(&noInput);
    require(noInput == FillUnchanged && writes == 1, "A same-editor notification confirmed a no-op.");

    reset_fixture(NoOp);
    fixtureFocus = NoFocus;
    int stale = -1;
    start_insert(&stale);
    require(stale == FillFocusChanged && writes == 0, "A stale target was written.");

    reset_fixture(NoOp);
    [fixtureBoard clearContents];
    [fixtureBoard setString:@"已重新複製" forType:NSPasteboardTypeString];
    int superseded = -1;
    start_insert(&superseded);
    require(superseded == FillClipboardChanged && writes == 0, "A newer copy did not prevent dispatch.");
    require([[fixtureBoard stringForType:NSPasteboardTypeString] isEqualToString:@"已重新複製"],
        "A newer copy was overwritten.");
}

static FillResult capture_empty_web_editor(void) {
    char *selected = NULL;
    size_t length = 0;
    FillResult result = murmur_capture_target(0, &selected, &length, 0, 0);
    require(!selected && length == 0, "Normal dictation must not return selection text.");
    return result;
}

static void prepare_empty_web_editor(void) {
    reset_fixture(Immediate);
    listenAllowed = NO;
    listenQueries = 0;
    fieldRole = kAXGroupRole;
    fieldSubrole = NULL;
    fieldProtected = NO;
    webEditable = YES;
    editor.string = @"";
    editor.selectedRange = NSMakeRange(0, 0);
    snapshot_editor();
}

#ifndef MURMUR_LISTEN_BASELINE
static void require_no_paste(FillResult expected, const char *message) {
    int result = -1;
    start_insert(&result);
    require(result == (int)expected && writes == 0 && listenQueries == 0, message);
    printf("refused-before-dispatch %d\n", result);
}
#endif

static void verify_listen_dependency(void) {
    prepare_empty_web_editor();
    FillResult captured = capture_empty_web_editor();
    int result = -1;
    start_insert(&result);
    run_until_result(&result);
#ifdef MURMUR_LISTEN_BASELINE
    require(captured == FillListenPermission && result == FillListenPermission && writes == 0 && listenQueries == 1,
        "Baseline should refuse before dispatch when ListenEvent is denied.");
    printf("baseline capture=%d result=%d dispatches=%zu listen-queries=%lu\n",
        captured, result, (size_t)writes, (unsigned long)listenQueries);
#else
    require(captured == FillOK && result == FillOK && writes == 1 && listenQueries == 0
        && [editor.string isEqualToString:@"編輯"], "AX-verified empty web editor did not confirm once without ListenEvent.");
    printf("current capture=%d result=%d dispatches=%zu listen-queries=%lu\n",
        captured, result, (size_t)writes, (unsigned long)listenQueries);

    prepare_empty_web_editor();
    require(capture_empty_web_editor() == FillOK, "Could not capture the original editor.");
    postAllowed = NO;
    require_no_paste(FillKeyboardPermission, "Denied Event Post allowed a paste.");
    postAllowed = YES;

    prepare_empty_web_editor();
    require(capture_empty_web_editor() == FillOK, "Could not capture the original editor.");
    fixtureFrontPid = fixturePid + 1;
    require_no_paste(FillFocusChanged, "Front app changed but a paste was sent.");

    prepare_empty_web_editor();
    require(capture_empty_web_editor() == FillOK, "Could not capture the original editor.");
    windowFocus = OtherEditor;
    require_no_paste(FillFocusChanged, "An identical editor in another window was accepted.");

    prepare_empty_web_editor();
    require(capture_empty_web_editor() == FillOK, "Could not capture the original editor.");
    focus_changed(axObserver, fixtureWindow, kAXFocusedWindowChangedNotification, (void *)generation);
    require_no_paste(FillFocusChanged, "A window focus notification did not invalidate the capture.");

    prepare_empty_web_editor();
    require(capture_empty_web_editor() == FillOK, "Could not capture the original editor.");
    fixtureFocus = OtherEditor;
    require_no_paste(FillFocusChanged, "An identical-looking field was accepted.");
    require(otherReads == 0, "Read the other editor's value.");

    prepare_empty_web_editor();
    fieldProtected = YES;
    require(capture_empty_web_editor() == FillSecure, "Protected field was accepted.");
    require_no_paste(FillSecure, "Protected field received a paste.");

    prepare_empty_web_editor();
    fixtureFocus = NoFocus;
    require(capture_empty_web_editor() == FillTarget, "An unfocused editable group was accepted.");
    require_no_paste(FillTarget, "An unfocused target received a paste.");

    prepare_empty_web_editor();
    webEditable = NO;
    require(capture_empty_web_editor() == FillEditableUnverified, "A group without editable identity was accepted.");
    require_no_paste(FillEditableUnverified, "A non-editable group received a paste.");

    prepare_empty_web_editor();
    fieldRole = kAXButtonRole;
    require(capture_empty_web_editor() == FillRole, "A button was accepted.");
    require_no_paste(FillRole, "A button received a paste.");

    prepare_empty_web_editor();
    fieldRole = NULL;
    require(capture_empty_web_editor() == FillRoleUnavailable, "Unverified role was accepted.");
    require_no_paste(FillRoleUnavailable, "An element with unreadable role received a paste.");

    prepare_empty_web_editor();
    fieldSubrole = CFSTR("");
    require(capture_empty_web_editor() == FillSubroleUnavailable, "Unverified subrole was accepted.");
    require_no_paste(FillSubroleUnavailable, "An element with an invalid subrole received a paste.");

    prepare_empty_web_editor();
    require(capture_empty_web_editor() == FillOK, "Could not capture the original editor.");
    fieldRole = kAXTextAreaRole;
    require_no_paste(FillRoleChanged, "An element whose role changed received a paste.");

    prepare_empty_web_editor();
    windowFocus = NoFocus;
    require(capture_empty_web_editor() == FillTargetWindow, "Missing AX window was accepted.");
    require_no_paste(FillTargetWindow, "An unverifiable window received a paste.");

    prepare_empty_web_editor();
    windowRegistration = kAXErrorNotificationUnsupported;
    require(capture_empty_web_editor() == FillAXWindowWatch, "Missing AX window notifications were accepted.");
    require_no_paste(FillAXWindowWatch, "Missing window notifications allowed a paste.");
    windowRegistration = kAXErrorSuccess;

    prepare_empty_web_editor();
    selectionRegistration = kAXErrorNotificationUnsupported;
    require(capture_empty_web_editor() == FillAXSelectionWatch, "Missing selection notifications were accepted.");
    require_no_paste(FillAXSelectionWatch, "Missing selection notifications allowed a paste.");
    selectionRegistration = kAXErrorSuccess;

    prepare_empty_web_editor();
    valueRegistration = kAXErrorNotificationUnsupported;
    require(capture_empty_web_editor() == FillAXValueWatch, "Missing value notifications were accepted.");
    require_no_paste(FillAXValueWatch, "Missing value notifications allowed a paste.");
    valueRegistration = kAXErrorSuccess;

    prepare_empty_web_editor();
    editor.string = @"甲🙂乙";
    editor.selectedRange = NSMakeRange(1, 0);
    snapshot_editor();
    require(capture_empty_web_editor() == FillOK, "Could not capture the original selection.");
    editor.selectedRange = NSMakeRange(3, 0);
    snapshot_editor();
    require_no_paste(FillRangeChanged, "A changed selection received a paste.");

    prepare_empty_web_editor();
    require(capture_empty_web_editor() == FillOK, "Could not capture the original editor.");
    editor.string = @"內容變更";
    editor.selectedRange = NSMakeRange(0, 0);
    snapshot_editor();
    require_no_paste(FillValueChanged, "A changed value received a paste.");

    prepare_empty_web_editor();
    require(capture_empty_web_editor() == FillOK, "Could not capture the original editor.");
    focus_changed(axObserver, fixtureElement, kAXSelectedTextChangedNotification, (void *)generation);
    require_no_paste(FillRangeChanged, "Restoring the selection must not revive an invalidated target.");

    prepare_empty_web_editor();
    require(capture_empty_web_editor() == FillOK, "Could not capture the original editor.");
    focus_changed(axObserver, fixtureElement, kAXValueChangedNotification, (void *)generation);
    require_no_paste(FillValueChanged, "Restoring the value must not revive an invalidated target.");
#endif
}

static void prepare_selection(NSString *value, NSRange selection) {
    prepare_empty_web_editor();
    editor.string = value;
    editor.selectedRange = selection;
    snapshot_editor();
    noNumericRange = NO;
    noFieldValue = NO;
    simulateMarkers = YES;
    differentSelectedText = NO;
    fixturePlaceholder = nil;
    markerValue = value;
    markerSelection = snapshotRange;
}

static void verify_selection_diagnostics(void) {
    const struct { const char *label; NSString *value; NSInteger stage; FillResult expected; } cases[] = {
        {"unreadable-range", @"甲", 0, 40},
        {"unreadable-value", @"甲", 1, 41},
        {"multiline-caret-disagrees", @"甲\n乙", 2, 42},
        {"attachment-coordinate-disagrees", @"甲\ufffc\n乙", 3, 42},
        {"selected-text-disagrees", @"甲乙", 4, 43},
        {"placeholder-equals-payload", @"編輯", 5, 44},
        {"multiline-markers-unavailable", @"甲\n乙", 6, 45},
        {"range-read-lost-before-dispatch", @"甲乙", 7, 40},
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i) {
        NSString *value = cases[i].value;
        NSInteger stage = cases[i].stage;
        NSRange range = stage == 4 ? NSMakeRange(0, 1) : NSMakeRange(stage == 5 ? 0 : value.length, 0);
        prepare_selection(value, range);
        if (stage == 0) noNumericRange = YES;
        if (stage == 1) noFieldValue = YES;
        if (stage == 2) snapshotRange.location--;
        if (stage == 3) {
            markerValue = @"甲\n乙";
            markerSelection.location--;
        }
        if (stage == 4) differentSelectedText = YES;
        if (stage == 5) fixturePlaceholder = @"編輯";
        if (stage == 6) simulateMarkers = NO;
        FillResult capture = capture_empty_web_editor();
        if (stage == 7) noNumericRange = YES;
        int result = -1;
        start_insert(&result);
#ifdef MURMUR_SELECTION_BASELINE
        FillResult expected = FillSelection;
#else
        FillResult expected = cases[i].expected;
#endif
        printf("%s capture=%d result=%d writes=%zu\n", cases[i].label, capture, result, (size_t)writes);
        require(result == (int)expected && writes == 0 && [editor.string isEqualToString:value], "Wrong refusal diagnosis or a paste was sent.");
    }

    for (int multiline = 0; multiline <= 1; ++multiline) {
        NSString *value = @"甲\ufffc\n乙";
        for (int round = 1; round <= 3; ++round) {
            if (!multiline) value = @"甲乙";
            prepare_selection(value, NSMakeRange(value.length, 0));
            require(capture_empty_web_editor() == FillOK, "Consistent selection was refused.");
            int result = -1;
            start_insert(&result);
            run_until_result(&result);
            value = [value stringByAppendingString:@"編輯"];
            require(result == FillOK && writes == 1 && [editor.string isEqualToString:value], "Continuation was not confirmed once.");
            printf("%s round=%d result=%d writes=%zu\n", multiline ? "matching-multiline" : "fixed-plain", round, result, (size_t)writes);
        }
    }

    prepare_selection(@"甲乙", NSMakeRange(2, 0));
    behavior = NoOp;
    require(capture_empty_web_editor() == FillOK, "Valid target failed its preflight.");
    int result = -1;
    start_insert(&result);
    run_until_result(&result);
    require(result == FillUnchanged && writes == 1, "An unconfirmed dispatch was reported as refused or repeated.");
    printf("no-ack-after-dispatch result=%d writes=%zu\n", result, (size_t)writes);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        BOOL monitorReplay = argc == 2 && strcmp(argv[1], "--monitor-replay") == 0;
        BOOL listenReplay = argc == 2 && strcmp(argv[1], "--listen-dependency") == 0;
        BOOL selectionReplay = argc == 2 && strcmp(argv[1], "--selection-replay") == 0;
        [NSApplication sharedApplication];
        if (monitorReplay || listenReplay || selectionReplay) {
            if (NSApp.activationPolicy != NSApplicationActivationPolicyProhibited) {
                [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
            }
            require(NSApp.activationPolicy == NSApplicationActivationPolicyProhibited, "Could not prohibit fixture activation.");
        }
        editor = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 100)];
        snapshotLock = [NSObject new];
        fixtureBoard = [NSPasteboard pasteboardWithUniqueName];
        fixturePid = getpid() + 1;
        fixtureElement = AXUIElementCreateApplication(getpid());
        otherElement = AXUIElementCreateApplication(fixturePid);
        fixtureWindow = AXUIElementCreateApplication(fixturePid + 1);
        otherWindow = AXUIElementCreateApplication(fixturePid + 2);
        fixtureWebArea = AXUIElementCreateApplication(fixturePid + 3);
        require(!CFEqual(fixtureElement, otherElement), "Focus fixtures need distinct AX references.");
        CFRunLoopSourceContext source = {0};
        fixtureSource = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &source);

        if (selectionReplay) {
            verify_selection_diagnostics();
        } else if (listenReplay) {
            verify_listen_dependency();
        } else if (monitorReplay) {
            verify_watch_registration();
            replay_focus_notification();
        } else {
            verify_confirmation();
            verify_watch_registration();
        }
        [fixtureBoard releaseGlobally];
        CFRelease(fixtureSource);
        CFRelease(fixtureElement);
        CFRelease(otherElement);
        CFRelease(fixtureWindow);
        CFRelease(otherWindow);
        CFRelease(fixtureWebArea);
        puts("Native paste: focus, no input, delayed read, AX registration and input monitoring diagnostics passed.");
    }
}
