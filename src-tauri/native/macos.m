#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Security/Security.h>
#import "pasteboard.h"
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// 回填工作階段由主執行緒管理。錄音開始時記下目標 App 與焦點欄位；貼上前只核對
// 權限、前景 App、焦點欄位與非密碼。欄位文字、選區與座標不是貼上條件，
// Chromium/Electron 的 AX 資料本來就不穩，貼上後的讀回只決定提示。
static AXUIElementRef target;
static pid_t targetPid;
static BOOL commandMode;
static BOOL pasted;
// 錄音開始時 Chromium 尚未建立 AX 樹：記下等待焦點元素出現的 App，由計時器補抓。
static pid_t pendingPid;
static NSTimer *resolveTimer;
static NSString *commandSelection;
static uintptr_t session;
// 指令模式的選取文字送往 API，上限沿用 20,000 UTF-8 bytes。
enum { SelectionByteLimit = 20000 };

#ifndef MURMUR_PASTEBOARD
#define MURMUR_PASTEBOARD NSPasteboard.generalPasteboard
#endif
#ifndef MURMUR_POST_PASTE
#define MURMUR_POST_PASTE CGEventPostToPid
#endif

typedef enum {
    FillOK, FillPermission, FillTarget, FillSecure, FillSelection, FillFocusChanged,
    FillKeyboardPermission, FillClipboardChanged, FillUnconfirmed
} FillResult;

typedef void (*FillCallback)(void *context, int result);

static FillResult lastResult = FillTarget;
static FillCallback pendingCallback;
static void *pendingContext;
static MurmurPastePayload *stagedResult;

int murmur_stage_result(const char *text, size_t length) {
    if (!NSThread.isMainThread) return 0;
    stagedResult = nil;
    NSString *value = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
    if (!value.length) return 0;
    stagedResult = [[MurmurPastePayload alloc] initWithBoard:MURMUR_PASTEBOARD text:value];
    return stagedResult != nil;
}

int murmur_result_on_clipboard(void) { return NSThread.isMainThread && stagedResult.ownsBoard; }

static CFTypeRef attribute(AXUIElementRef element, CFStringRef name, CFTypeID type) {
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, name, &value) == kAXErrorSuccess
        && value && CFGetTypeID(value) == type) return value;
    if (value) CFRelease(value);
    return NULL;
}

static NSString *string_attribute(AXUIElementRef element, CFStringRef name) {
    return CFBridgingRelease(attribute(element, name, CFStringGetTypeID()));
}

static AXUIElementRef focused(void) {
    AXUIElementRef system = AXUIElementCreateSystemWide();
    AXUIElementSetMessagingTimeout(system, 0.15f);
    AXUIElementRef element = (AXUIElementRef)attribute(system, kAXFocusedUIElementAttribute, AXUIElementGetTypeID());
    CFRelease(system);
    return element;
}

static void stop_resolving(void) {
    [resolveTimer invalidate];
    resolveTimer = nil;
    pendingPid = 0;
}

static void clear_target(void) {
    ++session;
    stop_resolving();
    if (target) CFRelease(target);
    target = NULL;
    targetPid = 0;
    commandMode = NO;
    pasted = NO;
    commandSelection = nil;
}

// 回呼無論貼上成功、拒絕、確認逾時或取消，都只完成一次。
static void finish(FillResult result) {
    FillCallback callback = pendingCallback;
    void *context = pendingContext;
    pendingCallback = NULL;
    pendingContext = NULL;
    lastResult = result;
    clear_target();
    if (callback) callback(context, result);
}

void murmur_release_target(void) {
    if (!NSThread.isMainThread) return;
    if (pendingCallback) finish(FillUnconfirmed);
    else clear_target();
}

// 密碼欄位：安全輸入開啟、受保護內容或 secure 子角色。讀不到屬性不視為密碼欄位。
static BOOL is_secret(AXUIElementRef element) {
    if (IsSecureEventInputEnabled()) return YES;
    CFTypeRef protected = attribute(element, (__bridge CFStringRef)NSAccessibilityContainsProtectedContentAttribute, CFBooleanGetTypeID());
    if (protected) {
        BOOL secret = CFBooleanGetValue((CFBooleanRef)protected);
        CFRelease(protected);
        if (secret) return YES;
    }
    return [string_attribute(element, kAXSubroleAttribute) isEqualToString:(__bridge NSString *)kAXSecureTextFieldSubrole];
}

