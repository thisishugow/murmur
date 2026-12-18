// 合成 AX 的貼上守衛測試：不碰前景、不碰一般剪貼簿，只替換 AX、前景 App 與鍵盤傳輸。
// 驗證貼上前只看權限、前景 App、焦點欄位與密碼欄位；其餘 AX 讀取失敗或不符一律照貼一次。
// 建置與執行：
//   xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -framework AppKit -framework ApplicationServices \
//     -framework Carbon -framework CoreGraphics -framework AVFoundation -framework Security \
//     paste-guard-fixture.m ../pasteboard.m -o /tmp/murmur-paste-guard && /tmp/murmur-paste-guard
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>

static pid_t fixturePid, otherPid, frontPid;
static BOOL trusted, secureInput, postAllowed, protectedContent, protectedReadFails, landsOnPaste, subroleSecure;
static BOOL valueReadable, rangeReadable, roleReadable, selectedTextMismatch, selectedTextReadable, markersInconsistent;
static BOOL placeholderEqualsValue;
static NSUInteger focusNilReads;
static NSTimeInterval focusAvailableAt;
static AXUIElementRef fieldElement, otherElement;
static AXUIElementRef focusElement;
static NSString *fieldValue, *fieldSelection, *fieldPlaceholder;
static NSPasteboard *fixtureBoard;
static NSUInteger keyDowns, keyUps, otherKeys;
static NSObject *lock;

@interface FixtureApplication : NSObject
@property(nonatomic, readonly) pid_t processIdentifier;
@property(nonatomic, readonly) NSString *localizedName;
@end
@implementation FixtureApplication
- (pid_t)processIdentifier { return frontPid; }
- (NSString *)localizedName { return @"Fixture"; }
@end

@interface FixtureWorkspace : NSObject
+ (instancetype)sharedWorkspace;
@property(nonatomic, readonly) FixtureApplication *frontmostApplication;
- (BOOL)openURL:(NSURL *)url;
@end
@implementation FixtureWorkspace
+ (instancetype)sharedWorkspace { return [self new]; }
- (FixtureApplication *)frontmostApplication { return [FixtureApplication new]; }
- (BOOL)openURL:(NSURL *)url { (void)url; return NO; }
@end

static Boolean fixture_trusted(void) { return trusted; }
static Boolean fixture_secure(void) { return secureInput; }
static Boolean fixture_post_allowed(void) { return postAllowed; }
static AXError fixture_pid(AXUIElementRef element, pid_t *pid) {
    *pid = CFEqual(element, otherElement) ? otherPid : fixturePid;
    return kAXErrorSuccess;
}
static AXError fixture_set(AXUIElementRef element, CFStringRef name, CFTypeRef value) {
    (void)element; (void)name; (void)value;
    return kAXErrorSuccess;
}

