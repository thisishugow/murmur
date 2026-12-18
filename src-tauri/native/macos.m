#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Security/Security.h>
#import "pasteboard.h"
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// AX 工作階段由主執行緒管理。回填後只在背景讀回同一欄位。
typedef struct {
    CFStringRef role;
    CFStringRef subrole;
    CFStringRef value;
    CFRange range;
} Field;

static AXUIElementRef target;
static AXUIElementRef targetWindow;
static pid_t targetPid;
static Field original;
static AXObserverRef axObserver;
static id workspaceObserver;
static NSTimer *focusTimer;
static uintptr_t generation;
static CFMachPortRef inputTap;
static CFRunLoopSourceRef inputSource;
static uint16_t activationKey;
static uint8_t activationMods;
static BOOL commandMode;
static BOOL keyboardInsertion;
// Chromium 的 AX 字串可能在 10,000 UTF-8 bytes 截斷。預留一個 UTF-8 code point。
enum { KeyboardTextLimit = 4096, ChromiumAXValueLimit = 9996 };

#ifndef MURMUR_PASTEBOARD
#define MURMUR_PASTEBOARD NSPasteboard.generalPasteboard
#endif
#ifndef MURMUR_POST_PASTE
#define MURMUR_POST_PASTE CGEventPostToPid
#endif
#ifndef MURMUR_INPUT_WATCH_HEALTHY
#define MURMUR_INPUT_WATCH_HEALTHY (inputTap && inputSource && CGEventTapIsEnabled(inputTap))
#endif
#ifndef MURMUR_TRACE_FILL
#define MURMUR_TRACE_FILL(phase, reason) ((void)(phase), (void)(reason))
#endif

typedef enum {
    FillOK, FillPermission, FillTarget, FillSecure, FillSelection, FillRole,
    FillWatch, FillFocusChanged, FillRangeChanged, FillValueChanged, FillReadOnly,
    FillRejected, FillInputChanged, FillInvalidText, FillUnconfirmed,
    FillKeyboardText, FillKeyboardPermission, FillClipboard, FillUnchanged, FillUnreadable, FillDifferent,
    FillClipboardChanged, FillComposition, FillAXFocusUnsupported, FillAXFocusWatch, FillAXSelectionWatch,
    FillListenPermission, FillInputWatch, FillAXObserver, FillAXValueWatch, FillTapCreate, FillTapSource,
    FillWatchUnconfirmed, FillFocusUnconfirmed, FillTargetWindow, FillAXWindowWatch,
    FillRoleUnavailable, FillSubroleUnavailable, FillEditableUnverified, FillRoleChanged,
    FillAXRangeUnverified, FillAXValueUnavailable, FillWebPositionUnverified, FillSelectedTextMismatch,
    FillPlaceholderConflict, FillWebMarkersUnavailable
} FillResult;

typedef void (*FillCallback)(void *context, int result);

typedef struct {
    FillCallback callback;
    void *context;
    CFStringRef expectedValue;
    CFStringRef expectedFromEmpty;
    CFRange insertedRange;
    NSTimeInterval deadline;
    int64_t eventTag;
    uintptr_t focusRevision;
    BOOL awaitingWrite;
    BOOL reading;
    BOOL sawAXValue;
    BOOL sawChangedValue;
} FillConfirmation;

static FillResult lastResult = FillTarget;
static FillConfirmation confirmation;
static NSTimer *confirmationTimer;
static MurmurPastePayload *stagedResult;

static void trace_fill(const char *phase, int reason) {
    MURMUR_TRACE_FILL(phase, reason);
}

int murmur_stage_result(const char *text, size_t length) {
    if (!NSThread.isMainThread) return 0;
    stagedResult = nil;
    NSString *value = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
    if (!value.length) return 0;
    stagedResult = [[MurmurPastePayload alloc] initWithBoard:MURMUR_PASTEBOARD text:value];
    trace_fill(stagedResult ? "clipboard-staged" : "clipboard-write-failed", 0);
    return stagedResult != nil;
}

int murmur_result_on_clipboard(void) { return NSThread.isMainThread && stagedResult.ownsBoard; }

static void invalidate(FillResult result);
static void request_confirmation_read(void);

static CFTypeRef attribute(AXUIElementRef element, CFStringRef name, CFTypeID type) {
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, name, &value) == kAXErrorSuccess
        && value && CFGetTypeID(value) == type) return value;
    if (value) CFRelease(value);
    return NULL;
}

static AXUIElementRef focused(void) {
    AXUIElementRef system = AXUIElementCreateSystemWide();
    AXUIElementSetMessagingTimeout(system, 0.15f);
    AXUIElementRef element = (AXUIElementRef)attribute(system, kAXFocusedUIElementAttribute, AXUIElementGetTypeID());
    CFRelease(system);
    return element;
}

static void clear_field(Field *field) {
    if (field->role) CFRelease(field->role);
    if (field->subrole) CFRelease(field->subrole);
    if (field->value) CFRelease(field->value);
    *field = (Field){0};
}

static void stop_observing(void) {
    ++generation;
    if (inputTap) {
        CGEventTapEnable(inputTap, false);
        CFMachPortInvalidate(inputTap);
    }
    if (inputSource) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), inputSource, kCFRunLoopCommonModes);
        CFRelease(inputSource);
        inputSource = NULL;
    }
    if (inputTap) {
        CFRelease(inputTap);
        inputTap = NULL;
    }
    [focusTimer invalidate];
    focusTimer = nil;
    [confirmationTimer invalidate];
    confirmationTimer = nil;
    if (workspaceObserver) {
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:workspaceObserver];
        workspaceObserver = nil;
    }
    if (axObserver) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(axObserver), kCFRunLoopCommonModes);
        CFRelease(axObserver);
        axObserver = NULL;
    }
}

