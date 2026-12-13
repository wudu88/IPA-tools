#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 「已处理」包的本地存储：Documents/SignedPackages/<id>/<文件名>.ipa + meta.json
// meta 字段：id / fileName / sourceName / certId / certNote / team / signedAt / size / signed（是否已签名）
@interface SignedStore : NSObject

+ (NSArray<NSDictionary *> *)allSigned;
+ (nullable NSDictionary *)addSignedFromPath:(NSString *)path sourceName:(NSString *)sourceName cert:(NSDictionary *)certMeta;
// sourceIPA：签名前的原包路径，用来记录应用的原始 Bundle ID（origBundleId）——
// 源包若本身就是签过的成品（如软件源/平台包），包内 ID 可能与原始 ID 不同，
// 登记时以源包的 ID 为准存下来，列表显示真实 ID 并在不同时附注原始 ID（签名本身从不改 ID）
+ (nullable NSDictionary *)addSignedFromPath:(NSString *)path sourceName:(NSString *)sourceName cert:(NSDictionary *)certMeta sourceIPA:(nullable NSString *)sourceIPA;
// origBundleId：调用方已知的原始 ID（如从「继续编辑」带过来的），非空时直接用它登记，不再检查源包
//（源包若是签过的成品，包内 ID 已被改写，检查出来的也是错的）
+ (nullable NSDictionary *)addSignedFromPath:(NSString *)path sourceName:(NSString *)sourceName cert:(NSDictionary *)certMeta sourceIPA:(nullable NSString *)sourceIPA origBundleId:(nullable NSString *)origBundleId;
// 只处理（改版）未签名的成品登记（signed = NO，列表里标「未签名」）
+ (nullable NSDictionary *)addProcessedFromPath:(NSString *)path sourceName:(NSString *)sourceName;
+ (nullable NSDictionary *)addProcessedFromPath:(NSString *)path sourceName:(NSString *)sourceName origBundleId:(nullable NSString *)origBundleId;
+ (void)deleteSigned:(NSString *)signedId;
+ (NSString *)filePathForSigned:(NSDictionary *)meta;
// 图标文件（icon.png，可能不存在）
+ (NSString *)iconPathForSigned:(NSDictionary *)meta;
// 老记录缺应用信息时：从存着的 IPA 里补读（应用名/包名/版本/插件数/图标）并写回，返回更新后的 meta
+ (NSDictionary *)refreshSigned:(NSDictionary *)meta;

// 只读地检查一个 IPA：返回 {appName, bundleId, version, build, pluginCount, iconData?}，读不到返回 nil
+ (nullable NSDictionary *)inspectIPA:(NSString *)path;

@end

NS_ASSUME_NONNULL_END
