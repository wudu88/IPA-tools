#import "SignedStore.h"
#import <UIKit/UIKit.h>
#import <compression.h>
#include "zip.h"
#include <string.h>
#include <arpa/inet.h>
#include <dlfcn.h>
#import <objc/message.h>

// App Store 出来的图标是 CgBI 优化 PNG，UIImage 直接读不了：解开成普通 PNG。
// CgBI 像素是 BGRA 预乘、每行无过滤、IDAT 为 raw deflate。
static NSData *CgBIDecode(NSData *data) {
    const uint8_t *p = data.bytes;
    NSUInteger len = data.length;
    if (len < 8 || memcmp(p, "\x89PNG\r\n\x1a\n", 8)) return nil;
    NSUInteger off = 8;
    BOOL hasCgBI = NO;
    uint32_t w = 0, h = 0;
    uint8_t bitDepth = 0, colorType = 0;
    NSMutableData *idat = [NSMutableData data];
    while (off + 12 <= len) {
        uint32_t clen;
        memcpy(&clen, p + off, 4);
        clen = ntohl(clen);
        if (off + 12 + clen > len) break;
        char type[5] = {0};
        memcpy(type, p + off + 4, 4);
        if (!strcmp(type, "CgBI")) hasCgBI = YES;
        else if (!strcmp(type, "IHDR")) {
            memcpy(&w, p + off + 8, 4); w = ntohl(w);
            memcpy(&h, p + off + 12, 4); h = ntohl(h);
            bitDepth = p[off + 16];
            colorType = p[off + 17];
        } else if (!strcmp(type, "IDAT")) {
            [idat appendBytes:p + off + 8 length:clen];
        } else if (!strcmp(type, "IEND")) break;
        off += 12 + clen;
    }
    if (!hasCgBI || bitDepth != 8 || colorType != 6 || w == 0 || h == 0 || w > 1024 || h > 1024) return nil;
    NSUInteger expect = (NSUInteger)h * (1 + (NSUInteger)w * 4);
    NSMutableData *raw = [NSMutableData dataWithLength:expect];
    size_t got = compression_decode_buffer(raw.mutableBytes, expect, idat.bytes, idat.length, NULL, COMPRESSION_ZLIB);
    if (got != expect) return nil;
    NSMutableData *pixels = [NSMutableData dataWithLength:(NSUInteger)w * h * 4];
    const uint8_t *src = raw.bytes;
    uint8_t *dst = pixels.mutableBytes;
    for (uint32_t y = 0; y < h; y++) {
        const uint8_t *row = src + (NSUInteger)y * (1 + (NSUInteger)w * 4);
        if (row[0] != 0) return nil; // CgBI 每行过滤类型恒为 0
        const uint8_t *px = row + 1;
        uint8_t *drow = dst + (NSUInteger)y * w * 4;
        for (uint32_t x = 0; x < w; x++) {
            uint8_t b = px[0], g = px[1], r = px[2], a = px[3];
            if (a == 0) { drow[0] = drow[1] = drow[2] = drow[3] = 0; }
            else if (a == 255) { drow[0] = r; drow[1] = g; drow[2] = b; drow[3] = 255; }
            else {
                drow[0] = (uint8_t)MIN(255, (r * 255 + a / 2) / a);
                drow[1] = (uint8_t)MIN(255, (g * 255 + a / 2) / a);
                drow[2] = (uint8_t)MIN(255, (b * 255 + a / 2) / a);
                drow[3] = a;
            }
            px += 4; drow += 4;
        }
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef prov = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGImageRef img = CGImageCreate(w, h, 8, 32, (NSUInteger)w * 4, cs,
                                   kCGBitmapByteOrderDefault | kCGImageAlphaLast,
                                   prov, NULL, false, kCGRenderingIntentDefault);
    NSData *png = nil;
    if (img) {
        png = UIImagePNGRepresentation([UIImage imageWithCGImage:img]);
        CGImageRelease(img);
    }
    CGDataProviderRelease(prov);
    CGColorSpaceRelease(cs);
    return png;
}

static NSData *ReadableIconPNG(NSData *data) {
    if (!data.length) return nil;
    if ([UIImage imageWithData:data]) return data; // 本来就是普通 PNG
    return CgBIDecode(data);
}

@implementation SignedStore

+ (NSString *)rootDir {
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *dir = [docs stringByAppendingPathComponent:@"SignedPackages"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (NSArray<NSDictionary *> *)allSigned {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *name in [fm contentsOfDirectoryAtPath:[self rootDir] error:nil]) {
        NSString *metaPath = [[[self rootDir] stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"meta.json"];
        NSData *data = [NSData dataWithContentsOfFile:metaPath];
        if (!data) continue;
        NSDictionary *meta = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([meta isKindOfClass:[NSDictionary class]]) [out addObject:meta];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"signedAt"] compare:a[@"signedAt"]];
    }];
    return out;
}