static void clear_target(void) {
    stop_observing();
    clear_field(&original);
    if (target) CFRelease(target);
    target = NULL;
    if (targetWindow) CFRelease(targetWindow);
    targetWindow = NULL;
    targetPid = 0;
    commandMode = NO;
    keyboardInsertion = NO;
    if (confirmation.expectedValue) CFRelease(confirmation.expectedValue);
    if (confirmation.expectedFromEmpty) CFRelease(confirmation.expectedFromEmpty);
    confirmation = (FillConfirmation){0};
}

static void invalidate(FillResult result) {
    FillCallback callback = confirmation.callback;
    void *context = confirmation.context;
    // Quartz 事件排入佇列後，監視中斷只能證明無法確認，不能證明沒寫入。
    if (callback) {
        trace_fill(result == FillOK ? "confirmed" : "readback-ended", result);
    }
    if (callback && result == FillFocusChanged) result = FillFocusUnconfirmed;
    else if (callback && (result == FillInputWatch || result == FillListenPermission
        || result == FillAXFocusWatch || result == FillWatch)) result = FillWatchUnconfirmed;
    else if (callback && result != FillOK && result != FillUnchanged
        && result != FillUnreadable && result != FillDifferent) result = FillUnconfirmed;
    lastResult = result;
    clear_target();
    if (callback) callback(context, result);
}

void murmur_release_target(void) {
    if (!NSThread.isMainThread) return;
    if (confirmation.callback) invalidate(FillUnconfirmed);
    else clear_target();
}

static void focus_changed(AXObserverRef observer, AXUIElementRef element, CFStringRef notification, void *context) {
    if (!NSThread.isMainThread || observer != axObserver || (uintptr_t)context != generation) return;
    BOOL selection = CFEqual(notification, kAXSelectedTextChangedNotification);
    BOOL value = CFEqual(notification, kAXValueChangedNotification);
    if (CFEqual(notification, kAXFocusedWindowChangedNotification)) {
        invalidate(FillFocusChanged);
    } else if (!selection && !value) {
        BOOL originalElement = element && target && CFEqual(element, target);
        trace_fill("ax-focus-notification", originalElement);
        if (!confirmation.callback || !originalElement) {
            invalidate(FillFocusChanged);
        } else {
            // 貼上後原欄位也可能送出焦點通知。丟棄進行中的舊讀回，再檢查實際焦點。
            ++confirmation.focusRevision;
            request_confirmation_read();
        }
    } else if (confirmation.callback) {
        // 寫入本身會送出值或選區通知，讀回後才能區分預期變更與外部編輯。
        request_confirmation_read();
    } else {
        invalidate(selection ? FillRangeChanged : FillValueChanged);
    }
}

static CGEventRef input_changed(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    (void)proxy;
    if (!NSThread.isMainThread || (uintptr_t)context != generation) return event;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        invalidate(FillInputWatch);
    } else if (type == kCGEventKeyDown) {
        if (confirmation.eventTag && CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID) == getpid()
            && CGEventGetIntegerValueField(event, kCGEventSourceUserData) == confirmation.eventTag) return event;
        CGEventFlags flags = CGEventGetFlags(event);
        uint8_t mods = ((flags & kCGEventFlagMaskControl) ? 1 : 0)
            | ((flags & kCGEventFlagMaskAlternate) ? 2 : 0)
            | ((flags & kCGEventFlagMaskShift) ? 4 : 0)
            | ((flags & kCGEventFlagMaskCommand) ? 8 : 0);
        if (mods != activationMods || CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) != activationKey) {
            invalidate(FillInputChanged);
        }
    } else {
        invalidate(FillInputChanged);
    }
    return event;
}

static FillResult input_watch_status(void) {
    if (!CGPreflightListenEventAccess()) return FillListenPermission;
    return MURMUR_INPUT_WATCH_HEALTHY ? FillOK : FillInputWatch;
}

static FillResult watch_status(void) {
    if (!axObserver) return FillAXFocusWatch;
    if (!workspaceObserver) return FillWatch;
    return commandMode ? input_watch_status() : FillOK;
}

static FillResult observe_input(void *context) {
    if (!CGPreflightListenEventAccess()) return FillListenPermission;
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventLeftMouseDown)
        | CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventOtherMouseDown)
        | CGEventMaskBit(kCGEventLeftMouseDragged) | CGEventMaskBit(kCGEventRightMouseDragged)
        | CGEventMaskBit(kCGEventOtherMouseDragged);
    inputTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, mask, input_changed, context);
    if (!inputTap) return FillTapCreate;
    inputSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, inputTap, 0);
    if (!inputSource) return FillTapSource;
    CFRunLoopAddSource(CFRunLoopGetMain(), inputSource, kCFRunLoopCommonModes);
    CGEventTapEnable(inputTap, true);
    return input_watch_status();
}

static BOOL notification_supported(AXError result) {
    return result == kAXErrorSuccess || result == kAXErrorNotificationUnsupported;
}

