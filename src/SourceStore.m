#import "SourceStore.h"
#import "LogStore.h"

static NSString *SourcesRoot(void) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *root = [docs stringByAppendingPathComponent:@"Sources"];
    [[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
    return root;
}

static NSString *DirFor(NSString *sourceId) {
    NSString *dir = [SourcesRoot() stringByAppendingPathComponent:sourceId];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static NSString *Str(id v) { return [v isKindOfClass:[NSString class]] ? v : nil; }

static BOOL TruthyFlag(id v) {
    if ([v isKindOfClass:[NSNumber class]]) return [v boolValue];
    if ([v isKindOfClass:[NSString class]]) return [v length] > 0 && ![v isEqualToString:@"0"];
    return NO;
}

static long long SizeValue(id v) {
    if ([v isKindOfClass:[NSNumber class]]) return [v longLongValue];
    if ([v isKindOfClass:[NSString class]]) return [v longLongValue];
    return 0;
}

static NSTimeInterval ParseDate(NSString *s) {
    if (!s.length) return 0;
    static NSISO8601DateFormatter *iso;
    static NSDateFormatter *plain;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        iso = [[NSISO8601DateFormatter alloc] init];
        iso.formatOptions = NSISO8601DateFormatWithInternetDateTime;
        plain = [[NSDateFormatter alloc] init];
        plain.dateFormat = @"yyyy-MM-dd";
        plain.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    NSDate *d = [iso dateFromString:s] ?: [plain dateFromString:s];
    return d ? [d timeIntervalSince1970] : 0;
}

// 一条 app 记录 → 精简索引条目（字段不全返回 nil）
// 兼容空空源这类付费源：没有 bundleIdentifier 就按应用名分组；
// 锁定条目没有 downloadURL 也保留（列表里显示已锁定，解锁走源作者的方式）
static NSDictionary *SlimEntry(NSDictionary *d) {
    NSString *name = Str(d[@"name"]);
    NSString *bid = Str(d[@"bundleIdentifier"]) ?: Str(d[@"bundleId"]);
    if (!bid.length) {
        if (!name.length) return nil;
        bid = [@"name:" stringByAppendingString:name];
    }
    NSString *dl = Str(d[@"downloadURL"]) ?: @"";
    BOOL locked = TruthyFlag(d[@"lock"]);
    if (!dl.length && !locked) return nil;
    NSString *dateStr = Str(d[@"versionDate"]) ?: @"";
    NSString *sub = Str(d[@"subtitle"]) ?: @"";
    if (!sub.length) {
        NSString *desc = Str(d[@"versionDescription"]) ?: @"";
        sub = [[desc componentsSeparatedByString:@"\n"] firstObject] ?: @"";
        if (sub.length > 60) sub = [sub substringToIndex:60];
    }
    return @{
        @"n": name ?: bid,
        @"b": bid,
        @"v": Str(d[@"version"]) ?: @"",
        @"d": dateStr,
        @"ts": @(ParseDate(dateStr)),
        @"s": @(SizeValue(d[@"size"])),
        @"i": Str(d[@"iconURL"]) ?: Str(d[@"icon"]) ?: @"",
        @"u": dl,
        @"t": sub,
        @"l": @(locked ? 1 : 0),
        @"z": @(TruthyFlag(d[@"isLanZouCloud"]) ? 1 : 0),
    };
}

@implementation SourceStore

static NSMutableDictionary<NSString *, NSArray *> *gIndexCache;

+ (NSArray<NSDictionary *> *)allSources {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *name in [fm contentsOfDirectoryAtPath:SourcesRoot() error:nil]) {
        NSString *p = [[SourcesRoot() stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"meta.json"];
        NSData *data = [NSData dataWithContentsOfFile:p];
        if (!data) continue;
        NSDictionary *meta = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([meta isKindOfClass:[NSDictionary class]]) [out addObject:meta];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"addedAt"] compare:b[@"addedAt"]];
    }];
    return out;
}

+ (NSDictionary *)sourceWithId:(NSString *)sourceId {
    for (NSDictionary *m in [self allSources]) if ([m[@"id"] isEqualToString:sourceId]) return m;
    return nil;
}

