#import <UIKit/UIKit.h>

@interface CertViewController : UIViewController
// 系统分享页传入的证书文件（p12/pfx、mobileprovision、含两者的 zip），走和手动导入相同的流程
- (void)importFilesAtURLs:(NSArray<NSURL *> *)urls;
@end