static FillResult observe_target(void) {
    AXError created = AXObserverCreate(targetPid, focus_changed, &axObserver);
    trace_fill("watch-ax-observer", created);
    if (created != kAXErrorSuccess || !axObserver) return FillAXObserver;
    AXUIElementRef app = AXUIElementCreateApplication(targetPid);
    AXUIElementSetMessagingTimeout(app, 0.15f);
    uintptr_t token = ++generation;
    void *context = (void *)token;
    AXError focus = AXObserverAddNotification(axObserver, app, kAXFocusedUIElementChangedNotification, context);
    AXError window = kAXErrorSuccess;
    if (focus == kAXErrorSuccess && !commandMode) {
        window = AXObserverAddNotification(axObserver, app, kAXFocusedWindowChangedNotification, context);
        trace_fill("watch-ax-window", window);
    }
    CFRelease(app);
    trace_fill("watch-ax-focus", focus);
    if (focus == kAXErrorNotificationUnsupported) return FillAXFocusUnsupported;
    if (focus != kAXErrorSuccess) return FillAXFocusWatch;
    if (window != kAXErrorSuccess) return FillAXWindowWatch;

    AXError selection = AXObserverAddNotification(axObserver, target, kAXSelectedTextChangedNotification, context);
    AXError value = AXObserverAddNotification(axObserver, target, kAXValueChangedNotification, context);
    trace_fill("watch-ax-selection", selection);
    trace_fill("watch-ax-value", value);
    if (selection != kAXErrorSuccess && !(commandMode && notification_supported(selection))) return FillAXSelectionWatch;
    if (value != kAXErrorSuccess && !(commandMode && notification_supported(value))) return FillAXValueWatch;
    if (commandMode) {
        FillResult input = observe_input(context);
        trace_fill("watch-input", input);
        if (input != FillOK) return input;
    }

    workspaceObserver = [NSWorkspace.sharedWorkspace.notificationCenter
        addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:nil
        usingBlock:^(NSNotification *notification) {
            NSRunningApplication *activated = notification.userInfo[NSWorkspaceApplicationKey];
            void (^check)(void) = ^{
                if (token != generation) return;
                trace_fill("workspace-activation", activated.processIdentifier == targetPid);
                invalidate(FillFocusChanged);
            };
            if (NSThread.isMainThread) check();
            else dispatch_async(dispatch_get_main_queue(), check);
        }];
    if (!workspaceObserver) return FillWatch;
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(axObserver), kCFRunLoopCommonModes);
    return FillOK;
}

static BOOL matches_focus(AXUIElementRef element, pid_t pid) {
    AXUIElementRef current = focused();
    pid_t currentPid = 0;
    BOOL same = current && AXUIElementGetPid(current, &currentPid) == kAXErrorSuccess
        && currentPid == pid && CFEqual(current, element);
    if (current) CFRelease(current);
    return same;
}

static BOOL matches_window(AXUIElementRef element, pid_t pid, AXUIElementRef window) {
    if (!window) return NO;
    pid_t windowPid = 0;
    if (AXUIElementGetPid(window, &windowPid) != kAXErrorSuccess || windowPid != pid) return NO;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, 0.15f);
    AXUIElementRef active = (AXUIElementRef)attribute(app, kAXFocusedWindowAttribute, AXUIElementGetTypeID());
    CFRelease(app);
    AXUIElementRef owner = active && CFEqual(active, window)
        ? (AXUIElementRef)attribute(element, kAXWindowAttribute, AXUIElementGetTypeID()) : NULL;
    BOOL matches = owner && CFEqual(owner, window);
    if (owner) CFRelease(owner);
    if (active) CFRelease(active);
    return matches;
}

static BOOL still_focused(void) {
    return target && AXIsProcessTrusted()
        && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == targetPid
        && (commandMode || matches_window(target, targetPid, targetWindow))
        && matches_focus(target, targetPid);
}

static FillResult read_safety(AXUIElementRef element, Field *field) {
    if (IsSecureEventInputEnabled()) return FillSecure;
    CFTypeRef protected = attribute(element, (__bridge CFStringRef)NSAccessibilityContainsProtectedContentAttribute, CFBooleanGetTypeID());
    if (protected) {
        BOOL secret = CFBooleanGetValue((CFBooleanRef)protected);
        CFRelease(protected);
        if (secret) return FillSecure;
    }
    field->role = (CFStringRef)attribute(element, kAXRoleAttribute, CFStringGetTypeID());
    CFTypeRef subrole = NULL;
    AXError subroleResult = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute, &subrole);
    if (subroleResult == kAXErrorSuccess && subrole && CFGetTypeID(subrole) == CFStringGetTypeID()) {
        field->subrole = subrole;
        if (CFEqual(field->subrole, kAXSecureTextFieldSubrole)) return FillSecure;
        if (CFStringGetLength(field->subrole) == 0) return FillSubroleUnavailable;
    } else {
        if (subrole) CFRelease(subrole);
        if (subroleResult != kAXErrorNoValue && subroleResult != kAXErrorAttributeUnsupported) return FillSubroleUnavailable;
    }
    if (!field->role) return FillRoleUnavailable;
    if (CFEqual(field->role, kAXTextFieldRole) || CFEqual(field->role, kAXTextAreaRole)) return FillOK;
    if (!CFEqual(field->role, kAXGroupRole)) return FillRole;

    // 網頁編輯器可以暴露 AXGroup。只接受明確標示自身為可編輯根節點的群組。
    CFTypeRef editable = attribute(element, CFSTR("AXEditableAncestor"), AXUIElementGetTypeID());
    BOOL editableRoot = editable && CFEqual(editable, element);
    if (editable) CFRelease(editable);
    return editableRoot ? FillOK : FillEditableUnverified;
}