// Assets.car 图标提取（第四期）：很多应用图标只在 Assets.car 里、没有散装 PNG。
// 用系统 CoreUI 私有框架运行时加载（dlopen，不链接），失败就退回首字占位。
static NSData *IconFromAssetsCar(NSData *carData, NSArray<NSString *> *names) {
    if (!carData.length) return nil;
    @try {
        dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
        Class cls = NSClassFromString(@"CUICatalog");
        if (!cls) return nil;
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"assets-%@.car", [NSUUID UUID].UUIDString]];
        if (![carData writeToFile:tmp atomically:YES]) return nil;
        id catalog = nil;
        SEL sel = NSSelectorFromString(@"catalogWithURL:error:");
        if ([cls respondsToSelector:sel]) {
            NSError *err = nil;
            catalog = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(cls, sel, [NSURL fileURLWithPath:tmp], &err);
        }
        if (!catalog) {
            sel = NSSelectorFromString(@"alloc");
            id obj = ((id (*)(id, SEL))objc_msgSend)(cls, sel);
            sel = NSSelectorFromString(@"initWithURL:error:");
            if ([obj respondsToSelector:sel]) {
                NSError *err = nil;
                catalog = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(obj, sel, [NSURL fileURLWithPath:tmp], &err);
            }
        }
        NSData *png = nil;
        if (catalog) {
            SEL imgSel = NSSelectorFromString(@"imageWithName:scaleFactor:");
            if ([catalog respondsToSelector:imgSel]) {
                for (NSString *name in names) {
                    for (double scale = 3.0; scale >= 1.0 && !png; scale -= 1.0) {
                        id img = ((id (*)(id, SEL, id, double))objc_msgSend)(catalog, imgSel, name, scale);
                        if ([img isKindOfClass:[UIImage class]]) png = UIImagePNGRepresentation(img);
                    }
                    if (png) break;
                }
            }
        }
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        return png;
    } @catch (NSException *e) {
        return nil;
    }
}

