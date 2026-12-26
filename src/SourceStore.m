#import "SourceStore.h"
#import "LogStore.h"
#import "CertStore.h"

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
    if ([v isKindOfClass:[NSString class]]) {
        NSString *t = [[v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
        return [t isEqualToString:@"1"] || [t isEqualToString:@"true"] || [t isEqualToString:@"yes"];
    }
    return NO;
}

static long long SizeValue(id v) {
    if ([v isKindOfClass:[NSNumber class]]) return [v longLongValue];
    if ([v isKindOfClass:[NSString class]]) return [v longLongValue];
    return 0;
}

static NSTimeInterval ParseDate(NSString *s) {
    // 手工解析 yyyy-MM-dd[THH:mm:ss]：大源上万条，NSDateFormatter 逐条解析是同步慢的主因之一
    if (s.length < 10) return 0;
    const char *c = [s UTF8String];
    int y, mo, d;
    if (sscanf(c, "%4d-%2d-%2d", &y, &mo, &d) != 3 || mo < 1 || mo > 12 || d < 1 || d > 31) return 0;
    int hh = 0, mi = 0, ss = 0;
    if (s.length >= 19) sscanf(c + 11, "%2d:%2d:%2d", &hh, &mi, &ss);
    // days-from-civil（Howard Hinnant 算法）
    y -= mo <= 2;
    long era = (y >= 0 ? y : y - 399) / 400;
    unsigned yoe = (unsigned)(y - era * 400);
    unsigned doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    long days = era * 146097 + (long)doe - 719468;
    return days * 86400.0 + hh * 3600 + mi * 60 + ss;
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
        // 预建搜索键（小写名称+包名）：搜索时不再逐条 lowercase
        @"k": [[NSString stringWithFormat:@"%@\n%@", name ?: bid, bid] lowercaseString],
    };
}


static BOOL JsonNeedsUnlock(id json, NSArray *apps) {
    if ([json isKindOfClass:[NSDictionary class]]) {
        if (Str(json[@"payURL"]).length || Str(json[@"unlockURL"]).length) return YES;
    }
    for (id item in apps) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        if (TruthyFlag(item[@"lock"])) return YES;
        NSArray *versions = [item[@"versions"] isKindOfClass:[NSArray class]] ? item[@"versions"] : nil;
        for (id v in versions) if ([v isKindOfClass:[NSDictionary class]] && TruthyFlag(v[@"lock"])) return YES;
    }
    return NO;
}

static NSString *AuthStatusLine(NSString *msg) {
    if (!msg.length) return @"无授权信息";
    for (NSString *line in [msg componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([t containsString:@"授权状态"] || [t containsString:@"是否有授权"]) return t;
    }
    return @"无授权状态行";
}

static NSURL *URLByAddingUDID(NSString *urlString, NSString *udid) {
    NSURLComponents *c = [NSURLComponents componentsWithString:urlString];
    if (!c || !udid.length) return nil;
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    for (NSURLQueryItem *it in c.queryItems ?: @[]) {
        if (![it.name isEqualToString:@"udid"]) [items addObject:it];
    }
    [items addObject:[NSURLQueryItem queryItemWithName:@"udid" value:udid]];
    c.queryItems = items;
    return c.URL;
}

static BOOL URLHasUDID(NSString *urlString) {
    NSURLComponents *c = [NSURLComponents componentsWithString:urlString];
    for (NSURLQueryItem *it in c.queryItems ?: @[]) if ([it.name isEqualToString:@"udid"] && it.value.length) return YES;
    return NO;
}

@implementation SourceStore

static NSMutableDictionary<NSString *, NSArray *> *gIndexCache;
static NSMutableDictionary<NSString *, NSArray *> *gGroupCache;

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
    [gGroupCache removeObjectForKey:sourceId];
}

+ (void)saveMeta:(NSDictionary *)meta {
    NSData *data = [NSJSONSerialization dataWithJSONObject:meta options:0 error:nil];
    [data writeToFile:[DirFor(meta[@"id"]) stringByAppendingPathComponent:@"meta.json"] atomically:YES];
}