static FillResult read_content(AXUIElementRef element, Field *field) {
    AXValueRef range = (AXValueRef)attribute(element, kAXSelectedTextRangeAttribute, AXValueGetTypeID());
    BOOL valid = range && AXValueGetType(range) == kAXValueCFRangeType
        && AXValueGetValue(range, kAXValueCFRangeType, &field->range);
    if (range) CFRelease(range);
    if (!valid || field->range.location < 0 || field->range.length < 0) return FillAXRangeUnverified;
    field->value = (CFStringRef)attribute(element, kAXValueAttribute, CFStringGetTypeID());
    if (!field->value) return FillAXValueUnavailable;
    CFIndex size = CFStringGetLength(field->value);
    return field->range.location <= size && field->range.length <= size - field->range.location
        ? FillOK : FillAXRangeUnverified;
}

static BOOL complete_chromium_value(CFStringRef value) {
    CFRange range = CFRangeMake(0, CFStringGetLength(value));
    CFIndex bytes = 0;
    return CFStringGetBytes(value, range, kCFStringEncodingUTF8, 0, false, NULL, 0, &bytes) == range.length
        && bytes <= ChromiumAXValueLimit;
}

static BOOL same_selected_text(const Field *field, CFStringRef selected) {
    return selected && CFStringGetLength(selected) == field->range.length
        && CFStringCompareWithOptions(field->value, selected, field->range, 0) == kCFCompareEqualTo;
}

static CFTypeRef marker_attribute(AXUIElementRef element, CFStringRef name, CFTypeRef parameter, CFTypeID type) {
    CFTypeRef result = NULL;
    if (AXUIElementCopyParameterizedAttributeValue(element, name, parameter, &result) == kAXErrorSuccess
        && result && CFGetTypeID(result) == type) return result;
    if (result) CFRelease(result);
    return NULL;
}

static NSString *marker_text(AXUIElementRef element, AXTextMarkerRef start, AXTextMarkerRef end) {
    if (!start || !end) return nil;
    AXTextMarkerRangeRef range = AXTextMarkerRangeCreate(kCFAllocatorDefault, start, end);
    if (!range) return nil;
    NSString *text = CFBridgingRelease(marker_attribute(element, CFSTR("AXStringForTextMarkerRange"),
        range, CFStringGetTypeID()));
    CFRelease(range);
    return text;
}