static AXError fixture_copy(AXUIElementRef element, CFStringRef name, CFTypeRef *output) {
    *output = NULL;
    if (CFEqual(name, kAXFocusedUIElementAttribute)) {
        if (focusNilReads > 0) { --focusNilReads; return kAXErrorNoValue; }
        if (NSProcessInfo.processInfo.systemUptime < focusAvailableAt || !focusElement) return kAXErrorNoValue;
        *output = CFRetain(focusElement);
        return kAXErrorSuccess;
    }
    if (CFEqual(name, (__bridge CFStringRef)NSAccessibilityContainsProtectedContentAttribute)) {
        if (protectedReadFails) return kAXErrorCannotComplete;
        if (!protectedContent) return kAXErrorNoValue;
        *output = CFRetain(kCFBooleanTrue);
    } else if (CFEqual(name, kAXSubroleAttribute)) {
        if (subroleSecure) *output = CFRetain(kAXSecureTextFieldSubrole);
        else return roleReadable ? kAXErrorNoValue : kAXErrorCannotComplete;
    } else if (CFEqual(name, kAXRoleAttribute)) {
        if (!roleReadable) return kAXErrorCannotComplete;
        *output = CFRetain(kAXGroupRole);
    } else if (CFEqual(name, kAXValueAttribute)) {
        if (!valueReadable || CFEqual(element, otherElement)) return kAXErrorCannotComplete;
        @synchronized(lock) { *output = (__bridge_retained CFStringRef)[fieldValue copy]; }
    } else if (CFEqual(name, kAXSelectedTextRangeAttribute)) {
        if (!rangeReadable) return kAXErrorNoValue;
        CFRange range = CFRangeMake(markersInconsistent ? 9999 : 0, 0);
        *output = AXValueCreate(kAXValueCFRangeType, &range);
    } else if (CFEqual(name, kAXSelectedTextAttribute)) {
        if (!selectedTextReadable) return kAXErrorCannotComplete;
        *output = (__bridge_retained CFStringRef)(selectedTextMismatch ? @"錯" : fieldSelection);
    } else if (CFEqual(name, CFSTR("AXPlaceholderValue")) && placeholderEqualsValue) {
        *output = (__bridge_retained CFStringRef)fieldPlaceholder;
    } else {
        return kAXErrorAttributeUnsupported;
    }
    return kAXErrorSuccess;
}

static void fixture_post(pid_t pid, CGEventRef event);

#define AXIsProcessTrusted fixture_trusted
#define IsSecureEventInputEnabled fixture_secure
#define CGPreflightPostEventAccess fixture_post_allowed
#define AXUIElementGetPid fixture_pid
#define AXUIElementCopyAttributeValue fixture_copy
#define AXUIElementSetAttributeValue fixture_set
#define MURMUR_PASTEBOARD fixtureBoard
#define MURMUR_POST_PASTE fixture_post
#define NSWorkspace FixtureWorkspace
#include "../macos.m"
#undef NSWorkspace

static void fixture_post(pid_t pid, CGEventRef event) {
    if (pid != fixturePid) otherKeys++;
    CGKeyCode key = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
    if (key != kVK_ANSI_V || CGEventGetFlags(event) != kCGEventFlagMaskCommand) otherKeys++;
    if (CGEventGetType(event) == kCGEventKeyUp) { keyUps++; return; }
    keyDowns++;
    if (landsOnPaste) {
        NSString *text = [fixtureBoard stringForType:NSPasteboardTypeString];
        @synchronized(lock) { fieldValue = [fieldValue stringByAppendingString:text]; }
    }
}

static int failures, checks;
static void check(BOOL condition, NSString *name) {
    ++checks;
    if (!condition) { ++failures; printf("FAIL %s\n", name.UTF8String); }
}

static void reset(void) {
    fixturePid = getpid() + 1; otherPid = getpid() + 2; frontPid = fixturePid;
    trusted = YES; secureInput = NO; postAllowed = YES; protectedContent = NO; protectedReadFails = NO;
    landsOnPaste = YES; subroleSecure = NO; valueReadable = YES; rangeReadable = YES; roleReadable = YES;
    selectedTextMismatch = NO; selectedTextReadable = YES; markersInconsistent = NO; placeholderEqualsValue = NO;
    focusNilReads = 0; focusAvailableAt = 0;
    focusElement = fieldElement;
    fieldValue = @"已有的文字"; fieldSelection = @""; fieldPlaceholder = @"輸入訊息…";
    keyDowns = keyUps = otherKeys = 0;
    [fixtureBoard releaseGlobally];
    fixtureBoard = [NSPasteboard pasteboardWithUniqueName];
    murmur_release_target();
}

static void finished(void *context, int result) { *(int *)context = result; }

static void spin(NSTimeInterval seconds) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false);
}