// 从 IPA 里读主应用的 Info.plist、图标和插件（.app 根目录下的散装 .dylib）数量。
// 返回字典多带一个 iconData（NSData，不进 meta.json，调用方另存 icon.png）；读不到返回 nil。
+ (NSDictionary *)inspectIPA:(NSString *)path {
    struct zip_t *zip = zip_open(path.UTF8String, 0, 'r');
    if (!zip) return nil;
    NSInteger total = zip_entries_total(zip);
    NSString *infoEntry = nil, *appPrefix = nil;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSInteger i = 0; i < total; i++) {
        if (zip_entry_openbyindex(zip, (size_t)i) < 0) continue;
        const char *nm = zip_entry_name(zip);
        NSString *name = nm ? [NSString stringWithUTF8String:nm] : @"";
        [names addObject:name];
        NSArray *parts = [name componentsSeparatedByString:@"/"];
        if (parts.count == 3 && [parts[2] isEqualToString:@"Info.plist"] &&
            [parts[0] isEqualToString:@"Payload"] && [parts[1] hasSuffix:@".app"]) {
            infoEntry = name;
            appPrefix = [NSString stringWithFormat:@"Payload/%@/", parts[1]];
        }
        zip_entry_close(zip);
    }
    if (!infoEntry) { zip_close(zip); return nil; }

    NSDictionary *info = nil;
    if (zip_entry_open(zip, infoEntry.UTF8String) == 0) {
        void *buf = NULL;
        ssize_t n = zip_entry_read(zip, &buf, NULL);
        if (n > 0 && buf) {
            NSData *d = [NSData dataWithBytes:buf length:(NSUInteger)n];
            info = [NSPropertyListSerialization propertyListWithData:d options:0 format:nil error:nil];
        }
        if (buf) free(buf);
        zip_entry_close(zip);
    }
    if (![info isKindOfClass:[NSDictionary class]]) { zip_close(zip); return nil; }

    NSString *appName = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: @"";
    if (!appName.length) {
        NSString *folder = [appPrefix componentsSeparatedByString:@"/"][1];
        appName = [folder stringByDeletingPathExtension];
    }
    // 插件数：.app 根目录下的 .dylib
    NSInteger plugins = 0;
    for (NSString *name in names) {
        if (![name hasPrefix:appPrefix]) continue;
        NSString *rest = [name substringFromIndex:appPrefix.length];
        // 插件数 = .app 根目录散装 dylib + Frameworks 里散装 dylib（LoadControl 方式的插件在那）
        // libswift* 是 Swift 运行库不是插件，不计数（与修改页扫描口径一致）
        BOOL isSwiftRuntime = [[rest.lastPathComponent lowercaseString] hasPrefix:@"libswift"];
        BOOL rootDylib = rest.length && ![rest containsString:@"/"] && [rest hasSuffix:@".dylib"];
        BOOL fwDylib = [rest hasPrefix:@"Frameworks/"] &&
                       ![[rest substringFromIndex:11] containsString:@"/"] &&
                       [rest hasSuffix:@".dylib"];
        if (!isSwiftRuntime && (rootDylib || fwDylib)) plugins++;
    }
    // 图标候选名
    NSMutableArray<NSString *> *iconNames = [NSMutableArray array];
    NSDictionary *icons = info[@"CFBundleIcons"];
    NSDictionary *primary = icons[@"CFBundlePrimaryIcon"];
    for (NSString *f in primary[@"CFBundleIconFiles"]) [iconNames addObject:f];
    for (NSString *f in info[@"CFBundleIconFiles"]) if (![iconNames containsObject:f]) [iconNames addObject:f];
    if (info[@"CFBundleIconFile"]) [iconNames addObject:info[@"CFBundleIconFile"]];
    NSData *iconData = nil;
    for (NSString *base in [iconNames reverseObjectEnumerator]) {
        for (NSString *suffix in @[@"@3x.png", @"@2x.png", @".png"]) {
            NSString *entry = [appPrefix stringByAppendingString:[base stringByAppendingString:suffix]];
            if (zip_entry_open(zip, entry.UTF8String) == 0) {
                void *buf = NULL;
                ssize_t n = zip_entry_read(zip, &buf, NULL);
                NSData *d = (n > 0 && buf) ? [NSData dataWithBytes:buf length:(NSUInteger)n] : nil;
                if (buf) free(buf);
                zip_entry_close(zip);
                iconData = ReadableIconPNG(d);
                if (iconData) break;
            }
        }
        if (iconData) break;
    }
    if (!iconData) { // 兜底：.app 根目录里任何 AppIcon*.png，取最大的
        NSString *best = nil;
        size_t bestSize = 0;
        for (NSInteger i = 0; i < total; i++) {
            if (zip_entry_openbyindex(zip, (size_t)i) < 0) continue;
            const char *nm = zip_entry_name(zip);
            NSString *name = nm ? [NSString stringWithUTF8String:nm] : @"";
            if ([name hasPrefix:appPrefix]) {
                NSString *rest = [name substringFromIndex:appPrefix.length];
                if (![rest containsString:@"/"] && [[rest lowercaseString] hasPrefix:@"appicon"] && [rest hasSuffix:@".png"]) {
                    size_t sz = zip_entry_size(zip);
                    if (sz > bestSize) { bestSize = sz; best = name; }
                }
            }
            zip_entry_close(zip);
        }
        if (best && zip_entry_open(zip, best.UTF8String) == 0) {
            void *buf = NULL;
            ssize_t n = zip_entry_read(zip, &buf, NULL);
            NSData *d = (n > 0 && buf) ? [NSData dataWithBytes:buf length:(NSUInteger)n] : nil;
            if (buf) free(buf);
            zip_entry_close(zip);
            iconData = ReadableIconPNG(d);
        }
    }
    if (!iconData) { // 最后兜底：Assets.car 里的图标
        NSString *carEntry = [appPrefix stringByAppendingString:@"Assets.car"];
        if (zip_entry_open(zip, carEntry.UTF8String) == 0) {
            void *buf = NULL;
            ssize_t n = zip_entry_read(zip, &buf, NULL);
            NSData *car = (n > 0 && buf) ? [NSData dataWithBytes:buf length:(NSUInteger)n] : nil;
            if (buf) free(buf);
            zip_entry_close(zip);
            NSMutableArray<NSString *> *names = [NSMutableArray array];
            NSString *iconName = primary[@"CFBundleIconName"] ?: info[@"CFBundleIconName"];
            if ([iconName isKindOfClass:[NSString class]] && iconName.length) [names addObject:iconName];
            for (NSString *f in iconNames) if (![names containsObject:f]) [names addObject:f];
            if (![names containsObject:@"AppIcon"]) [names addObject:@"AppIcon"];
            iconData = IconFromAssetsCar(car, names);
        }
    }
    zip_close(zip);
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    out[@"appName"] = appName;
    out[@"bundleId"] = info[@"CFBundleIdentifier"] ?: @"";
    out[@"version"] = info[@"CFBundleShortVersionString"] ?: @"";
    out[@"build"] = info[@"CFBundleVersion"] ?: @"";
    out[@"pluginCount"] = @(plugins);
    if (iconData) out[@"iconData"] = iconData;
    return out;
}