static FillResult verify_chromium_range(AXUIElementRef element, const Field *field) {
    NSString *value = (__bridge NSString *)field->value;
    if ([value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location == NSNotFound) return FillOK;
    // 以不依賴數字偏移的文字標記讀出三段內容，驗證整欄文字與選區座標一致。
    id whole = CFBridgingRelease(marker_attribute(element, CFSTR("AXTextMarkerRangeForUIElement"),
        element, AXTextMarkerRangeGetTypeID()));
    id selection = CFBridgingRelease(attribute(element, CFSTR("AXSelectedTextMarkerRange"), AXTextMarkerRangeGetTypeID()));
    if (!whole || !selection) return FillWebMarkersUnavailable;
    id first = CFBridgingRelease(AXTextMarkerRangeCopyStartMarker((__bridge AXTextMarkerRangeRef)whole));
    id last = CFBridgingRelease(AXTextMarkerRangeCopyEndMarker((__bridge AXTextMarkerRangeRef)whole));
    id start = CFBridgingRelease(AXTextMarkerRangeCopyStartMarker((__bridge AXTextMarkerRangeRef)selection));
    id end = CFBridgingRelease(AXTextMarkerRangeCopyEndMarker((__bridge AXTextMarkerRangeRef)selection));
    if (!first || !last || !start || !end) return FillWebMarkersUnavailable;

    NSString *prefix = marker_text(element, (__bridge AXTextMarkerRef)first, (__bridge AXTextMarkerRef)start);
    NSString *selected = marker_text(element, (__bridge AXTextMarkerRef)start, (__bridge AXTextMarkerRef)end);
    NSString *suffix = marker_text(element, (__bridge AXTextMarkerRef)end, (__bridge AXTextMarkerRef)last);
    if (!prefix || !selected || !suffix) return FillWebMarkersUnavailable;
    if (prefix.length != (NSUInteger)field->range.location
        || selected.length != (NSUInteger)field->range.length) return FillWebPositionUnverified;
    NSString *reconstructed = [[prefix stringByAppendingString:selected] stringByAppendingString:suffix];
    return CFEqual((__bridge CFStringRef)reconstructed, field->value) ? FillOK : FillWebPositionUnverified;
}

static BOOL uses_web_paste(AXUIElementRef element, pid_t pid) {
    AXUIElementRef ancestor = (AXUIElementRef)CFRetain(element);
    for (int depth = 0; ancestor && depth < 16; ++depth) {
        pid_t owner = 0;
        if (AXUIElementGetPid(ancestor, &owner) != kAXErrorSuccess || owner != pid) break;
        CFStringRef role = (CFStringRef)attribute(ancestor, kAXRoleAttribute, CFStringGetTypeID());
        BOOL webArea = role && CFEqual(role, CFSTR("AXWebArea"));
        if (role) CFRelease(role);
        if (webArea) {
            CFRelease(ancestor);
            return YES;
        }
        AXUIElementRef parent = (AXUIElementRef)attribute(ancestor, kAXParentAttribute, AXUIElementGetTypeID());
        CFRelease(ancestor);
        ancestor = parent;
    }
    if (ancestor) CFRelease(ancestor);
    return NO;
}

static BOOL same_safety(const Field *left, const Field *right) {
    BOOL subrole = left->subrole && right->subrole ? CFEqual(left->subrole, right->subrole)
        : left->subrole == right->subrole;
    return subrole && CFEqual(left->role, right->role);
}

static FillResult verify_target(void) {
    if (!AXIsProcessTrusted()) return FillPermission;
    if (!still_focused()) return FillFocusChanged;
    Field current = {0}, after = {0};
    FillResult result = read_safety(target, &current);
    if (result == FillOK) {
        result = same_safety(&original, &current) ? read_content(target, &current) : FillRoleChanged;
    }
    if (result == FillOK) {
        if (current.range.location != original.range.location || current.range.length != original.range.length)
            result = FillRangeChanged;
        else if (!CFEqual(current.value, original.value)) result = FillValueChanged;
        else {
            result = read_safety(target, &after);
            if (result == FillOK && !same_safety(&current, &after)) result = FillRoleChanged;
            if (result == FillOK && !still_focused()) result = FillFocusChanged;
        }
    }
    clear_field(&current);
    clear_field(&after);
    return result;
}

static FillResult check_writable(void) {
    if (keyboardInsertion) {
        CFTypeRef editable = attribute(target, CFSTR("AXEditableAncestor"), AXUIElementGetTypeID());
        CFTypeRef enabled = attribute(target, kAXEnabledAttribute, CFBooleanGetTypeID());
        CFTypeRef readOnly = attribute(target, CFSTR("AXReadOnly"), CFBooleanGetTypeID());
        BOOL allowed = editable && CFEqual(editable, target) && enabled != kCFBooleanFalse && readOnly != kCFBooleanTrue;
        if (editable) CFRelease(editable);
        if (enabled) CFRelease(enabled);
        if (readOnly) CFRelease(readOnly);
        return !AXIsProcessTrusted() ? FillPermission : allowed ? FillOK : FillReadOnly;
    }
    Boolean settable = false;
    AXError error = AXUIElementIsAttributeSettable(target, kAXSelectedTextAttribute, &settable);
    if (error == kAXErrorSuccess && settable) return FillOK;
    return error == kAXErrorAPIDisabled || !AXIsProcessTrusted() ? FillPermission : FillReadOnly;
}

static FillResult capture_target(int command, char **text, size_t *length, uint16_t key, uint8_t mods, pid_t expectedPid) {
    if (!NSThread.isMainThread) return command ? FillSelection : FillTarget;
    murmur_release_target();
    lastResult = FillTarget;
    commandMode = command != 0;
    activationKey = key;
    activationMods = mods;
    if (!AXIsProcessTrusted()) {
        lastResult = FillPermission;
        return FillPermission;
    }
    if (expectedPid <= 0 || expectedPid == getpid()
        || NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != expectedPid) return FillTarget;
    target = focused();
    if (!target || AXUIElementGetPid(target, &targetPid) != kAXErrorSuccess
        || targetPid <= 0 || targetPid == getpid() || targetPid != expectedPid) goto finish;
    AXUIElementSetMessagingTimeout(target, 0.15f);
    if (!commandMode) {
        targetWindow = (AXUIElementRef)attribute(target, kAXWindowAttribute, AXUIElementGetTypeID());
        if (!matches_window(target, targetPid, targetWindow)) {
            lastResult = FillTargetWindow;
            goto finish;
        }
    }
    if (!still_focused()) goto finish;

    lastResult = read_safety(target, &original);
    if (lastResult != FillOK) goto finish;
    keyboardInsertion = uses_web_paste(target, targetPid);
    FillResult watching = observe_target();
    if (!command && watching != FillOK) {
        lastResult = watching;
        goto finish;
    }
    lastResult = read_content(target, &original);
    if (lastResult != FillOK) goto finish;
    lastResult = verify_target();
    if (lastResult != FillOK) goto finish;

    if (command) {
        lastResult = FillSelection;
        if (original.range.length == 0 || original.range.length > 20000) goto finish;
        CFStringRef selected = NULL;
        if (verify_target() == FillOK) {
            selected = (CFStringRef)attribute(target, kAXSelectedTextAttribute, CFStringGetTypeID());
        }
        if (!selected) goto finish;
        BOOL matches = same_selected_text(&original, selected);
        if (matches && verify_target() == FillOK) {
            NSData *data = [(__bridge NSString *)selected dataUsingEncoding:NSUTF8StringEncoding];
            if (data.length && data.length <= 20000) {
                *text = malloc(data.length);
                if (*text) {
                    memcpy(*text, data.bytes, data.length);
                    *length = data.length;
                }
            }
        }
        CFRelease(selected);
        if (!*text) goto finish;
    }

    lastResult = watching;
    if (lastResult == FillOK && keyboardInsertion) lastResult = verify_chromium_range(target, &original);
    if (lastResult == FillOK) lastResult = check_writable();
    if (lastResult == FillOK) lastResult = verify_target();
    if (lastResult == FillOK) {
        focusTimer = [NSTimer timerWithTimeInterval:0.08 repeats:YES block:^(NSTimer *timer) {
            if (timer != focusTimer) return;
            FillResult result = verify_target();
            if (result != FillOK) invalidate(result);
        }];
        [[NSRunLoop mainRunLoop] addTimer:focusTimer forMode:NSRunLoopCommonModes];
        return FillOK;
    }

finish:
    murmur_release_target();
    return lastResult;
}

int murmur_capture_target(int command, char **text, size_t *length, uint16_t key, uint8_t mods) {
    if (!NSThread.isMainThread) return command ? FillSelection : FillTarget;
    pid_t expected = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    FillResult result = capture_target(command, text, length, key, mods, expected);
    trace_fill("capture", result);
    return result;
}

static BOOL same_range(CFRange left, CFRange right) {
    return left.location == right.location && left.length == right.length;
}

static void request_confirmation_read(void) {
    if (!confirmation.callback || confirmation.awaitingWrite) return;
    if (!stagedResult.ownsBoard) {
        invalidate(FillClipboardChanged);
        return;
    }
    if (NSProcessInfo.processInfo.systemUptime >= confirmation.deadline) {
        invalidate(!confirmation.sawAXValue ? FillUnreadable
            : confirmation.sawChangedValue ? FillDifferent : FillUnchanged);
        return;
    }
    if (!AXIsProcessTrusted()) {
        invalidate(FillPermission);
        return;
    }
    if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != targetPid) {
        trace_fill("readback-frontmost-before", 0);
        invalidate(FillFocusChanged);
        return;
    }
    FillResult watching = watch_status();
    if (watching != FillOK) {
        invalidate(watching);
        return;
    }
    if (confirmation.reading) return;

    confirmation.reading = YES;
    const uintptr_t token = generation;
    const uintptr_t focusRevision = confirmation.focusRevision;
    const pid_t pid = targetPid;
    const BOOL checkSelection = !keyboardInsertion;
    const BOOL checkPlaceholder = confirmation.expectedFromEmpty != NULL;
    const BOOL checkWindow = !commandMode;
    id elementOwner = (__bridge id)target;
    id windowOwner = (__bridge id)targetWindow;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        AXUIElementRef element = (__bridge AXUIElementRef)elementOwner;
        AXUIElementRef window = (__bridge AXUIElementRef)windowOwner;
        __block Field current = {0};
        NSString *placeholder = nil;
        FillResult result = !AXIsProcessTrusted() ? FillPermission
            : (checkWindow && !matches_window(element, pid, window)) ? FillFocusChanged
            : !matches_focus(element, pid) ? FillFocusChanged
            : read_safety(element, &current);
        if (result == FillFocusChanged) trace_fill("readback-ax-focus-before", 0);
        BOOL rangeReadable = checkSelection && result == FillOK && read_content(element, &current) == FillOK;
        if (result == FillOK) {
            if (!checkSelection) current.value = (CFStringRef)attribute(element, kAXValueAttribute, CFStringGetTypeID());
            if (checkPlaceholder) placeholder = CFBridgingRelease(attribute(element, CFSTR("AXPlaceholderValue"), CFStringGetTypeID()));
            Field after = {0};
            result = read_safety(element, &after);
            if (result == FillOK && !same_safety(&current, &after)) result = FillRoleChanged;
            if (result == FillOK && ((checkWindow && !matches_window(element, pid, window)) || !matches_focus(element, pid))) {
                trace_fill("readback-ax-focus-after", 0);
                result = FillFocusChanged;
            }
            clear_field(&after);
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (token == generation && confirmation.callback) {
                confirmation.reading = NO;
                FillResult watching = watch_status();
                if (!AXIsProcessTrusted()) {
                    invalidate(FillPermission);
                } else if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != pid) {
                    trace_fill("readback-frontmost-after", 0);
                    invalidate(FillFocusChanged);
                } else if (watching != FillOK) {
                    invalidate(watching);
                } else if (!stagedResult.ownsBoard) {
                    invalidate(FillClipboardChanged);
                } else if (NSProcessInfo.processInfo.systemUptime >= confirmation.deadline) {
                    invalidate(!confirmation.sawAXValue ? FillUnreadable
                        : confirmation.sawChangedValue ? FillDifferent : FillUnchanged);
                } else if (result != FillOK) {
                    invalidate(result);
                } else if (focusRevision != confirmation.focusRevision) {
                    request_confirmation_read();
                } else {
                    if (current.value) {
                        confirmation.sawAXValue = YES;
                        if (!CFEqual(original.value, current.value)) confirmation.sawChangedValue = YES;
                    }
                    CFRange inserted = confirmation.insertedRange;
                    CFRange caret = CFRangeMake(inserted.location + inserted.length, 0);
                    BOOL selectionMatches = !checkSelection || (rangeReadable
                        && (same_range(caret, current.range) || same_range(inserted, current.range)));
                    BOOL valueMatches = current.value && (CFEqual(confirmation.expectedValue, current.value)
                        || (confirmation.expectedFromEmpty && CFEqual(confirmation.expectedFromEmpty, current.value)));
                    BOOL placeholderStable = !checkPlaceholder || (placeholder && CFEqual((__bridge CFStringRef)placeholder, original.value));
                    if (IsSecureEventInputEnabled()) {
                        invalidate(FillSecure);
                    } else if (!same_safety(&original, &current)) {
                        invalidate(FillRoleChanged);
                    } else if (selectionMatches && valueMatches && placeholderStable && !CFEqual(original.value, current.value)) {
                        // 網頁多行欄位的游標偏移可能不計換行。確認整個欄位的實際文字。
                        invalidate(FillOK);
                    }
                }
            }
            clear_field(&current);
        });
    });
}

