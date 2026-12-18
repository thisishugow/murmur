// 實機測試用：以行指令驅動正式 macos.m 的擷取與貼上，不覆寫任何系統呼叫。
// 啟動時把一般剪貼簿的所有項目存在記憶體，結束時還原；內容不輸出。
#import <AppKit/AppKit.h>
#include "../macos.m"

static NSArray<NSDictionary<NSString *, NSData *> *> *savedBoard;
static NSArray *signalSources;

static void save_board(void) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSPasteboardItem *item in NSPasteboard.generalPasteboard.pasteboardItems) {
        NSMutableDictionary *types = [NSMutableDictionary dictionary];
        for (NSPasteboardType type in item.types) {
            NSData *data = [item dataForType:type];
            if (data) types[type] = data;
        }
        [items addObject:types];
    }
    savedBoard = items;
}

static void restore_board(void) {
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary<NSString *, NSData *> *types in savedBoard) {
        NSPasteboardItem *item = [NSPasteboardItem new];
        [types enumerateKeysAndObjectsUsingBlock:^(NSString *type, NSData *data, BOOL *stop) {
            (void)stop;
            [item setData:data forType:type];
        }];
        [items addObject:item];
    }
    if (items.count) [board writeObjects:items];
}

static void insert_done(void *context, int result) {
    (void)context;
    printf("insert %d\n", result);
    fflush(stdout);
}

static NSString *from_hex(NSString *hex) {
    NSMutableData *data = [NSMutableData data];
    for (NSUInteger i = 0; i + 1 < hex.length; i += 2) {
        unsigned value = 0;
        sscanf([hex substringWithRange:NSMakeRange(i, 2)].UTF8String, "%2x", &value);
        uint8_t byte = (uint8_t)value;
        [data appendBytes:&byte length:1];
    }
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static void handle(NSString *line) {
    NSArray<NSString *> *parts = [line componentsSeparatedByString:@" "];
    NSString *command = parts.firstObject;
    if ([command isEqualToString:@"capture"]) {
        char *text = NULL;
        size_t length = 0;
        int status = murmur_capture_target(parts.count > 1 && [parts[1] isEqualToString:@"1"], &text, &length);
        murmur_free(text, length);
        printf("capture %d\n", status);
    } else if ([command isEqualToString:@"insert"]) {
        NSString *text = parts.count > 1 ? from_hex(parts[1]) : @"";
        const char *utf8 = text.UTF8String;
        if (!murmur_stage_result(utf8, strlen(utf8))) {
            puts("insert stage-failed");
        } else {
            murmur_insert(utf8, strlen(utf8), insert_done, NULL);
            return;
        }
    } else if ([command isEqualToString:@"copy"]) {
        // 模擬錄音期間使用者另外複製了內容。
        printf("copy %d\n", murmur_copy("OTHER", 5));
    } else if ([command isEqualToString:@"release"]) {
        murmur_release_target();
        puts("release");
    } else if ([command isEqualToString:@"front"]) {
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        printf("front %d %s\n", front.processIdentifier, front.localizedName.UTF8String);
    } else if ([command isEqualToString:@"focus"]) {
        // 回報目前焦點是否仍是已擷取的欄位，供診斷元素比對的穩定度。
        printf("focus same=%d target=%d\n", target ? same_focus() : -1, target != NULL);
    } else if ([command isEqualToString:@"dump"]) {
        AXUIElementRef element = focused();
        pid_t pid = 0;
        if (element) AXUIElementGetPid(element, &pid);
        // 只輸出 pid 與角色，不讀欄位內容。
        printf("dump element=%d pid=%d role=%s\n", element != NULL, pid,
            [string_attribute(element, kAXRoleAttribute) UTF8String] ?: "-");
        if (element) CFRelease(element);
    } else if ([command isEqualToString:@"quit"]) {
        murmur_release_target();
        restore_board();
        puts("quit");
        fflush(stdout);
        exit(0);
    }
    fflush(stdout);
}

int main(void) {
    @autoreleasepool {
        if (!AXIsProcessTrusted()) {
            fputs("no Accessibility grant\n", stderr);
            return 77;
        }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        save_board();
        // 被中止時也要還原剪貼簿。
        const int signals[] = {SIGTERM, SIGINT, SIGHUP};
        for (size_t i = 0; i < 3; ++i) {
            const int signalNumber = signals[i];
            signal(signalNumber, SIG_IGN);
            dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, signalNumber, 0, dispatch_get_main_queue());
            dispatch_source_set_event_handler(source, ^{ handle(@"quit"); });
            dispatch_resume(source);
            signalSources = [(signalSources ?: @[]) arrayByAddingObject:(id)source];
        }
        puts("ready");
        fflush(stdout);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            char buffer[65536];
            while (fgets(buffer, sizeof buffer, stdin)) {
                NSString *line = [[NSString stringWithUTF8String:buffer] stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
                dispatch_async(dispatch_get_main_queue(), ^{ handle(line); });
            }
            dispatch_async(dispatch_get_main_queue(), ^{ handle(@"quit"); });
        });
        [NSApp run];
    }
    return 0;
}