+ (void)fetchURL:(NSURL *)url meta:(NSDictionary *)meta validators:(NSDictionary *)validators
      completion:(void (^)(NSData *_Nullable, NSString *_Nullable, BOOL, NSDictionary *_Nullable))done {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 120;
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    [req setValue:@"IPA Tools" forHTTPHeaderField:@"User-Agent"];
    // 条件请求：源没变时服务器回 304，省掉整包下载+解析（大源几 MB JSON）
    if ([validators[@"etag"] length]) [req setValue:validators[@"etag"] forHTTPHeaderField:@"If-None-Match"];
    if ([validators[@"lastModified"] length]) [req setValue:validators[@"lastModified"] forHTTPHeaderField:@"If-Modified-Since"];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)resp;
        NSInteger code = [http statusCode];
        if (!err && code == 304) { done(nil, nil, YES, nil); return; }
        if (err || code != 200 || !data.length) {
            // 日志只记源地址本身，不记带 UDID 的实际请求地址
            [LogStore append:[NSString stringWithFormat:@"软件源同步失败：%@（%@）", meta[@"url"] ?: @"",
                              err ? err.localizedDescription : [NSString stringWithFormat:@"服务器返回 %ld", (long)code]]];
            done(nil, err ? [NSString stringWithFormat:@"网络错误：%@", err.localizedDescription]
                          : [NSString stringWithFormat:@"服务器返回 %ld", (long)code], NO, nil);
            return;
        }
        NSMutableDictionary *v = [NSMutableDictionary dictionary];
        NSString *etag = [http valueForHTTPHeaderField:@"ETag"];
        NSString *lm = [http valueForHTTPHeaderField:@"Last-Modified"];
        if (etag.length) v[@"etag"] = etag;
        if (lm.length) v[@"lastModified"] = lm;
        done(data, nil, NO, v);
    }];
    [task resume];
}

+ (NSDictionary *)validatorsForMeta:(NSDictionary *)meta withUDID:(BOOL)withUDID {
    // 校验器按拉取形态分开存：裸拉取与带 UDID 拉取内容不同，不能混用
    if ([meta[@"validatorWithUDID"] boolValue] != withUDID) return nil;
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    if ([meta[@"etag"] length]) v[@"etag"] = meta[@"etag"];
    if ([meta[@"lastModified"] length]) v[@"lastModified"] = meta[@"lastModified"];
    return v.count ? v : nil;
}

+ (BOOL)hasCachedIndex:(NSString *)sid {
    NSString *p = [[SourcesRoot() stringByAppendingPathComponent:sid] stringByAppendingPathComponent:@"index.plist"];
    return [[NSFileManager defaultManager] fileExistsAtPath:p];
}

+ (void)syncSource:(NSDictionary *)meta completion:(void (^)(BOOL, NSString *))done {
    NSString *sid = meta[@"id"];
    NSString *urlString = meta[@"url"];
    if (![NSURL URLWithString:urlString]) { done(NO, @"源地址无效"); return; }
    // 已知需 UDID 解锁的源直接带参拉一次，不再裸拉全量再带参拉全量（大源等于下两遍）
    NSString *udid = [CertStore thisDeviceUDID];
    BOOL knownUnlocked = [meta[@"unlockWithUDID"] boolValue] ||
        ([meta[@"message"] containsString:@"授权有效"] && [meta[@"entryCount"] integerValue] > 0);
    BOOL directUDID = (knownUnlocked || URLHasUDID(urlString)) && udid.length && !URLHasUDID(urlString);
    NSURL *url = directUDID ? URLByAddingUDID(urlString, udid) : [NSURL URLWithString:urlString];
    BOOL withUDID = directUDID || URLHasUDID(urlString);
    NSDictionary *validators = [self hasCachedIndex:sid] ? [self validatorsForMeta:meta withUDID:withUDID] : nil;
    [self fetchURL:url meta:meta validators:validators completion:^(NSData *data, NSString *error, BOOL notModified, NSDictionary *v) {
        if (notModified) {
            NSMutableDictionary *m = [meta mutableCopy];
            m[@"lastSync"] = @([[NSDate date] timeIntervalSince1970]);
            [self saveMeta:m];
            [LogStore append:[NSString stringWithFormat:@"软件源未变化（304）：%@，用本地缓存", m[@"name"] ?: urlString]];
            dispatch_async(dispatch_get_main_queue(), ^{ done(YES, nil); });
            return;
        }
        if (!data) {
            dispatch_async(dispatch_get_main_queue(), ^{ done(NO, error); });
            return;
        }
        [self processData:data meta:meta sid:sid allowUnlockRetry:!withUDID fetchedWithUDID:withUDID validators:v completion:done];
    }];
}

