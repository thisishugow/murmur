#import <AppKit/AppKit.h>

// 只保留新結果及擁有權資料，從不讀取剪貼簿原有內容。
@interface MurmurPastePayload : NSObject
- (instancetype)initWithBoard:(NSPasteboard *)board text:(NSString *)text;
- (BOOL)ownsBoard;
@end
