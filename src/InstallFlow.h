#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 安装入口的界面流程（本机安装带进度 / 其他设备分发页），供修改页和已处理页共用。
// item 是 SignedStore 的包记录（必须是已签名的）。
@interface InstallFlow : NSObject

// 本机安装：先自检信任，没信任就引导装描述文件；就绪后拉起系统安装并显示下载进度
+ (void)installLocalFrom:(UIViewController *)host item:(NSDictionary *)item;

// 其他设备安装：打开分发面板（二维码 + 链接），对方设备扫码走落地页 → 分发页安装
+ (void)distributeFrom:(UIViewController *)host item:(nullable NSDictionary *)item;

// 批量分发（一批刚签好的包）：分发页只列这一批，对方设备各选自己证书的那一个。
// items 为空 = 分发全部已签名应用
+ (void)distributeFrom:(UIViewController *)host items:(NSArray<NSDictionary *> *)items;

@end

@interface InstallFlow (SignInstall)
// 签名安装：默认本机证书签名后直接本机安装；没有本机证书弹选证书
+ (void)signAndInstallFrom:(UIViewController *)host path:(NSString *)path sourceName:(NSString *)sourceName;
@end

NS_ASSUME_NONNULL_END