static FillResult build_paste_events(NSString *text, CGEventRef *down, CGEventRef *up) {
    NSUInteger length = text.length;
    if (length == 0 || length > KeyboardTextLimit) return FillKeyboardText;
    for (NSUInteger i = 0; i < length; ++i) {
        UniChar ch = [text characterAtIndex:i];
        if ((ch < 0x20 && ch != '\n') || (ch >= 0x7f && ch <= 0x9f)) return FillKeyboardText;
    }
    *down = CGEventCreateKeyboardEvent(NULL, kVK_ANSI_V, true);
    *up = CGEventCreateKeyboardEvent(NULL, kVK_ANSI_V, false);
    if (!*down || !*up) return FillKeyboardText;
    CGEventSetFlags(*down, kCGEventFlagMaskCommand);
    CGEventSetFlags(*up, kCGEventFlagMaskCommand);
    return FillOK;
}

static BOOL has_marked_input(AXUIElementRef element) {
    AXValueRef marked = (AXValueRef)attribute(element, CFSTR("AXTextInputMarkedRange"), AXValueGetTypeID());
    if (!marked) return NO;
    CFRange range = {0};
    BOOL active = AXValueGetType(marked) == kAXValueCFRangeType && AXValueGetValue(marked, kAXValueCFRangeType, &range)
        && range.location >= 0 && range.length > 0;
    CFRelease(marked);
    return active;
}

