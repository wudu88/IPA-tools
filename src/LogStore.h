#import <Foundation/Foundation.h>

extern NSString *const LogStoreDidChangeNotification;

// 全 app 共用的日志缓冲：首页日志框显示它，清屏/导出也作用于它。
// 各模块的关键事件（签名、安装、分发、软件源、证书）都往这里记，导出后可供分析。
@interface LogStore : NSObject
+ (void)append:(NSString *)line;
+ (NSString *)fullText;
+ (NSUInteger)lineCount;
+ (void)clear;
@end