+ (void)processData:(NSData *)data meta:(NSDictionary *)meta sid:(NSString *)sid
    allowUnlockRetry:(BOOL)allowUnlockRetry fetchedWithUDID:(BOOL)fetchedWithUDID
    validators:(NSDictionary *)validators completion:(void (^)(BOOL, NSString *))done {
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
            // 付费/锁定源：裸请求只给 lock=1 空 downloadURL，带本机 UDID 重新拉取才返回解锁内容
            BOOL needsUnlock = JsonNeedsUnlock(json, apps);
            NSString *curUDID = [CertStore thisDeviceUDID];
            [LogStore append:[NSString stringWithFormat:@"软件源解锁检查：%@ 需解锁=%@ UDID=%@（长度 %lu%@）地址已带UDID=%@ 授权=%@",
                              meta[@"url"] ?: @"", needsUnlock ? @"是" : @"否",
                              curUDID.length ? @"有" : @"无", (unsigned long)curUDID.length,
                              [CertStore thisDeviceUDIDIsManual] ? @"，手动" : @"，自动",
                              URLHasUDID(meta[@"url"]) ? @"是" : @"否", AuthStatusLine(srcMsg)]];
            if (needsUnlock && allowUnlockRetry && !URLHasUDID(meta[@"url"])) {
                NSURL *unlockURL = URLByAddingUDID(meta[@"url"], curUDID);
                if (unlockURL) {
                    [LogStore append:@"软件源解锁：带 UDID 参数重新拉取"];
                    NSDictionary *v2 = [self hasCachedIndex:sid] ? [self validatorsForMeta:meta withUDID:YES] : nil;
                    [self fetchURL:unlockURL meta:meta validators:v2 completion:^(NSData *data2, NSString *error2, BOOL nm2, NSDictionary *vv) {
                        if (nm2) {
                            NSMutableDictionary *m = [meta mutableCopy];
                            m[@"unlockWithUDID"] = @1;
                            m[@"lastSync"] = @([[NSDate date] timeIntervalSince1970]);
                            [self saveMeta:m];
                            dispatch_async(dispatch_get_main_queue(), ^{ done(YES, nil); });
                        } else if (data2) {
                            [self processData:data2 meta:meta sid:sid allowUnlockRetry:NO fetchedWithUDID:YES validators:vv completion:done];
                        } else {
                            // 带 UDID 拉取失败时退回裸请求结果，至少保留锁定列表
                            [self processData:data meta:meta sid:sid allowUnlockRetry:NO fetchedWithUDID:NO validators:validators completion:done];
                        }
                    }];
                    return;
                }
            }
            NSMutableArray *index = [NSMutableArray array];
            NSMutableSet *bids = [NSMutableSet set];
            for (id item in apps) {
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                NSDictionary *app = item;
                NSArray *versions = [app[@"versions"] isKindOfClass:[NSArray class]] ? app[@"versions"] : nil;
                if (versions.count) {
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
            // 原始 JSON 不再落盘（界面全走精简索引）：大源几 MB 写入纯浪费，旧文件顺手清掉
            [[NSFileManager defaultManager] removeItemAtPath:[dir stringByAppendingPathComponent:@"source.json"] error:nil];
            NSData *plist = [NSPropertyListSerialization dataWithPropertyList:index format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
            [plist writeToFile:[dir stringByAppendingPathComponent:@"index.plist"] atomically:YES];
            if (!gIndexCache) gIndexCache = [NSMutableDictionary dictionary];
            gIndexCache[sid] = index;
            [gGroupCache removeObjectForKey:sid];
            NSMutableDictionary *m = [meta mutableCopy];
            if (srcName.length) m[@"name"] = srcName;
            if (srcIdent) m[@"identifier"] = srcIdent;
            if (srcIcon) m[@"iconURL"] = srcIcon;
            m[@"message"] = srcMsg ?: @"";
            m[@"payURL"] = srcPay ?: @"";
            m[@"unlockURL"] = srcUnlock ?: @"";
            // 仍锁定且拿不到本机 UDID：标记待输入，界面据此弹窗让用户填写后重新同步
            BOOL stillLocked = NO;
            for (NSDictionary *e in index) if ([e[@"l"] integerValue] == 1) { stillLocked = YES; break; }
            // 仍锁定就标记待输入：UDID 可能拿错（缓存的旧值/签名的证书是别的设备），不能静默失败
            m[@"needsUDID"] = @(stillLocked ? 1 : 0);
            // 记住该源需带 UDID 拉取，下次同步直接带参一次到位
            if (needsUnlock && (stillLocked || fetchedWithUDID)) m[@"unlockWithUDID"] = @1;
            if (validators.count) {
                m[@"etag"] = validators[@"etag"] ?: @"";
                m[@"lastModified"] = validators[@"lastModified"] ?: @"";
                m[@"validatorWithUDID"] = @(fetchedWithUDID ? 1 : 0);
            }
            if (stillLocked) [LogStore append:[NSString stringWithFormat:@"软件源仍锁定：%@ 授权=%@，将弹窗确认 UDID",
                                               m[@"name"] ?: meta[@"url"] ?: @"", AuthStatusLine(srcMsg)]];
            m[@"lastSync"] = @([[NSDate date] timeIntervalSince1970]);
            m[@"appKinds"] = @(bids.count);
            m[@"entryCount"] = @(index.count);
            [self saveMeta:m];
            [LogStore append:[NSString stringWithFormat:@"软件源同步完成：%@（%lu 个应用）",
                              m[@"name"] ?: meta[@"url"] ?: @"", (unsigned long)bids.count]];
            dispatch_async(dispatch_get_main_queue(), ^{ done(YES, nil); });
        });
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
            @"q": head[@"k"] ?: [[NSString stringWithFormat:@"%@\n%@", head[@"n"] ?: bid, bid] lowercaseString],
            @"versions": [vers copy],
        }];
    }
    [groups sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"latestTs"] compare:a[@"latestTs"]];
    }];
    return groups;
}

