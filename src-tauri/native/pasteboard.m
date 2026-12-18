#import "pasteboard.h"

@implementation MurmurPastePayload {
    NSPasteboard *_board;
    NSPasteboardType _ownerType;
    NSInteger _ownedCount;
}

- (instancetype)initWithBoard:(NSPasteboard *)board text:(NSString *)text {
    if (!board || !text.length || !NSThread.isMainThread || !(self = [super init])) return nil;
    _board = board;
    _ownerType = [@"com.colosscious.murmur.paste." stringByAppendingString:NSUUID.UUID.UUIDString];
    NSPasteboardItem *item = [NSPasteboardItem new];
    // 寫入實值，讓手動貼上不依賴 Murmur 繼續執行。
    if (![item setString:text forType:NSPasteboardTypeString]
        || ![item setData:NSData.data forType:_ownerType]) return nil;
    NSInteger count = [board prepareForNewContentsWithOptions:NSPasteboardContentsCurrentHostOnly];
    if (board.changeCount != count || ![board writeObjects:@[item]]) return nil;
    _ownedCount = board.changeCount;
    return self.ownsBoard ? self : nil;
}

- (BOOL)ownsBoard {
    return _board.changeCount == _ownedCount && [_board availableTypeFromArray:@[_ownerType]] != nil
        && _board.changeCount == _ownedCount;
}
@end
