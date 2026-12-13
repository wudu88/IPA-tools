#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 批量签名：一份 IPA × 多套证书（× 插件方案），逐套签，成品登记进已签名列表。
// 在后台队列执行；log 回调逐行给进度（已切回主队列），completion 在主队列回调。
// pluginPlan 键（都是 NSString 数组）：
//   inject（走主程序的外部 dylib 路径）/ frameworks（走 LoadControl 的外部 dylib 路径）
//   toRoot / toFrameworks / remove（包内 dylib 文件名）/ strip（主程序加载命令精确名）
@interface SignRunner : NSObject

+ (void)signIPAAtPath:(NSString *)ipaPath
           sourceName:(NSString *)sourceName
              certIds:(NSArray<NSString *> *)certIds
           pluginPlan:(NSDictionary *)plan
                  log:(void (^)(NSString *line))log
           completion:(void (^)(NSInteger okCount, NSInteger total, NSArray<NSDictionary *> *metas))completion;

// origBundleId：源包的原始 Bundle ID（从「继续编辑」带过来时才有），仅用于登记新条目时
// 记录原始 ID（列表里「原始 xxx」的来源）。签名本身从不改应用 ID——与其他签名工具一致，
// 描述文件的授权原样签入；ID 只有在修改流程里被手动编辑时才变
+ (void)signIPAAtPath:(NSString *)ipaPath
           sourceName:(NSString *)sourceName
              certIds:(NSArray<NSString *> *)certIds
           pluginPlan:(NSDictionary *)plan
         origBundleId:(nullable NSString *)origBundleId
                  log:(void (^)(NSString *line))log
           completion:(void (^)(NSInteger okCount, NSInteger total, NSArray<NSDictionary *> *metas))completion;

@end

NS_ASSUME_NONNULL_END