+ (NSArray<NSDictionary *> *)groupedAppsForSource:(NSString *)sourceId {
    if (!gGroupCache) gGroupCache = [NSMutableDictionary dictionary];
    NSArray *cached = gGroupCache[sourceId];
    if (cached) return cached;
    NSArray *groups = [self groupedAppsForEntries:[self indexEntriesForSource:sourceId]];
    gGroupCache[sourceId] = groups;
    return groups;
}

@end

@implementation SourceIconLoader

static NSCache<NSString *, UIImage *> *gIconCache;
static NSMutableDictionary<NSString *, NSMutableArray *> *gIconWaiters;

static NSString *IconCachePath(NSString *url) {
    // FNV-1a 哈希做文件名（图标 URL 不落明文日志，文件名也不含地址）
    const char *c = [url UTF8String];
    unsigned long long h = 1469598103934665603ULL;
    for (NSUInteger i = 0; c[i]; i++) { h ^= (unsigned char)c[i]; h *= 1099511628211ULL; }
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
                     stringByAppendingPathComponent:@"SourceIcons"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%llx-%lu.img", h, (unsigned long)url.length]];
}

static UIImage *DownsampledIcon(UIImage *img) {
    if (!img || (img.size.width <= 160 && img.size.height <= 160)) return img;
    CGFloat scale = 160 / MAX(img.size.width, img.size.height);
    CGSize sz = CGSizeMake(MAX(1, img.size.width * scale), MAX(1, img.size.height * scale));
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { [img drawInRect:CGRectMake(0, 0, sz.width, sz.height)]; }];
}

+ (void)loadIcon:(NSString *)url completion:(void (^)(UIImage *))done {
    if (!url.length) { done(nil); return; }
    if (!gIconCache) { gIconCache = [[NSCache alloc] init]; gIconCache.countLimit = 400; }
    UIImage *hit = [gIconCache objectForKey:url];
    if (hit) { done(hit); return; }
    // 同一图标并发请求合并（列表快速滚动时大量重复）
    @synchronized (self) {
        if (!gIconWaiters) gIconWaiters = [NSMutableDictionary dictionary];
        NSMutableArray *waiters = gIconWaiters[url];
        if (waiters) { [waiters addObject:[done copy]]; return; }
        gIconWaiters[url] = [NSMutableArray arrayWithObject:[done copy]];
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *path = IconCachePath(url);
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (!data.length) {
            NSURL *u = [NSURL URLWithString:url];
            if (u) {
                NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
                req.timeoutInterval = 30;
                req.cachePolicy = NSURLRequestReturnCacheDataElseLoad;
                data = [NSURLConnection sendSynchronousRequest:req returningResponse:nil error:nil];
                if (data.length) [data writeToFile:path atomically:YES];
            }
        }
        UIImage *img = data ? DownsampledIcon([UIImage imageWithData:data]) : nil;
        if (img) [gIconCache setObject:img forKey:url];
        NSArray *waiters;
        @synchronized (self) { waiters = gIconWaiters[url]; [gIconWaiters removeObjectForKey:url]; }
        dispatch_async(dispatch_get_main_queue(), ^{
            for (void (^cb)(UIImage *) in waiters) cb(img);
        });
    });
}

@end
