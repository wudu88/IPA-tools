#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 软件源（AltStore 格式订阅源）的本地存储与同步：
// Documents/Sources/<id>/ 下放 meta.json（源信息）+ source.json（原始 JSON）+ index.plist（精简索引）。
// 精简索引只留列表/搜索/下载需要的字段（名称、包名、版本、日期、大小、图标、下载地址、锁定、蓝奏云标记），
// 不含长描述文本——大源（两万多个应用）也扛得住，界面全部数据都从索引出，不重复解析原始 JSON。
// 索引条目字段：n 名称 / b 包名 / v 版本 / d 日期字符串 / ts 日期时间戳 / s 大小 / i 图标 / u 下载地址 / t 副标题 / l 锁定(0/1) / z 蓝奏云(0/1)
@interface SourceStore : NSObject

+ (NSArray<NSDictionary *> *)allSources;
+ (nullable NSDictionary *)sourceWithId:(NSString *)sourceId;
+ (NSDictionary *)addSourceWithURL:(NSString *)url;
+ (void)deleteSource:(NSString *)sourceId;
+ (void)saveMeta:(NSDictionary *)meta;

// 同步一个源：下载 JSON → 解析 → 落盘原始 JSON + 精简索引 → 更新 meta（名称/图标/计数/同步时间）。回调在主线程
+ (void)syncSource:(NSDictionary *)meta completion:(void (^)(BOOL ok, NSString *_Nullable error))done;

// 某源的精简索引（没同步过返回空数组）；结果在内存里缓存
+ (NSArray<NSDictionary *> *)indexEntriesForSource:(NSString *)sourceId;

// 把索引条目按包名分组：[{bid, name, icon, sub, latestTs, versions:[条目按时间倒序]}]，组按 latestTs 倒序
+ (NSArray<NSDictionary *> *)groupedAppsForEntries:(NSArray<NSDictionary *> *)entries;

// 某源分组（内存缓存，同步/删除时失效）：二次打开详情秒显
+ (NSArray<NSDictionary *> *)groupedAppsForSource:(NSString *)sourceId;

@end

// 远程图标加载（内存缓存 + 占位回调），列表里共用
@interface SourceIconLoader : NSObject
+ (void)loadIcon:(NSString *)url completion:(void (^)(UIImage *_Nullable img))done;
@end

NS_ASSUME_NONNULL_END
