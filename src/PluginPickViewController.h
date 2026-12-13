#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 插件库：dylib 导入到 Documents/Plugins 长期保存（支持 .dylib 和 .zip 压缩包导入）。
// 从第一页以浮层打开时是「添加模式」：勾选 = 已在当前 IPA 的插件列表里，
// 点一行就是加入/移出（通过下面三个回调和第一页同步）。
@interface PluginPickViewController : UIViewController

@property (nonatomic, copy, nullable) NSSet<NSString *> *(^namesInUseProvider)(void);
@property (nonatomic, copy, nullable) void (^onToggleName)(NSString *name);
// 导入了带配置的压缩包（LCSign 导出格式）时回调：specs = [{name, method}]，已按包内顺序排好
@property (nonatomic, copy, nullable) void (^onImportSpecs)(NSArray<NSDictionary *> *specs);
// 底部「全选」：把给定的库内插件全部加入当前列表；「清空」：清空当前列表（页内已做确认）
@property (nonatomic, copy, nullable) void (^onSelectAllNames)(NSArray<NSString *> *names);
@property (nonatomic, copy, nullable) void (^onClearAll)(void);

// 系统分享页传入的插件文件（dylib/deb/zip），走和手动导入相同的流程
- (void)importFilesAtURLs:(NSArray<NSURL *> *)urls;

+ (NSString *)pluginsDir;
+ (NSArray<NSString *> *)importedNames;          // 库里已有的 dylib 文件名（排序）
+ (NSString *)defaultMethodForName:(NSString *)name; // LoadControl.dylib → @"main"，其余 → @"lc"
+ (BOOL)isMachOFile:(NSString *)path;            // 文件头魔数校验（导入/签名前的真伪检查）
+ (nullable NSDictionary *)dylibInfoAtPath:(NSString *)path; // 解析 LC_ID_DYLIB：{id（安装名）, version（x.y.z）, versionValue}

@end

NS_ASSUME_NONNULL_END