// 前景 App 與焦點欄位仍是錄音開始時的那一個。
static BOOL same_focus(void) {
    if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != targetPid) return NO;
    // 查不到焦點元素只是暫時讀不到，不代表焦點已換；短暫重試後仍讀不到才拒絕。
    AXUIElementRef current = focused();
    for (int attempt = 0; attempt < 3 && !current; ++attempt) {
        usleep(60000);
        current = focused();
    }
    pid_t currentPid = 0;
    BOOL same = current && AXUIElementGetPid(current, &currentPid) == kAXErrorSuccess
        && currentPid == targetPid && CFEqual(current, target);
    if (current) CFRelease(current);
    return same;
}

// Chromium/Electron 在第一次 AX 查詢前不建立 AX 樹，冷啟動時要約 2 秒才查得到焦點元素。
// 設定 AXManualAccessibility 可喚醒；已建立後立即可查。
static void wake_accessibility(pid_t pid) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, 0.15f);
    AXUIElementSetAttributeValue(app, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
    CFRelease(app);
}

// 目前焦點元素屬於預期 App 且不是密碼欄位時，記為目標。FillTarget 表示還查不到，可再試。
static FillResult adopt_focus(pid_t expectedPid) {
    AXUIElementRef element = focused();
    pid_t pid = 0;
    if (!element || AXUIElementGetPid(element, &pid) != kAXErrorSuccess || pid != expectedPid) {
        if (element) CFRelease(element);
        return FillTarget;
    }
    AXUIElementSetMessagingTimeout(element, 0.15f);
    if (is_secret(element)) {
        CFRelease(element);
        return FillSecure;
    }
    target = element;
    targetPid = pid;
    return FillOK;
}

static FillResult capture_target(int command, char **text, size_t *length, pid_t expectedPid) {
    if (!NSThread.isMainThread) return command ? FillSelection : FillTarget;
    murmur_release_target();
    lastResult = FillTarget;
    if (!AXIsProcessTrusted()) {
        lastResult = FillPermission;
        return FillPermission;
    }
    if (expectedPid <= 0 || expectedPid == getpid()
        || NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != expectedPid) return FillTarget;
    commandMode = command != 0;
    FillResult found = adopt_focus(expectedPid);
    if (found == FillTarget) {
        wake_accessibility(expectedPid);
        // 指令模式要先讀選取文字，等到查得到為止；聽寫不等，錄音照常開始。
        const NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + (commandMode ? 3.0 : 0.3);
        while (found == FillTarget && NSProcessInfo.processInfo.systemUptime < deadline) {
            usleep(50000);
            found = adopt_focus(expectedPid);
        }
    }
    if (found == FillSecure) {
        lastResult = FillSecure;
        goto finish;
    }
    if (found == FillTarget) {
        if (commandMode) {
            lastResult = FillSelection;
            goto finish;
        }
        pendingPid = expectedPid;
        const uintptr_t token = session;
        const NSTimeInterval giveUp = NSProcessInfo.processInfo.systemUptime + 10.0;
        resolveTimer = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
            if (timer != resolveTimer || token != session) return;
            const BOOL expired = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != pendingPid
                || NSProcessInfo.processInfo.systemUptime >= giveUp;
            FillResult result = expired ? FillFocusChanged : adopt_focus(pendingPid);
            if (result == FillTarget) return;
            if (result != FillFocusChanged) lastResult = result;
            stop_resolving();
        }];
        [NSRunLoop.mainRunLoop addTimer:resolveTimer forMode:NSRunLoopCommonModes];
        return FillOK;
    }
    if (commandMode) {
        // 指令模式必須讀到選取文字才有東西可改寫。
        lastResult = FillSelection;
        NSString *selected = string_attribute(target, kAXSelectedTextAttribute);
        NSData *data = [selected dataUsingEncoding:NSUTF8StringEncoding];
        if (!data.length || data.length > SelectionByteLimit) goto finish;
        *text = malloc(data.length);
        if (!*text) goto finish;
        memcpy(*text, data.bytes, data.length);
        *length = data.length;
        commandSelection = selected;
    }
    lastResult = FillOK;
    return FillOK;