+ (void)writeMeta:(NSDictionary *)meta {
    NSString *dir = [[self rootDir] stringByAppendingPathComponent:meta[@"id"]];
    NSData *data = [NSJSONSerialization dataWithJSONObject:meta options:0 error:nil];
    [data writeToFile:[dir stringByAppendingPathComponent:@"meta.json"] atomically:YES];
}

// 把 inspectIPA 的结果并进 meta（iconData 落盘成 icon.png）
+ (NSDictionary *)enrichMeta:(NSMutableDictionary *)meta withInspect:(NSDictionary *)insp dir:(NSString *)dir {
    if (insp) {
        meta[@"appName"] = insp[@"appName"] ?: @"";
        meta[@"bundleId"] = insp[@"bundleId"] ?: @"";
        meta[@"version"] = insp[@"version"] ?: @"";
        meta[@"build"] = insp[@"build"] ?: @"";
        meta[@"pluginCount"] = insp[@"pluginCount"] ?: @0;
        NSData *icon = insp[@"iconData"];
        if (icon) [icon writeToFile:[dir stringByAppendingPathComponent:@"icon.png"] atomically:YES];
    }
    return meta;
}

+ (NSDictionary *)addSignedFromPath:(NSString *)path sourceName:(NSString *)sourceName cert:(NSDictionary *)certMeta {
    return [self addFromPath:path sourceName:sourceName cert:certMeta signed:YES sourceIPA:nil origBundleId:nil];
}

+ (NSDictionary *)addSignedFromPath:(NSString *)path sourceName:(NSString *)sourceName cert:(NSDictionary *)certMeta sourceIPA:(NSString *)sourceIPA {
    return [self addFromPath:path sourceName:sourceName cert:certMeta signed:YES sourceIPA:sourceIPA origBundleId:nil];
}

+ (NSDictionary *)addSignedFromPath:(NSString *)path sourceName:(NSString *)sourceName cert:(NSDictionary *)certMeta sourceIPA:(NSString *)sourceIPA origBundleId:(NSString *)origBundleId {
    return [self addFromPath:path sourceName:sourceName cert:certMeta signed:YES sourceIPA:sourceIPA origBundleId:origBundleId];
}

