#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface ShareDomainConfigViewController : UITableViewController
// 分享导入的 PEM 文件（证书链/私钥按内容识别），导入后打开配置页预填
+ (void)presentFrom:(UIViewController *)host importedPEMFiles:(nullable NSArray<NSURL *> *)files;
@end
NS_ASSUME_NONNULL_END