+ (NSDictionary *)addSourceWithURL:(NSString *)url {
    NSString *sid = [[NSUUID UUID] UUIDString];
    NSURL *u = [NSURL URLWithString:url];
    NSDictionary *meta = @{
        @"id": sid,
        @"url": url,
        @"name": u.host ?: url,
        @"identifier": @"",
        @"iconURL": @"",
        @"addedAt": @([[NSDate date] timeIntervalSince1970]),
        @"lastSync": @0,
        @"appKinds": @0,
        @"entryCount": @0,
    };
    DirFor(sid);
    [self saveMeta:meta];
    return meta;
}

+ (void)deleteSource:(NSString *)sourceId {
    [[NSFileManager defaultManager] removeItemAtPath:[SourcesRoot() stringByAppendingPathComponent:sourceId] error:nil];
    [gIndexCache removeObjectForKey:sourceId];
}

+ (void)saveMeta:(NSDictionary *)meta {
    NSData *data = [NSJSONSerialization dataWithJSONObject:meta options:0 error:nil];
    [data writeToFile:[DirFor(meta[@"id"]) stringByAppendingPathComponent:@"meta.json"] atomically:YES];
}

+ (void)syncSource:(NSDictionary *)meta completion:(void (^)(BOOL, NSString *))done {
    NSString *sid = meta[@"id"];
    NSURL *url = [NSURL URLWithString:meta[@"url"]];
    if (!url) { done(NO, @"源地址无效"); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 120;
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    [req setValue:@"IPA Tools" forHTTPHeaderField:@"User-Agent"];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
        if (err || code != 200 || !data.length) {
            [LogStore append:[NSString stringWithFormat:@"软件源同步失败：%@（%@）", meta[@"url"] ?: @"",
                              err ? err.localizedDescription : [NSString stringWithFormat:@"服务器返回 %ld", (long)code]]];
            dispatch_async(dispatch_get_main_queue(), ^{
                done(NO, err ? [NSString stringWithFormat:@"网络错误：%@", err.localizedDescription]
                             : [NSString stringWithFormat:@"服务器返回 %ld", (long)code]);
            });
            return;
        }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSArray *apps = nil;
            NSString *srcName = nil, *srcIdent = nil, *srcIcon = nil, *srcMsg = nil, *srcPay = nil, *srcUnlock = nil;
            if ([json isKindOfClass:[NSDictionary class]]) {
                apps = json[@"apps"];
                srcName = Str(json[@"name"]);
                srcIdent = Str(json[@"identifier"]);
                srcIcon = Str(json[@"sourceicon"]) ?: Str(json[@"iconURL"]) ?: Str(json[@"icon"]);
                srcMsg = Str(json[@"message"]) ?: Str(json[@"announcement"]);
                srcPay = Str(json[@"payURL"]);
                srcUnlock = Str(json[@"unlockURL"]);
            } else if ([json isKindOfClass:[NSArray class]]) {
                apps = json;
            }
            if (![apps isKindOfClass:[NSArray class]]) {
                NSString *why = @"源格式不对：没有 apps 列表";
                if (!json) why = @"源返回的不是 JSON 数据";
                else if ([json isKindOfClass:[NSDictionary class]] && [json[@"appstore"] isKindOfClass:[NSString class]])
                    why = @"这是加密源（应用列表被加密），暂不支持";
                dispatch_async(dispatch_get_main_queue(), ^{ done(NO, why); });
                return;
            }
            NSMutableArray *index = [NSMutableArray array];
            NSMutableSet *bids = [NSMutableSet set];
            for (id item in apps) {
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                NSDictionary *app = item;
                NSArray *versions = [app[@"versions"] isKindOfClass:[NSArray class]] ? app[@"versions"] : nil;
                if (versions.count) {
                    // 新版格式：一个 app 带 versions 数组，展开成逐版本条目（版本字段覆盖 app 级字段）
                    for (id v in versions) {
                        if (![v isKindOfClass:[NSDictionary class]]) continue;
                        NSMutableDictionary *merged = [app mutableCopy];
                        [merged removeObjectForKey:@"versions"];
                        [merged addEntriesFromDictionary:v];
                        NSDictionary *e = SlimEntry(merged);
                        if (e) { [index addObject:e]; [bids addObject:e[@"b"]]; }
                    }
                } else {
                    NSDictionary *e = SlimEntry(app);
                    if (e) { [index addObject:e]; [bids addObject:e[@"b"]]; }
                }
            }
            if (!index.count) {
                dispatch_async(dispatch_get_main_queue(), ^{ done(NO, @"源里没有可用的应用条目"); });
                return;
            }
            NSString *dir = DirFor(sid);
            [data writeToFile:[dir stringByAppendingPathComponent:@"source.json"] atomically:YES];
            NSData *plist = [NSPropertyListSerialization dataWithPropertyList:index format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
            [plist writeToFile:[dir stringByAppendingPathComponent:@"index.plist"] atomically:YES];
            if (!gIndexCache) gIndexCache = [NSMutableDictionary dictionary];
            gIndexCache[sid] = index;
            NSMutableDictionary *m = [meta mutableCopy];
            if (srcName.length) m[@"name"] = srcName;
            if (srcIdent) m[@"identifier"] = srcIdent;
            if (srcIcon) m[@"iconURL"] = srcIcon;
            m[@"message"] = srcMsg ?: @"";
            m[@"payURL"] = srcPay ?: @"";
            m[@"unlockURL"] = srcUnlock ?: @"";
            m[@"lastSync"] = @([[NSDate date] timeIntervalSince1970]);
            m[@"appKinds"] = @(bids.count);
            m[@"entryCount"] = @(index.count);
            [self saveMeta:m];
            [LogStore append:[NSString stringWithFormat:@"软件源同步完成：%@（%lu 个应用）",
                              m[@"name"] ?: meta[@"url"] ?: @"", (unsigned long)bids.count]];
            dispatch_async(dispatch_get_main_queue(), ^{ done(YES, nil); });
        });
    }];
    [task resume];
}