+ (NSDictionary *)addProcessedFromPath:(NSString *)path sourceName:(NSString *)sourceName {
    return [self addFromPath:path sourceName:sourceName cert:nil signed:NO sourceIPA:nil origBundleId:nil];
}

+ (NSDictionary *)addProcessedFromPath:(NSString *)path sourceName:(NSString *)sourceName origBundleId:(NSString *)origBundleId {
    return [self addFromPath:path sourceName:sourceName cert:nil signed:NO sourceIPA:nil origBundleId:origBundleId];
}

+ (NSDictionary *)addFromPath:(NSString *)path sourceName:(NSString *)sourceName cert:(NSDictionary *)certMeta signed:(BOOL)isSigned sourceIPA:(NSString *)sourceIPA origBundleId:(NSString *)origBundleId {
    NSString *sid = [NSUUID UUID].UUIDString;
    NSString *dir = [[self rootDir] stringByAppendingPathComponent:sid];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *fileName = [path lastPathComponent];
    NSString *dest = [dir stringByAppendingPathComponent:fileName];
    if (![fm copyItemAtPath:path toPath:dest error:nil]) return nil;
    unsigned long long size = [[fm attributesOfItemAtPath:dest error:nil] fileSize];
    NSMutableDictionary *meta = [@{
        @"id": sid,
        @"fileName": fileName,
        @"sourceName": sourceName ?: @"",
        @"certId": certMeta[@"id"] ?: @"",
        @"certNote": certMeta[@"note"] ?: @"",
        @"team": certMeta[@"team"] ?: @"",
        @"signedAt": @([[NSDate date] timeIntervalSince1970]),
        @"size": @(size),
        @"signed": @(isSigned),
    } mutableCopy];
    [self enrichMeta:meta withInspect:[self inspectIPA:dest] dir:dir];
    if (origBundleId.length) {
        // 调用方已知的原始 ID 优先（继续编辑场景：源包是成品，包内 ID 已被改写，检查源包只会得到错的）
        meta[@"origBundleId"] = origBundleId;
    } else if (sourceIPA) {
        // 记住应用原本的 Bundle ID：签名后包内 ID 已被改写成证书的 App ID，列表显示原始 ID
        NSDictionary *srcInsp = [self inspectIPA:sourceIPA];
        if ([srcInsp[@"bundleId"] length]) meta[@"origBundleId"] = srcInsp[@"bundleId"];
    }
    [self writeMeta:meta];
    return meta;
}

+ (NSDictionary *)refreshSigned:(NSDictionary *)meta {
    if (!meta[@"signed"]) {
        // 老记录都是签过名的成品，补上 signed 标记
        NSMutableDictionary *m0 = [meta mutableCopy];
        m0[@"signed"] = @YES;
        [self writeMeta:m0];
        meta = m0;
    }
    if (meta[@"appName"] && [meta[@"pluginCount"] integerValue] > 0 && [meta[@"build"] length]) return meta;
    // 插件数为 0 的老记录重新检查一次（旧版只数根目录，Frameworks 里的没算）
    NSString *dir = [[self rootDir] stringByAppendingPathComponent:meta[@"id"]];
    NSDictionary *insp = [self inspectIPA:[self filePathForSigned:meta]];
    if (!insp) return meta;
    NSMutableDictionary *m = [meta mutableCopy];
    [self enrichMeta:m withInspect:insp dir:dir];
    [self writeMeta:m];
    return m;
}

+ (void)deleteSigned:(NSString *)signedId {
    [[NSFileManager defaultManager] removeItemAtPath:[[self rootDir] stringByAppendingPathComponent:signedId] error:nil];
}

+ (NSString *)filePathForSigned:(NSDictionary *)meta {
    return [[[self rootDir] stringByAppendingPathComponent:meta[@"id"]] stringByAppendingPathComponent:meta[@"fileName"]];
}

+ (NSString *)iconPathForSigned:(NSDictionary *)meta {
    return [[[self rootDir] stringByAppendingPathComponent:meta[@"id"]] stringByAppendingPathComponent:@"icon.png"];
}

@end
