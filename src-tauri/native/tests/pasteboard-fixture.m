#import "../pasteboard.h"

static void require(BOOL condition, const char *message) {
    if (condition) return;
    fprintf(stderr, "%s\n", message);
    exit(1);
}

int main(void) {
    @autoreleasepool {
        NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
        [board setString:@"舊合成資料" forType:NSPasteboardTypeString];
        MurmurPastePayload *payload = [[MurmurPastePayload alloc] initWithBoard:board text:@"合成回填🙂"];
        require(payload.ownsBoard, "Synthetic result did not take ownership.");
        __block BOOL readResult = NO;
        [NSTimer scheduledTimerWithTimeInterval:0.35 repeats:NO block:^(NSTimer *timer) {
            (void)timer;
            readResult = [[board stringForType:NSPasteboardTypeString] isEqualToString:@"合成回填🙂"];
            CFRunLoopStop(CFRunLoopGetCurrent());
        }];
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1.0, false);
        require(readResult, "Delayed consumer did not get the result.");

        NSInteger count = board.changeCount;
        payload = nil;
        require([[board stringForType:NSPasteboardTypeString] isEqualToString:@"合成回填🙂"] && board.changeCount == count,
            "Ending the paste transaction changed the clipboard.");

        payload = [[MurmurPastePayload alloc] initWithBoard:board text:@"等待貼上"];
        [board clearContents];
        [board setString:@"另一個程式的新資料" forType:NSPasteboardTypeString];
        require(!payload.ownsBoard, "Ownership survived a new copy.");
        payload = nil;
        require([[board stringForType:NSPasteboardTypeString] isEqualToString:@"另一個程式的新資料"], "A newer copy was overwritten.");
        [board releaseGlobally];
        puts("Named clipboard: committed result, delayed read, and newer copy passed.");
    }
}
