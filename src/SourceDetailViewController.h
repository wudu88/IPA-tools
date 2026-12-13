#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 单个软件源的浏览页：按应用分组的列表（多版本折叠）+ 源内搜索
@interface SourceDetailViewController : UIViewController
- (instancetype)initWithSource:(NSDictionary *)meta;
@end

NS_ASSUME_NONNULL_END