// 回傳插入結果碼；負值表示 4 秒內沒有回呼。
static int run_insert(NSString *text) {
    check(murmur_stage_result(text.UTF8String, strlen(text.UTF8String)), @"stage");
    int result = -1;
    murmur_insert(text.UTF8String, strlen(text.UTF8String), finished, &result);
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 4;
    while (result < 0 && NSProcessInfo.processInfo.systemUptime < deadline) spin(0.05);
    return result;
}

static int capture(int command) {
    char *text = NULL;
    size_t length = 0;
    int status = murmur_capture_target(command, &text, &length);
    murmur_free(text, length);
    return status;
}

// 貼上前讀取失敗或不符：必須恰好貼一次，且不送 Enter 以外的任何鍵。
static void expect_one_paste(NSString *name) {
    int result = run_insert(@"你好，測試");
    check(keyDowns == 1 && keyUps == 1, [name stringByAppendingString:@": exactly one paste"]);
    check(result == 0 || result == FillUnconfirmed, [name stringByAppendingString:@": result confirmed or unconfirmed"]);
    spin(1.8);
    check(keyDowns == 1, [name stringByAppendingString:@": never resent"]);
    check(otherKeys == 0, [name stringByAppendingString:@": only Command-V"]);
}

static void expect_no_paste(NSString *name, int status) {
    int result = run_insert(@"你好，測試");
    check(keyDowns == 0 && keyUps == 0, [name stringByAppendingString:@": zero pastes"]);
    check(result == status, [name stringByAppendingFormat:@": status %d got %d", status, result]);
}

