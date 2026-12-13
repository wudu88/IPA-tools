#import "SignRunner.h"
#import "CertStore.h"
#import "SignedStore.h"
#import "zs_bridge.h"

static BOOL UseEn(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"]; }
static NSString *CL(NSString *zh, NSString *en) { return UseEn() ? en : zh; }
static NSString *CertDisplayName(NSDictionary *cert) {
    return [cert[@"note"] length] ? cert[@"note"] : cert[@"cn"];
}
static NSString *SanitizeName(NSString *s) {
    NSString *t = [[s componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:"]] componentsJoinedByString:@"_"];
    return t.length ? t : @"cert";
}
static NSString *ErrorText(NSString *code) {
    if ([code isEqualToString:@"init"]) return CL(@"证书初始化失败（密码不对或证书/描述文件有问题）", @"Certificate init failed (wrong password or bad cert/profile)");
    if ([code isEqualToString:@"unzip"]) return CL(@"解压 IPA 失败", @"Failed to unzip the IPA");
    if ([code isEqualToString:@"sign"]) return CL(@"签名失败", @"Signing failed");
    if ([code isEqualToString:@"payload"]) return CL(@"IPA 结构异常（找不到 Payload）", @"Bad IPA structure (no Payload)");
    if ([code isEqualToString:@"archive"]) return CL(@"打包失败", @"Failed to package the output");
    return code;
}

// NSArray<NSString*> → C 字符串数组（字符串对象放进 keepAlive 保活），空数组返回 NULL
static const char **CStringArray(NSArray<NSString *> *arr, NSMutableArray *keepAlive) {
    if (!arr.count) return NULL;
    const char **c = (const char **)malloc(sizeof(const char *) * arr.count);
    for (NSUInteger i = 0; i < arr.count; i++) {
        [keepAlive addObject:arr[i]];
        c[i] = arr[i].UTF8String;
    }
    return c;
}

@implementation SignRunner

+ (void)signIPAAtPath:(NSString *)ipaPath
           sourceName:(NSString *)sourceName
              certIds:(NSArray<NSString *> *)certIds
           pluginPlan:(NSDictionary *)plan
                  log:(void (^)(NSString *))log
           completion:(void (^)(NSInteger, NSInteger, NSArray<NSDictionary *> *))completion {
    [self signIPAAtPath:ipaPath sourceName:sourceName certIds:certIds pluginPlan:plan
           origBundleId:nil log:log completion:completion];
}

+ (void)signIPAAtPath:(NSString *)ipaPath
           sourceName:(NSString *)sourceName
              certIds:(NSArray<NSString *> *)certIds
           pluginPlan:(NSDictionary *)plan
         origBundleId:(NSString *)origBundleId
                  log:(void (^)(NSString *))log
           completion:(void (^)(NSInteger, NSInteger, NSArray<NSDictionary *> *))completion {
    void (^emit)(NSString *) = ^(NSString *line) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (log) log(line); });
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // 按证书列表的顺序签
        NSMutableArray<NSDictionary *> *targets = [NSMutableArray array];
        for (NSDictionary *c in [CertStore allCerts]) {
            if ([certIds containsObject:c[@"id"]]) [targets addObject:c];
        }
        NSString *base = [sourceName stringByDeletingPathExtension];
        if (!base.length) base = @"App";
        NSFileManager *fm = [NSFileManager defaultManager];
        // 签名暂存也进专用缓存区（Library/Caches/IPACache），成品登记进应用库后这里的副本随缓存区一起清
        NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
        NSString *stageDir = [[caches stringByAppendingPathComponent:@"IPACache"] stringByAppendingPathComponent:@"sign_stage"];
        [fm removeItemAtPath:stageDir error:nil];
        [fm createDirectoryAtPath:stageDir withIntermediateDirectories:YES attributes:nil error:nil];

        // 插件方案的 C 参数（整个批次共用）
        NSMutableArray *keepAlive = [NSMutableArray array];
        const char **injectC = CStringArray(plan[@"inject"], keepAlive);
        const char **fwC = CStringArray(plan[@"frameworks"], keepAlive);
        const char **toRootC = CStringArray(plan[@"toRoot"], keepAlive);
        const char **toFwC = CStringArray(plan[@"toFrameworks"], keepAlive);
        const char **removeC = CStringArray(plan[@"remove"], keepAlive);
        const char **stripC = CStringArray(plan[@"strip"], keepAlive);
        int injectN = (int)[plan[@"inject"] count];
        int fwN = (int)[plan[@"frameworks"] count];
        int toRootN = (int)[plan[@"toRoot"] count];
        int toFwN = (int)[plan[@"toFrameworks"] count];
        int removeN = (int)[plan[@"remove"] count];
        int stripN = (int)[plan[@"strip"] count];

        NSInteger okCount = 0;
        NSMutableArray<NSDictionary *> *metas = [NSMutableArray array];
        for (NSDictionary *cert in targets) {
            NSString *disp = CertDisplayName(cert);
            emit([NSString stringWithFormat:CL(@"正在用「%@」签名…", @"Signing with %@…"), disp]);
            NSString *notePart = [cert[@"note"] length] ? cert[@"note"] : (cert[@"team"] ?: @"");
            NSString *outName = [NSString stringWithFormat:@"%@_%@.ipa", SanitizeName(base), SanitizeName(notePart)];
            NSString *outPath = [stageDir stringByAppendingPathComponent:outName];
            NSString *password = [CertStore passwordForCert:cert[@"id"]] ?: @"";
            char errBuf[64] = {0};
            // 签名从不改应用 ID（与其他签名工具一致）：桥接层不传任何目标 ID，
            // 描述文件的授权原样签入，包内 ID 是什么签完还是什么
            int rc = zs_sign_ipa(ipaPath.UTF8String,
                                 [CertStore p12PathForCert:cert[@"id"]].UTF8String,
                                 password.UTF8String,
                                 [CertStore profilePathForCert:cert[@"id"]].UTF8String,
                                 outPath.UTF8String,
                                 injectC, injectN, fwC, fwN,
                                 toRootC, toRootN, toFwC, toFwN,
                                 removeC, removeN, stripC, stripN,
                                 errBuf, sizeof(errBuf));
            if (rc == 0) {
                NSDictionary *meta = [SignedStore addSignedFromPath:outPath sourceName:sourceName cert:cert sourceIPA:ipaPath origBundleId:origBundleId];
                if (meta) {
                    okCount++;
                    [metas addObject:meta];
                    unsigned long long size = [meta[@"size"] unsignedLongLongValue];
                    emit([NSString stringWithFormat:CL(@"✓ 成功：%@（%.1f MB），已存到「应用库」", @"✓ Done: %@ (%.1f MB), saved to Library"), outName, size / 1000000.0]);
                } else {
                    emit(CL(@"✗ 失败：保存成品出错", @"✗ Failed to save the signed package"));
                }
            } else {
                emit([NSString stringWithFormat:CL(@"✗ 失败：%@", @"✗ Failed: %@"), ErrorText([NSString stringWithUTF8String:errBuf])]);
            }
            [fm removeItemAtPath:outPath error:nil];
        }
        if (injectC) free((void *)injectC);
        if (fwC) free((void *)fwC);
        if (toRootC) free((void *)toRootC);
        if (toFwC) free((void *)toFwC);
        if (removeC) free((void *)removeC);
        if (stripC) free((void *)stripC);
        [fm removeItemAtPath:stageDir error:nil];
        emit([NSString stringWithFormat:CL(@"签名完成：成功 %ld / 共 %ld", @"Signing done: %ld of %ld succeeded"), (long)okCount, (long)targets.count]);
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(okCount, (NSInteger)targets.count, metas); });
    });
}

@end
