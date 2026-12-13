#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// IPA 下载管理：NSURLSession 下载任务，带进度、断点续传（失败/取消保留 resumeData，下次接着下）。
// 文件落在 Library/Caches/IPACache/downloads/<key 清洗后>.ipa；同一 key 下完后文件一直保留，直到缓存被清。
// 回调都在主线程。key 由调用方定（源 id|包名|版本），保证同一版本唯一。
@interface DownloadManager : NSObject

+ (instancetype)shared;

- (void)startDownloadForKey:(NSString *)key
                        url:(NSString *)url
                   progress:(nullable void (^)(double fraction, int64_t written, int64_t total))progress
                 completion:(void (^)(NSString *_Nullable filePath, NSError *_Nullable error))completion;

- (void)cancelDownloadForKey:(NSString *)key;
- (BOOL)isDownloading:(NSString *)key;
- (double)progressForKey:(NSString *)key; // 没有任务返回 -1

// 某 key 下载完成后的文件路径（不管在不在下载都按规则算；文件在不在由调用方查）
+ (NSString *)destinationPathForKey:(NSString *)key;

@end

NS_ASSUME_NONNULL_END
