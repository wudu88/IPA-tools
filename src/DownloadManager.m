#import "DownloadManager.h"
#import "LogStore.h"

@interface DownloadManager () <NSURLSessionDownloadDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary *> *tasks; // key -> {task, progress, completion, fraction, finished}
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSData *> *resumeStore;
@end

@implementation DownloadManager

+ (instancetype)shared {
    static DownloadManager *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[DownloadManager alloc] init]; });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _tasks = [NSMutableDictionary dictionary];
        _resumeStore = [NSMutableDictionary dictionary];
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 120;
        _session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:nil];
    }
    return self;
}

+ (NSString *)downloadsDir {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [[caches stringByAppendingPathComponent:@"IPACache"] stringByAppendingPathComponent:@"downloads"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (NSString *)destinationPathForKey:(NSString *)key {
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < key.length; i++) {
        unichar c = [key characterAtIndex:i];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_')
            [safe appendFormat:@"%C", c];
        else
            [safe appendString:@"_"];
    }
    return [[self downloadsDir] stringByAppendingPathComponent:[safe stringByAppendingString:@".ipa"]];
}

- (BOOL)isDownloading:(NSString *)key { return self.tasks[key] != nil; }

- (double)progressForKey:(NSString *)key {
    NSDictionary *info = self.tasks[key];
    return info ? [info[@"fraction"] doubleValue] : -1;
}

- (void)startDownloadForKey:(NSString *)key
                        url:(NSString *)url
                   progress:(void (^)(double, int64_t, int64_t))progress
                 completion:(void (^)(NSString *, NSError *))completion {
    if (self.tasks[key]) return; // 已在下载，忽略重复启动
    NSURLSessionDownloadTask *task;
    NSData *resume = self.resumeStore[key];
    if (resume.length) {
        task = [self.session downloadTaskWithResumeData:resume];
    } else {
        NSURL *u = [NSURL URLWithString:url];
        if (!u) {
            completion(nil, [NSError errorWithDomain:@"DownloadManager" code:-1
                                             userInfo:@{NSLocalizedDescriptionKey: @"下载地址无效"}]);
            return;
        }
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
        req.timeoutInterval = 120;
        [req setValue:@"IPA Tools" forHTTPHeaderField:@"User-Agent"];
        task = [self.session downloadTaskWithRequest:req];
    }
    self.tasks[key] = [@{@"task": task,
                         @"progress": progress ?: ^(double f, int64_t w, int64_t t) {},
                         @"completion": completion,
                         @"fraction": @0,
                         @"finished": @NO} mutableCopy];
    [task resume];
}

- (void)cancelDownloadForKey:(NSString *)key {
    NSMutableDictionary *info = self.tasks[key];
    if (!info) return;
    info[@"cancelled"] = @YES;
    NSURLSessionDownloadTask *task = info[@"task"];
    [task cancelByProducingResumeData:^(NSData *resumeData) {
        if (resumeData) self.resumeStore[key] = resumeData;
    }];
}

// 完成回调只走一次（取消时 didCompleteWithError 与 cancel 流程可能交叠）
- (void)finishKey:(NSString *)key filePath:(NSString *)path error:(NSError *)error {
    NSMutableDictionary *info = self.tasks[key];
    if (!info || [info[@"finished"] boolValue]) return;
    info[@"finished"] = @YES;
    void (^completion)(NSString *, NSError *) = info[@"completion"];
    [self.tasks removeObjectForKey:key];
    dispatch_async(dispatch_get_main_queue(), ^{ completion(path, error); });
}

#pragma mark NSURLSessionDownloadDelegate

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask
    didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)totalWritten totalBytesExpectedToWrite:(int64_t)totalExpected {
    for (NSString *key in self.tasks) {
        NSMutableDictionary *info = self.tasks[key];
        if (info[@"task"] != downloadTask) continue;
        double frac = totalExpected > 0 ? (double)totalWritten / (double)totalExpected : 0;
        info[@"fraction"] = @(frac);
        void (^progress)(double, int64_t, int64_t) = info[@"progress"];
        dispatch_async(dispatch_get_main_queue(), ^{ progress(frac, totalWritten, totalExpected); });
        break;
    }
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask
    didFinishDownloadingToURL:(NSURL *)location {
    NSString *key = nil;
    for (NSString *k in self.tasks) if (self.tasks[k][@"task"] == downloadTask) { key = k; break; }
    if (!key) return;
    NSInteger code = [(NSHTTPURLResponse *)downloadTask.response statusCode];
    if (code != 200) {
        [self finishKey:key filePath:nil error:[NSError errorWithDomain:@"DownloadManager" code:code
            userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"服务器返回 %ld", (long)code]}]];
        return;
    }
    NSString *dest = [DownloadManager destinationPathForKey:key];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:dest error:nil];
    NSError *mvErr = nil;
    if ([fm moveItemAtURL:location toURL:[NSURL fileURLWithPath:dest] error:&mvErr]) {
        [self.resumeStore removeObjectForKey:key];
        [LogStore append:[NSString stringWithFormat:@"软件源下载完成：%@", dest.lastPathComponent]];
        [self finishKey:key filePath:dest error:nil];
    } else {
        [self finishKey:key filePath:nil error:mvErr];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (!error) return; // 成功已在 didFinish 里处理
    NSString *key = nil;
    for (NSString *k in self.tasks) if (self.tasks[k][@"task"] == task) { key = k; break; }
    if (!key) return;
    NSData *resume = error.userInfo[NSURLSessionDownloadTaskResumeData];
    if (resume) self.resumeStore[key] = resume;
    BOOL cancelled = [self.tasks[key][@"cancelled"] boolValue];
    if (cancelled) {
        [self finishKey:key filePath:nil error:[NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError
            userInfo:@{NSLocalizedDescriptionKey: @"已取消"}]];
    } else {
        [LogStore append:[NSString stringWithFormat:@"软件源下载失败：%@", error.localizedDescription]];
        [self finishKey:key filePath:nil error:error];
    }
}

@end
