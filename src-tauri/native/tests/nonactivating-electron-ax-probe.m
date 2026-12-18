// 僅檢查直接父程序的隔離 Electron AX 中繼資料。
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>

static NSPasteboard *forbidden_board(void) { abort(); }
static void forbidden_post(pid_t pid, CGEventRef event) { (void)pid; (void)event; abort(); }
#define MURMUR_PASTEBOARD forbidden_board()
#define MURMUR_POST_PASTE forbidden_post
#include "../macos.m"

static void discard_notice(AXObserverRef observer, AXUIElementRef element, CFStringRef notice, void *context) {
    (void)observer;
    (void)element;
    (void)notice;
    (void)context;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        pid_t pid = argc == 2 ? (pid_t)strtol(argv[1], NULL, 10) : 0;
        NSRunningApplication *parent = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (pid <= 0 || pid != getppid() || ![parent.bundleIdentifier isEqualToString:@"com.github.Electron"]
            || NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid) return 1;

        char *selected = NULL;
        size_t length = 0;
        BOOL trusted = AXIsProcessTrusted();
        FillResult result = capture_target(0, &selected, &length, UINT16_MAX, 0, pid);
        if (selected || length != 0 || target || result != (trusted ? FillTarget : FillPermission)) return 1;
        if (!trusted) {
            printf("native-trusted=0 capture=%d\n", result);
            return 0;
        }

        AXUIElementRef app = AXUIElementCreateApplication(pid);
        AXUIElementSetMessagingTimeout(app, 0.15f);
        AXUIElementRef window = (AXUIElementRef)attribute(app, kAXFocusedWindowAttribute, AXUIElementGetTypeID());
        AXUIElementRef field = (AXUIElementRef)attribute(app, kAXFocusedUIElementAttribute, AXUIElementGetTypeID());
        pid_t owner = 0;
        BOOL ownedField = field && AXUIElementGetPid(field, &owner) == kAXErrorSuccess && owner == pid;
        AXUIElementRef editable = ownedField ? (AXUIElementRef)attribute(field, CFSTR("AXEditableAncestor"), AXUIElementGetTypeID()) : NULL;
        AXObserverRef observer = NULL;
        AXError created = AXObserverCreate(pid, discard_notice, &observer);
        AXError focusNotice = observer ? AXObserverAddNotification(observer, app, kAXFocusedUIElementChangedNotification, NULL) : created;
        AXError windowNotice = observer ? AXObserverAddNotification(observer, app, kAXFocusedWindowChangedNotification, NULL) : created;
        printf("native-trusted=1 capture=%d window=%d owned-field=%d editable-root=%d focus-notice=%d window-notice=%d\n",
            result, window != NULL, ownedField, editable && CFEqual(editable, field), focusNotice, windowNotice);
        if (observer) CFRelease(observer);
        if (editable) CFRelease(editable);
        if (field) CFRelease(field);
        if (window) CFRelease(window);
        CFRelease(app);
        return 0;
    }
}
