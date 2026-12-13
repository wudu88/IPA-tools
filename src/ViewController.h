#import <UIKit/UIKit.h>

@interface ViewController : UIViewController

// 分享导入进行中标记：启动清理（删临时区/IPACache）在后台跑，
// 冷启动从分享打开时若不拦住，会把刚复制进来的分享文件/解包目录删掉，
// 表现为能选到 IPA工具、跳转过来却不导入。置位后本次启动跳过清理。
+ (void)setShareImportActive:(BOOL)active;
+ (BOOL)shareImportActive;

// 从一个文件 URL 载入 IPA（已签名页的 + 选完文件后切回第一页继续操作，走的就是这个入口）
- (void)loadIPAFromURL:(NSURL *)url;

// origBundleId：这个包的原始 Bundle ID（「继续编辑」已处理条目时带过来）。载入的包若是签过的
// 成品，包内 ID 可能与原始 ID 不同；这个值用于首页卡片显示原始 ID、登记新条目时记录原始 ID。
// 签名本身不动 ID。不带（普通选文件）传 nil 即可
- (void)loadIPAFromURL:(NSURL *)url origBundleId:(nullable NSString *)origBundleId;

// 系统分享页传入的插件文件（dylib/deb/zip）：打开插件页并导入，回调与手动添加一致
- (void)importPluginFilesAtURLs:(NSArray<NSURL *> *)urls;

@end