+ (NSArray<NSDictionary *> *)indexEntriesForSource:(NSString *)sourceId {
    if (!gIndexCache) gIndexCache = [NSMutableDictionary dictionary];
    NSArray *cached = gIndexCache[sourceId];
    if (cached) return cached;
    NSString *p = [DirFor(sourceId) stringByAppendingPathComponent:@"index.plist"];
    NSData *data = [NSData dataWithContentsOfFile:p];
    NSArray *entries = @[];
    if (data) {
        id obj = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
        if ([obj isKindOfClass:[NSArray class]]) entries = obj;
    }
    gIndexCache[sourceId] = entries;
    return entries;
}

+ (NSArray<NSDictionary *> *)groupedAppsForEntries:(NSArray<NSDictionary *> *)entries {
    NSMutableDictionary<NSString *, NSMutableArray *> *byBid = [NSMutableDictionary dictionary];
    for (NSDictionary *e in entries) {
        NSString *bid = e[@"b"];
        if (!byBid[bid]) byBid[bid] = [NSMutableArray array];
        [byBid[bid] addObject:e];
    }
    NSMutableArray *groups = [NSMutableArray array];
    for (NSString *bid in byBid) {
        NSMutableArray *vers = byBid[bid];
        [vers sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [b[@"ts"] compare:a[@"ts"]];
        }];
        NSDictionary *head = vers.firstObject;
        [groups addObject:@{
            @"bid": [bid hasPrefix:@"name:"] ? @"" : bid,
            @"name": head[@"n"] ?: bid,
            @"icon": head[@"i"] ?: @"",
            @"sub": head[@"t"] ?: @"",
            @"latestTs": head[@"ts"] ?: @0,
            @"versions": [vers copy],
        }];
    }
    [groups sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"latestTs"] compare:a[@"latestTs"]];
    }];
    return groups;
}

@end

@implementation SourceIconLoader

static NSCache<NSString *, UIImage *> *gIconCache;

+ (void)loadIcon:(NSString *)url completion:(void (^)(UIImage *))done {
    if (!url.length) { done(nil); return; }
    if (!gIconCache) gIconCache = [[NSCache alloc] init];
    UIImage *hit = [gIconCache objectForKey:url];
    if (hit) { done(hit); return; }
    NSURL *u = [NSURL URLWithString:url];
    if (!u) { done(nil); return; }
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:u
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        UIImage *img = data ? [UIImage imageWithData:data] : nil;
        if (img) [gIconCache setObject:img forKey:url];
        dispatch_async(dispatch_get_main_queue(), ^{ done(img); });
    }];
    [task resume];
}

@end
