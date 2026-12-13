#import "CertStore.h"
#import <Security/Security.h>

static NSString * const kKeychainService = @"com.du.ipatools.certkey";

@implementation CertStore

+ (NSString *)certsDir {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [docs stringByAppendingPathComponent:@"Certificates"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (NSString *)dirForCert:(NSString *)certId {
    return [[self certsDir] stringByAppendingPathComponent:certId];
}

+ (NSArray<NSDictionary *> *)allCerts {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *item in [fm contentsOfDirectoryAtPath:[self certsDir] error:nil]) {
        NSString *metaPath = [[[self certsDir] stringByAppendingPathComponent:item] stringByAppendingPathComponent:@"meta.json"];
        NSData *data = [NSData dataWithContentsOfFile:metaPath];
        if (!data) continue;
        NSDictionary *meta = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([meta isKindOfClass:[NSDictionary class]]) {
            // 老版本导入的记录缺 UDID 列表/证书类型：补齐一次并写回
            if ((!meta[@"profUDIDs"] || !meta[@"certType"]) && meta[@"id"]) {
                NSMutableDictionary *m = [meta mutableCopy];
                BOOL changed = NO;
                if (!m[@"certType"]) {
                    m[@"certType"] = [m[@"profAllDevices"] boolValue] ? @"enterprise" : @"personal";
                    changed = YES;
                }
                if (!m[@"profUDIDs"]) {
                    NSDictionary *pi = [self parseProfileAtPath:[[self dirForCert:meta[@"id"]] stringByAppendingPathComponent:@"profile.mobileprovision"]];
                    if (pi) { m[@"profUDIDs"] = pi[@"udids"] ?: @[]; changed = YES; }
                }
                if (changed) {
                    NSData *md = [NSJSONSerialization dataWithJSONObject:m options:0 error:nil];
                    [md writeToFile:metaPath atomically:YES];
                    meta = m;
                }
            }
            [out addObject:meta];
        }
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"added"] compare:a[@"added"]];
    }];
    return out;
}

+ (NSDictionary *)certWithId:(NSString *)certId {
    for (NSDictionary *c in [self allCerts]) {
        if ([c[@"id"] isEqualToString:certId]) return c;
    }
    return nil;
}

+ (NSDate *)dateFromASN1TimeString:(NSString *)s {
    static NSDateFormatter *fmt;
    if (!fmt) {
        fmt = [[NSDateFormatter alloc] init];
        fmt.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        fmt.dateFormat = @"MMM d HH:mm:ss yyyy 'GMT'";
        fmt.timeZone = [NSTimeZone timeZoneWithName:@"GMT"];
    }
    return [fmt dateFromString:s ?: @""];
}

+ (NSDictionary *)existingCertForP12Info:(NSDictionary *)p12Info profileInfo:(NSDictionary *)profileInfo {
    NSString *team = [p12Info[@"teamId"] length] ? p12Info[@"teamId"] : (profileInfo[@"team"] ?: @"");
    NSString *serial = p12Info[@"serial"] ?: @"";
    NSString *cn = p12Info[@"cn"] ?: @"";
    NSDate *exp = [self dateFromASN1TimeString:p12Info[@"notAfter"]];
    for (NSDictionary *c in [self allCerts]) {
        if (serial.length && [c[@"serial"] length]) {
            if ([c[@"team"] isEqualToString:team] && [c[@"serial"] isEqualToString:serial]) return c;
        } else if (exp && [c[@"team"] isEqualToString:team] && [c[@"cn"] isEqualToString:cn] &&
                   llabs((long long)([c[@"certExpire"] doubleValue] - [exp timeIntervalSince1970])) < 2) {
            return c;
        }
    }
    return nil;
}