void murmur_insert(const char *text, size_t length, FillCallback callback, void *context) {
    if (!callback) return;
    if (!NSThread.isMainThread || !target) {
        FillResult result = !NSThread.isMainThread || lastResult == FillOK ? FillTarget : lastResult;
        trace_fill("preflight-refused", result);
        callback(context, result);
        return;
    }
    if (confirmation.callback) {
        callback(context, FillUnconfirmed);
        return;
    }

    NSString *value = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
    CGEventRef down = NULL, up = NULL;
    FillResult result = !value ? FillInvalidText
        : !AXIsProcessTrusted() ? FillPermission
        : watch_status();
    if (result == FillOK) {
        result = !stagedResult.ownsBoard ? FillClipboardChanged
            : !CGPreflightPostEventAccess() ? FillKeyboardPermission
            : check_writable();
    }
    const CGEventFlags modifiers = kCGEventFlagMaskCommand | kCGEventFlagMaskShift
        | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate;
    if (result == FillOK && keyboardInsertion) {
        if (!complete_chromium_value(original.value)) result = FillKeyboardText;
        else result = verify_chromium_range(target, &original);
        if (result == FillOK && original.range.length > 0) {
            CFStringRef selected = (CFStringRef)attribute(target, kAXSelectedTextAttribute, CFStringGetTypeID());
            if (!same_selected_text(&original, selected)) result = FillSelectedTextMismatch;
            if (selected) CFRelease(selected);
        }
    }
    if (result == FillOK) result = build_paste_events(value, &down, &up);
    CFMutableStringRef expected = NULL;
    CFStringRef expectedFromEmpty = NULL;
    if (result == FillOK) {
        expected = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, original.value);
        if (expected) {
            CFStringReplace(expected, original.range, (__bridge CFStringRef)value);
            if (keyboardInsertion && !complete_chromium_value(expected)) result = FillKeyboardText;
        } else result = FillInvalidText;
        if (keyboardInsertion && original.range.location == 0 && original.range.length == 0 && CFStringGetLength(original.value)) {
            CFStringRef placeholder = (CFStringRef)attribute(target, CFSTR("AXPlaceholderValue"), CFStringGetTypeID());
            if (placeholder && CFEqual(placeholder, original.value)) {
                // Chromium 可把提示字串當作 AXValue，也可能遇到使用者真的輸入相同字串。
                // 兩種情況的游標都在欄位起點，讀回須改變真值且排除原提示。
                if (CFEqual(placeholder, (__bridge CFStringRef)value)) result = FillPlaceholderConflict;
                else expectedFromEmpty = CFRetain((__bridge CFStringRef)value);
            }
            if (placeholder) CFRelease(placeholder);
        }
    }
    if (result == FillOK && has_marked_input(target)) result = FillComposition;
    if (result == FillOK) result = verify_target();
    if (result == FillOK && (CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) & modifiers)) {
        result = FillInputChanged;
    }
    if (result == FillOK && !stagedResult.ownsBoard) result = FillClipboardChanged;
    if (result != FillOK) {
        if (down) CFRelease(down);
        if (up) CFRelease(up);
        if (expected) CFRelease(expected);
        if (expectedFromEmpty) CFRelease(expectedFromEmpty);
        trace_fill("preflight-refused", result);
        invalidate(result);
        callback(context, result);
        return;
    }

    confirmation = (FillConfirmation){
        .callback = callback,
        .context = context,
        .expectedValue = expected,
        .expectedFromEmpty = expectedFromEmpty,
        .insertedRange = CFRangeMake(original.range.location, value.length),
        .awaitingWrite = YES,
    };
    [focusTimer invalidate];
    focusTimer = nil;
    const uintptr_t token = generation;
    const pid_t pid = targetPid;
    if (commandMode) {
        confirmation.eventTag = (int64_t)token;
        CGEventSetIntegerValueField(down, kCGEventSourceUserData, confirmation.eventTag);
    }
    MURMUR_POST_PASTE(pid, down);
    MURMUR_POST_PASTE(pid, up);
    trace_fill("paste-dispatched", 0);
    CFRelease(down);
    CFRelease(up);
    if (token != generation || !confirmation.callback) return;

    confirmation.awaitingWrite = NO;
    confirmation.deadline = NSProcessInfo.processInfo.systemUptime + 2.8;
    confirmationTimer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
        if (timer == confirmationTimer) request_confirmation_read();
    }];
    [NSRunLoop.mainRunLoop addTimer:confirmationTimer forMode:NSRunLoopCommonModes];
    request_confirmation_read();
}

