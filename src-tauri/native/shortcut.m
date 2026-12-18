#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#include <stdint.h>

// 只監聽 Murmur 視窗的按鍵事件。關閉監聽前，Quartz 僅查詢已按過的按鍵是否放開。
enum {
    CaptureKeyDown = 1,
    CaptureKeyUp,
    CaptureModifiers,
    CaptureBlurred,
    CaptureReleasePoll,
};
enum {
    CaptureControl = 1 << 0,
    CaptureOption  = 1 << 1,
    CaptureShift   = 1 << 2,
    CaptureCommand = 1 << 3,
};

typedef void (*CaptureCallback)(uint8_t kind, uint16_t key, uint8_t mods, uint8_t repeated);
static CaptureCallback callback;
static __weak NSWindow *captureWindow;
static id keyMonitor;
static id windowObserver;
static id appObserver;
static NSTimer *releaseTimer;
static Class captureWindowClass;
static IMP originalSendEvent;

static uint8_t modifiers(NSEventModifierFlags flags) {
    uint8_t bits = 0;
    if (flags & NSEventModifierFlagControl) bits |= CaptureControl;
    if (flags & NSEventModifierFlagOption) bits |= CaptureOption;
    if (flags & NSEventModifierFlagShift) bits |= CaptureShift;
    if (flags & NSEventModifierFlagCommand) bits |= CaptureCommand;
    return bits;
}

uint8_t murmur_shortcut_modifiers(void) {
    if (!NSThread.isMainThread) return 0;
    return modifiers(NSEvent.modifierFlags);
}

static void capture_window_send_event(NSWindow *window, SEL selector, NSEvent *event) {
    // Tao 將仍帶 Command 的 keyUp 直接送到 key window，繞過 AppKit 的本機監聽。
    if (NSThread.isMainThread && callback && window == captureWindow
        && event.type == NSEventTypeKeyUp && (event.modifierFlags & NSEventModifierFlagCommand)) {
        callback(CaptureKeyUp, event.keyCode, modifiers(event.modifierFlags), 0);
        return;
    }
    ((void (*)(NSWindow *, SEL, NSEvent *))originalSendEvent)(window, selector, event);
}

static BOOL observe_window_key_up(NSWindow *window) {
    Class windowClass = object_getClass(window);
    Method method = class_getInstanceMethod(windowClass, @selector(sendEvent:));
    if (!method) return NO;
    originalSendEvent = method_getImplementation(method);
    captureWindowClass = windowClass;
    class_replaceMethod(windowClass, @selector(sendEvent:), (IMP)capture_window_send_event, method_getTypeEncoding(method));
    return YES;
}

void murmur_shortcut_capture_stop(void) {
    if (!NSThread.isMainThread) return;
    callback = NULL;
    [releaseTimer invalidate];
    releaseTimer = nil;
    if (captureWindowClass) {
        Method method = class_getInstanceMethod(captureWindowClass, @selector(sendEvent:));
        class_replaceMethod(captureWindowClass, @selector(sendEvent:), originalSendEvent, method_getTypeEncoding(method));
        captureWindowClass = Nil;
    }
    if (keyMonitor) [NSEvent removeMonitor:keyMonitor];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    if (windowObserver) [center removeObserver:windowObserver];
    if (appObserver) [center removeObserver:appObserver];
    keyMonitor = nil;
    windowObserver = nil;
    appObserver = nil;
    captureWindow = nil;
}

int murmur_shortcut_capture_start(void *windowPointer, CaptureCallback handler) {
    if (!NSThread.isMainThread || callback || !windowPointer || !handler) return 1;
    NSWindow *window = (__bridge NSWindow *)windowPointer;
    if (!NSApp.isActive || !window.isVisible || !window.isKeyWindow) return 1;
    captureWindow = window;

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    void (^lostFocus)(NSNotification *) = ^(NSNotification *notification) {
        (void)notification;
        if (NSThread.isMainThread && callback) callback(CaptureBlurred, 0, 0, 0);
    };
    windowObserver = [center addObserverForName:NSWindowDidResignKeyNotification
        object:window queue:nil usingBlock:lostFocus];
    appObserver = [center addObserverForName:NSApplicationDidResignActiveNotification
        object:NSApp queue:nil usingBlock:lostFocus];

    keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:
        NSEventMaskKeyDown | NSEventMaskKeyUp | NSEventMaskFlagsChanged
        handler:^NSEvent *(NSEvent *event) {
            if (!NSThread.isMainThread || !callback) return event;
            NSWindow *current = captureWindow;
            if (!NSApp.isActive || !current.isKeyWindow || (event.window && event.window != current)) {
                callback(CaptureBlurred, 0, 0, 0);
                return nil;
            }
            uint8_t flags = modifiers(event.modifierFlags);
            switch (event.type) {
                case NSEventTypeKeyDown:
                    callback(CaptureKeyDown, event.keyCode, flags, event.isARepeat);
                    break;
                case NSEventTypeKeyUp:
                    callback(CaptureKeyUp, event.keyCode, flags, 0);
                    break;
                case NSEventTypeFlagsChanged:
                    callback(CaptureModifiers, 0, flags, 0);
                    break;
                default:
                    return event;
            }
            return nil;
        }];

    if (!windowObserver || !appObserver || !keyMonitor || !observe_window_key_up(window)) {
        murmur_shortcut_capture_stop();
        return 1;
    }
    callback = handler;
    return 0;
}

void murmur_shortcut_poll_release(uint8_t enabled) {
    if (!NSThread.isMainThread) return;
    if (!enabled) {
        [releaseTimer invalidate];
        releaseTimer = nil;
        return;
    }
    if (!callback || releaseTimer) return;
    releaseTimer = [NSTimer timerWithTimeInterval:0.03 repeats:YES block:^(NSTimer *timer) {
        if (timer != releaseTimer || !callback) return;
        if (!NSApp.isActive || !captureWindow.isKeyWindow) {
            callback(CaptureBlurred, 0, 0, 0);
        }
        if (callback) {
            CGEventFlags flags = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
            callback(CaptureReleasePoll, 0, modifiers((NSEventModifierFlags)flags), 0);
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:releaseTimer forMode:NSRunLoopCommonModes];
}

uint8_t murmur_shortcut_key_down(uint16_t key) {
    if (!NSThread.isMainThread) return 1;
    return CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState, key);
}