+ (NSDictionary *)parseProfileAtPath:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    // mobileprovision 是 CMS 签名包着的 plist，抠出 XML 段直接解析
    NSData *startTag = [@"<?xml" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *endTag = [@"</plist>" dataUsingEncoding:NSUTF8StringEncoding];
    NSRange s = [data rangeOfData:startTag options:0 range:NSMakeRange(0, data.length)];
    NSRange e = [data rangeOfData:endTag options:0 range:NSMakeRange(0, data.length)];
    if (s.location == NSNotFound || e.location == NSNotFound || e.location < s.location) return nil;
    NSUInteger end = e.location + e.length;
    NSData *plistData = [data subdataWithRange:NSMakeRange(s.location, end - s.location)];
    id parsed = [NSPropertyListSerialization propertyListWithData:plistData options:0 format:nil error:nil];
    if (![parsed isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *p = parsed;
    NSDictionary *ent = [p[@"Entitlements"] isKindOfClass:[NSDictionary class]] ? p[@"Entitlements"] : @{};
    NSArray *teams = [p[@"TeamIdentifier"] isKindOfClass:[NSArray class]] ? p[@"TeamIdentifier"] : @[];
    NSArray *devices = [p[@"ProvisionedDevices"] isKindOfClass:[NSArray class]] ? p[@"ProvisionedDevices"] : @[];
    return @{
        @"name": p[@"Name"] ?: @"",
        @"team": teams.firstObject ?: @"",
        @"appId": ent[@"application-identifier"] ?: @"",
        @"expire": p[@"ExpirationDate"] ?: [NSDate distantPast],
        @"devices": @(devices.count),
        @"udids": devices,
        @"allDevices": @([p[@"ProvisionsAllDevices"] boolValue]),
        @"entitlements": ent,
        @"platforms": p[@"Platform"] ?: @[],
    };
}

+ (NSDictionary *)addCertWithP12Path:(NSString *)p12Path
                         profilePath:(NSString *)profilePath
                            password:(NSString *)password
                                note:(NSString *)note
                             p12Info:(NSDictionary *)p12Info
                         profileInfo:(NSDictionary *)profileInfo {
    NSString *certId = [[NSUUID UUID] UUIDString];
    NSString *dir = [self dirForCert:certId];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    if (![fm copyItemAtPath:p12Path toPath:[dir stringByAppendingPathComponent:@"cert.p12"] error:nil]) return nil;
    if (![fm copyItemAtPath:profilePath toPath:[dir stringByAppendingPathComponent:@"profile.mobileprovision"] error:nil]) {
        [fm removeItemAtPath:dir error:nil];
        return nil;
    }
    NSDate *certExpire = [self dateFromASN1TimeString:p12Info[@"notAfter"]];
    NSDate *profExpire = profileInfo[@"expire"];
    NSDictionary *meta = @{
        @"id": certId,
        @"note": note ?: @"",
        @"added": @([[NSDate date] timeIntervalSince1970]),
        @"cn": p12Info[@"cn"] ?: @"",
        @"serial": p12Info[@"serial"] ?: @"",
        @"team": ([p12Info[@"teamId"] length] ? p12Info[@"teamId"] : (profileInfo[@"team"] ?: @"")),
        @"certExpire": @([certExpire timeIntervalSince1970]),
        @"profName": profileInfo[@"name"] ?: @"",
        @"profAppId": profileInfo[@"appId"] ?: @"",
        @"profExpire": @([profExpire timeIntervalSince1970]),
        @"profDevices": profileInfo[@"devices"] ?: @0,
        @"profUDIDs": profileInfo[@"udids"] ?: @[],
        @"profAllDevices": profileInfo[@"allDevices"] ?: @NO,
        @"certType": [profileInfo[@"allDevices"] boolValue] ? @"enterprise" : @"personal",
    };
    NSData *metaData = [NSJSONSerialization dataWithJSONObject:meta options:0 error:nil];
    if (![metaData writeToFile:[dir stringByAppendingPathComponent:@"meta.json"] atomically:YES]) {
        [fm removeItemAtPath:dir error:nil];
        return nil;
    }
    [self setPassword:password forCert:certId];
    return meta;
}

+ (void)deleteCert:(NSString *)certId {
    [[NSFileManager defaultManager] removeItemAtPath:[self dirForCert:certId] error:nil];
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKeychainService,
        (__bridge id)kSecAttrAccount: certId,
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
}

+ (void)updateNote:(NSString *)note forCert:(NSString *)certId {
    NSDictionary *old = [self certWithId:certId];
    if (!old) return;
    NSMutableDictionary *meta = [old mutableCopy];
    meta[@"note"] = note ?: @"";
    NSData *data = [NSJSONSerialization dataWithJSONObject:meta options:0 error:nil];
    [data writeToFile:[[self dirForCert:certId] stringByAppendingPathComponent:@"meta.json"] atomically:YES];
}

+ (void)setPassword:(NSString *)password forCert:(NSString *)certId {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKeychainService,
        (__bridge id)kSecAttrAccount: certId,
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
    if (!password) return;
    NSMutableDictionary *item = [query mutableCopy];
    item[(__bridge id)kSecValueData] = [password dataUsingEncoding:NSUTF8StringEncoding];
    item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    SecItemAdd((__bridge CFDictionaryRef)item, NULL);
}

+ (NSString *)passwordForCert:(NSString *)certId {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKeychainService,
        (__bridge id)kSecAttrAccount: certId,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess || !result) return nil;
    NSData *data = (__bridge_transfer NSData *)result;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

+ (NSString *)p12PathForCert:(NSString *)certId {
    return [[self dirForCert:certId] stringByAppendingPathComponent:@"cert.p12"];
}

+ (NSString *)profilePathForCert:(NSString *)certId {
    return [[self dirForCert:certId] stringByAppendingPathComponent:@"profile.mobileprovision"];
}

+ (NSInteger)daysLeftForCert:(NSDictionary *)cert {
    NSTimeInterval certExp = [cert[@"certExpire"] doubleValue];
    NSTimeInterval profExp = [cert[@"profExpire"] doubleValue];
    NSTimeInterval eff = MIN(certExp, profExp);
    NSTimeInterval left = eff - [[NSDate date] timeIntervalSince1970];
    return (NSInteger)floor(left / 86400.0);
}

+ (NSString *)thisDeviceUDID {
    NSString *cached = [[NSUserDefaults standardUserDefaults] stringForKey:@"thisDeviceUDID"];
    if (cached.length) return cached;
    NSString *path = [[NSBundle mainBundle] pathForResource:@"embedded" ofType:@"mobileprovision"];
    if (!path) return nil;
    NSDictionary *info = [self parseProfileAtPath:path];
    if (!info || [info[@"allDevices"] boolValue]) return nil; // 企业签的应用没有设备列表
    NSArray *udids = [info[@"udids"] isKindOfClass:[NSArray class]] ? info[@"udids"] : @[];
    if (udids.count == 1) {
        NSString *udid = udids.firstObject;
        [[NSUserDefaults standardUserDefaults] setObject:udid forKey:@"thisDeviceUDID"];
        return udid;
    }
    return nil; // 多台设备时分不清哪台是本机
}

+ (void)setThisDeviceUDID:(NSString *)udid manual:(BOOL)manual {
    if (!udid.length) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setObject:udid forKey:@"thisDeviceUDID"];
    [d setBool:manual forKey:@"thisDeviceUDIDManual"];
}

+ (BOOL)thisDeviceUDIDIsManual {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"thisDeviceUDIDManual"];
}

+ (void)clearThisDeviceUDID {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d removeObjectForKey:@"thisDeviceUDID"];
    [d removeObjectForKey:@"thisDeviceUDIDManual"];
}

+ (NSString *)scopeForCert:(NSDictionary *)cert {
    if ([cert[@"certType"] isEqualToString:@"enterprise"]) return @"any";
    NSString *udid = [self thisDeviceUDID];
    if (!udid.length) return @"unknown";
    NSArray *udids = [cert[@"profUDIDs"] isKindOfClass:[NSArray class]] ? cert[@"profUDIDs"] : @[];
    return [udids containsObject:udid] ? @"local" : @"other";
}

@end