void murmur_free(char *value, size_t length) {
    if (value) {
        memset_s(value, length, 0, length);
        free(value);
    }
}
int murmur_ax_permission(void) { return AXIsProcessTrusted(); }
int murmur_mic_permission(void) { return (int)[AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]; }
void murmur_request_mic(void) {
    if (NSThread.isMainThread) [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) { (void)granted; }];
}
void murmur_open_permission(int microphone) {
    if (!NSThread.isMainThread) return;
    NSString *pane = microphone ? @"Privacy_Microphone" : @"Privacy_Accessibility";
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:pane]]];
}
int murmur_copy(const char *text, size_t length) {
    if (!NSThread.isMainThread) return 1;
    NSString *value = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
    if (!value) return 1;
    [NSPasteboard.generalPasteboard clearContents];
    return [NSPasteboard.generalPasteboard setString:value forType:NSPasteboardTypeString] ? 0 : 1;
}
char *murmur_app_name(size_t *length) {
    if (!NSThread.isMainThread) return NULL;
    const char *name = (NSWorkspace.sharedWorkspace.frontmostApplication.localizedName ?: @"").UTF8String;
    if (!name) return NULL;
    *length = strlen(name);
    return strdup(name);
}
static NSMutableDictionary *key_query(void) {
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService:@"com.colosscious.murmur",
              (__bridge id)kSecAttrAccount:@"openai-api-key"} mutableCopy];
}
int murmur_has_key(void) {
    NSMutableDictionary *query = key_query();
    query[(__bridge id)kSecReturnAttributes] = @YES;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (result) CFRelease(result);
    if (status == errSecItemNotFound) return 0;
    return status == errSecSuccess ? 1 : -1;
}
char *murmur_get_key(size_t *length) {
    @autoreleasepool {
        NSMutableDictionary *query = key_query();
        query[(__bridge id)kSecReturnData] = @YES;
        CFTypeRef result = NULL;
        if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess) return NULL;
        if (!result || CFGetTypeID(result) != CFDataGetTypeID()) {
            if (result) CFRelease(result);
            return NULL;
        }
        CFDataRef data = (CFDataRef)result;
        CFIndex size = CFDataGetLength(data);
        char *key = size > 0 && size <= 4096 ? malloc(size) : NULL;
        if (key) {
            memcpy(key, CFDataGetBytePtr(data), size);
            *length = size;
        }
        CFRelease(data);
        return key;
    }
}
int murmur_set_key(const unsigned char *key, size_t length) {
    @autoreleasepool {
        NSMutableDictionary *query = key_query();
        CFDataRef data = CFDataCreateWithBytesNoCopy(kCFAllocatorDefault, key, length, kCFAllocatorNull);
        if (!data) return errSecAllocate;
        NSDictionary *attributes = @{(__bridge id)kSecValueData:(__bridge id)data};
        OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)attributes);
        if (status == errSecItemNotFound) {
            // macOS 登入鑰匙圈使用預設存取控制。
            [query addEntriesFromDictionary:attributes];
            status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
        }
        CFRelease(data);
        return (int)status;
    }
}
int murmur_delete_key(void) {
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)key_query());
    return status == errSecItemNotFound ? 0 : (int)status;
}

typedef void (*LocaleCallback)(void);
static id localeObserver;
static id localeActivationObserver;
static NSTimer *localeTimer;

char *murmur_preferred_languages(size_t *length) {
    const char *languages = [NSLocale.preferredLanguages componentsJoinedByString:@"\n"].UTF8String;
    if (!languages) return NULL;
    *length = strlen(languages);
    return strdup(languages);
}

void murmur_watch_locale(LocaleCallback callback) {
    if (!NSThread.isMainThread) return;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    if (localeObserver) [center removeObserver:localeObserver];
    if (localeActivationObserver) [center removeObserver:localeActivationObserver];
    [localeTimer invalidate];
    localeObserver = nil;
    localeActivationObserver = nil;
    localeTimer = nil;
    if (!callback) return;
    void (^refresh)(NSNotification *) = ^(NSNotification *notification) {
        (void)notification;
        callback();
    };
    localeObserver = [center addObserverForName:NSCurrentLocaleDidChangeNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:refresh];
    localeActivationObserver = [center addObserverForName:NSApplicationDidBecomeActiveNotification object:NSApp
        queue:NSOperationQueue.mainQueue usingBlock:refresh];
    // 偏好語言清單變更時，地區 locale 不一定一併變動。
    localeTimer = [NSTimer timerWithTimeInterval:5.0 repeats:YES block:^(NSTimer *timer) {
        if (timer == localeTimer) callback();
    }];
    [NSRunLoop.mainRunLoop addTimer:localeTimer forMode:NSRunLoopCommonModes];
}

void murmur_show_without_activation(void *windowPointer) {
    if (!NSThread.isMainThread || !windowPointer) return;
    NSWindow *window = (__bridge NSWindow *)windowPointer;
    if (!window.canBecomeKeyWindow) [window orderFrontRegardless];
}
