#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 一个应用的详情页：应用信息 + 版本列表，逐版本下载（带进度/续传），
// 下完可选「立即处理」（载入修改页）或「存入已处理」
@interface SourceAppViewController : UIViewController
- (instancetype)initWithSource:(NSDictionary *)meta group:(NSDictionary *)group;
@end

NS_ASSUME_NONNULL_END