finish:
    {
        FillResult result = lastResult;
        clear_target();
        lastResult = result;
        return result;
    }
}

int murmur_capture_target(int command, char **text, size_t *length) {
    if (!NSThread.isMainThread) return command ? FillSelection : FillTarget;
    pid_t expected = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    return capture_target(command, text, length, expected);
}

static FillResult paste_gate(void) {
    if (!AXIsProcessTrusted()) return FillPermission;
    if (!same_focus()) return FillFocusChanged;
    if (is_secret(target)) return FillSecure;
    if (commandMode) {
        // 選取文字明確讀到且不同才拒絕；讀不到不阻止。
        NSString *selected = string_attribute(target, kAXSelectedTextAttribute);
        if (selected && ![selected isEqualToString:commandSelection]) return FillSelection;
    }
    if (!CGPreflightPostEventAccess()) return FillKeyboardPermission;
    // 剪貼簿已被別處更新時，⌘V 會貼出別人的內容。
    if (!stagedResult.ownsBoard) return FillClipboardChanged;
    return FillOK;
}

// 貼上後只讀回提示：欄位值改變且包含貼上的文字就視為已回填，否則維持未確認。
static void confirm_paste(NSString *value, NSString *before) {
    const uintptr_t token = session;
    id element = (__bridge id)target;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL landed = NO;
        for (int attempt = 0; attempt < 15 && !landed; ++attempt) {
            usleep(100000);
            NSString *now = string_attribute((__bridge AXUIElementRef)element, kAXValueAttribute);
            landed = now && ![now isEqualToString:before] && [now containsString:value];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (token == session && pendingCallback) finish(landed ? FillOK : FillUnconfirmed);
        });
    });
}

void murmur_insert(const char *text, size_t length, FillCallback callback, void *context) {
    if (!callback) return;
    if (NSThread.isMainThread && !target && pendingPid) {
        // 錄音期間還沒查到焦點元素：貼上前最後再等一下。
        const pid_t pid = pendingPid;
        const NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 2.0;
        FillResult found = FillTarget;
        while (found == FillTarget && NSProcessInfo.processInfo.systemUptime < deadline) {
            found = adopt_focus(pid);
            if (found == FillTarget) usleep(50000);
        }
        stop_resolving();
        if (found != FillTarget) lastResult = found;
    }
    if (!NSThread.isMainThread || !target || pasted || pendingCallback) {
        callback(context, !NSThread.isMainThread || lastResult == FillOK ? FillTarget : lastResult);
        return;
    }
    NSString *value = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
    FillResult result = value.length ? paste_gate() : FillTarget;
    CGEventRef down = result == FillOK ? CGEventCreateKeyboardEvent(NULL, kVK_ANSI_V, true) : NULL;
    CGEventRef up = result == FillOK ? CGEventCreateKeyboardEvent(NULL, kVK_ANSI_V, false) : NULL;
    if (result == FillOK && (!down || !up)) result = FillTarget;
    if (result != FillOK) {
        if (down) CFRelease(down);
        if (up) CFRelease(up);
        lastResult = result;
        clear_target();
        callback(context, result);
        return;
    }

    CGEventSetFlags(down, kCGEventFlagMaskCommand);
    CGEventSetFlags(up, kCGEventFlagMaskCommand);
    NSString *before = string_attribute(target, kAXValueAttribute);
    pendingCallback = callback;
    pendingContext = context;
    pasted = YES;
    // 只送這一次，之後無論讀回結果如何都不重送。
    MURMUR_POST_PASTE(targetPid, down);
    MURMUR_POST_PASTE(targetPid, up);
    CFRelease(down);
    CFRelease(up);
    confirm_paste(value, before);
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