int main(void) {
    @autoreleasepool {
        lock = [NSObject new];
        [NSApplication sharedApplication];
        fieldElement = AXUIElementCreateApplication(getpid() + 1);
        otherElement = AXUIElementCreateApplication(getpid() + 2);
        reset();

        // 全部可讀：貼一次並確認寫入。
        check(capture(0) == FillOK, @"baseline capture");
        check(run_insert(@"你好，測試") == FillOK && keyDowns == 1, @"baseline confirmed once");

        struct { const char *name; void (^arrange)(void); } readFailures[] = {
            {"selection range unreadable", ^{ rangeReadable = NO; }},
            {"value unreadable", ^{ valueReadable = NO; }},
            {"inconsistent multiline coordinates", ^{ markersInconsistent = YES; fieldValue = @"一\n二\n三"; }},
            {"attachment with mismatched range", ^{ markersInconsistent = YES; fieldValue = @"已有\uFFFC後文"; }},
            {"selected text mismatch", ^{ selectedTextMismatch = YES; fieldSelection = @"已"; }},
            {"selected text unreadable", ^{ selectedTextReadable = NO; }},
            {"placeholder equals value and result", ^{ placeholderEqualsValue = YES; fieldValue = @"你好，測試"; fieldPlaceholder = @"你好，測試"; }},
            {"role and subrole unreadable", ^{ roleReadable = NO; }},
            {"protected attribute unreadable", ^{ protectedReadFails = YES; }},
            {"value truncated at 10000 bytes", ^{ fieldValue = [@"" stringByPaddingToLength:3333 withString:@"測" startingAtIndex:0]; }},
            {"value never changes", ^{ landsOnPaste = NO; }},
        };
        for (size_t i = 0; i < sizeof readFailures / sizeof *readFailures; ++i) {
            reset();
            readFailures[i].arrange();
            NSString *name = @(readFailures[i].name);
            check(capture(0) == FillOK, [name stringByAppendingString:@": capture"]);
            expect_one_paste(name);
        }

        // 焦點元素偶爾讀不到：短暫重試後照貼；一直讀不到才拒絕。
        reset();
        check(capture(0) == FillOK, @"transient nil capture");
        focusNilReads = 2;
        expect_one_paste(@"transient focus read failure");
        reset();
        capture(0);
        focusNilReads = 100;
        expect_no_paste(@"focus never readable", FillFocusChanged);

        // 冷啟動：錄音開始時查不到焦點，錄音期間補抓成功。
        reset();
        focusAvailableAt = NSProcessInfo.processInfo.systemUptime + 0.6;
        check(capture(0) == FillOK, @"cold start capture returns immediately");
        spin(1.0);
        expect_one_paste(@"cold start resolved while recording");
        reset();
        focusAvailableAt = NSProcessInfo.processInfo.systemUptime + 0.6;
        capture(0);
        expect_one_paste(@"cold start resolved at paste time");
        reset();
        focusElement = NULL;
        capture(0);
        expect_no_paste(@"cold start never resolved", FillTarget);

        // 換 App、換焦點、密碼欄位：零次。
        reset(); capture(0); frontPid = otherPid;
        expect_no_paste(@"app switched", FillFocusChanged);
        reset(); capture(0); focusElement = otherElement;
        expect_no_paste(@"focus moved to another field", FillFocusChanged);
        reset(); capture(0); focusElement = NULL; focusNilReads = 0;
        expect_no_paste(@"focus lost", FillFocusChanged);
        reset(); protectedContent = YES;
        check(capture(0) == FillSecure, @"protected field capture");
        expect_no_paste(@"protected content field", FillSecure);
        reset(); subroleSecure = YES;
        check(capture(0) == FillSecure, @"secure subrole capture");
        expect_no_paste(@"secure text subrole", FillSecure);
        reset(); secureInput = YES;
        check(capture(0) == FillSecure, @"secure event input capture");
        expect_no_paste(@"secure event input", FillSecure);
        reset(); capture(0); secureInput = YES;
        expect_no_paste(@"secure input after capture", FillSecure);
        reset(); capture(0); protectedContent = YES;
        expect_no_paste(@"field became protected after capture", FillSecure);

        // 其他前置條件：權限、鍵盤傳送、剪貼簿被取代。
        reset(); capture(0); trusted = NO;
        expect_no_paste(@"Accessibility revoked", FillPermission);
        reset(); capture(0); postAllowed = NO;
        expect_no_paste(@"PostEvent denied", FillKeyboardPermission);
        reset(); capture(0);
        check(murmur_stage_result("結果", strlen("結果")), @"stage before clipboard replaced");
        [fixtureBoard clearContents]; [fixtureBoard setString:@"別處複製" forType:NSPasteboardTypeString];
        int replaced = -1;
        murmur_insert("結果", strlen("結果"), finished, &replaced);
        check(replaced == FillClipboardChanged && keyDowns == 0, @"clipboard replaced: zero pastes");

        // 同一目標只貼一次：重複呼叫不再貼上。
        reset(); capture(0);
        check(run_insert(@"第一次") == FillOK && keyDowns == 1, @"first insert");
        int second = -1;
        murmur_insert("第二次", strlen("第二次"), finished, &second);
        check(second >= 0 && keyDowns == 1, @"second insert refused");

        // 取消（釋放目標）時回呼只完成一次且不貼上。
        reset(); capture(0);
        landsOnPaste = NO;
        int cancelled = -1;
        check(murmur_stage_result("取消", strlen("取消")), @"stage cancel");
        murmur_insert("取消", strlen("取消"), finished, &cancelled);
        murmur_release_target();
        check(cancelled == FillUnconfirmed && keyDowns == 1, @"release completes callback once");
        spin(1.8);
        check(keyDowns == 1, @"no resend after release");

        // 指令模式：選取內容變了才拒絕；讀不到不阻止；沒有選取文字無法開始。
        reset(); fieldSelection = @"原選取";
        check(capture(1) == FillOK, @"command capture");
        selectedTextMismatch = YES;
        expect_no_paste(@"command selection changed", FillSelection);
        reset(); fieldSelection = @"原選取";
        capture(1); selectedTextReadable = NO;
        expect_one_paste(@"command selection unreadable");
        reset(); fieldSelection = @"";
        check(capture(1) == FillSelection, @"command without selection refused");

        printf("%d checks, %d failures\n", checks, failures);
        return failures ? 1 : 0;
    }
}
