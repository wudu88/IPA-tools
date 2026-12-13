#import "SceneDelegate.h"
#import "ShareDomainConfigViewController.h"
#import "ViewController.h"
#import "CertViewController.h"
#import "SignedViewController.h"
#import "SourcesViewController.h"
#import "LogStore.h"
#include "zip.h"

// 二期/三期页面的占位页：居中一行说明文字
@interface ComingSoonViewController : UIViewController
@property (nonatomic, copy) NSString *message;
@end

@implementation ComingSoonViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    UILabel *l = [[UILabel alloc] init];
    l.text = self.message;
    l.textColor = [UIColor secondaryLabelColor];
    l.font = [UIFont systemFontOfSize:16];
    l.textAlignment = NSTextAlignmentCenter;
    l.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:l];
    [NSLayoutConstraint activateConstraints:@[
        [l.centerXAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerXAnchor],
        [l.centerYAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerYAnchor],
    ]];
}
@end

@implementation SceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    // 冷启动从分享打开：必须在建界面（触发启动清理）之前置位，
    // 否则后台清理会删掉随后复制进来的分享文件，跳转过来却不导入
    if (connectionOptions.URLContexts.count)
        [ViewController setShareImportActive:YES];
    UIWindowScene *windowScene = (UIWindowScene *)scene;
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
    BOOL en = [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"];

    ViewController *vc = [[ViewController alloc] init];
    UINavigationController *nav0 = [[UINavigationController alloc] initWithRootViewController:vc];
    nav0.navigationBar.prefersLargeTitles = YES;
    nav0.tabBarItem = [[UITabBarItem alloc] initWithTitle:en ? @"Modify" : @"修改"
                                                    image:[UIImage systemImageNamed:@"wrench.and.screwdriver"]
                                                      tag:0];

    CertViewController *cert = [[CertViewController alloc] init];
    UINavigationController *nav1 = [[UINavigationController alloc] initWithRootViewController:cert];
    nav1.navigationBar.prefersLargeTitles = YES;
    nav1.tabBarItem = [[UITabBarItem alloc] initWithTitle:en ? @"Certificates" : @"证书"
                                                    image:[UIImage systemImageNamed:@"checkmark.seal"]
                                                      tag:2];

    SignedViewController *signedVC = [[SignedViewController alloc] init];
    UINavigationController *nav2 = [[UINavigationController alloc] initWithRootViewController:signedVC];
    nav2.navigationBar.prefersLargeTitles = YES;
    nav2.tabBarItem = [[UITabBarItem alloc] initWithTitle:en ? @"Library" : @"应用库"
                                                    image:[UIImage systemImageNamed:@"doc.text"]
                                                      tag:1];

    SourcesViewController *sourcesVC = [[SourcesViewController alloc] init];
    UINavigationController *nav3 = [[UINavigationController alloc] initWithRootViewController:sourcesVC];
    nav3.navigationBar.prefersLargeTitles = YES;
    nav3.tabBarItem = [[UITabBarItem alloc] initWithTitle:en ? @"Discover" : @"发现"
                                                    image:[UIImage systemImageNamed:@"safari"]
                                                      tag:3];

    UITabBarController *tab = [[UITabBarController alloc] init];
    tab.viewControllers = @[nav0, nav2, nav1, nav3]; // 修改 / 应用库 / 证书 / 发现
    self.window.rootViewController = tab;
    [self.window makeKeyAndVisible];
    if (connectionOptions.URLContexts.count) {
        NSSet<UIOpenURLContext *> *ctx = connectionOptions.URLContexts;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self handleIncomingURLContexts:ctx];
        });
    }
}


// zip 嗅探：含 Payload/*.app → IPA（3）；含 p12/mobileprovision → 证书包（1）；
// 含 dylib/meta.json → 插件包（2）；都不是 → 0
// 证书/插件两种都含时优先证书（证书 zip 是本 app 导出的格式，插件 zip 不会带 p12）
- (int)classifyZipAtURL:(NSURL *)url {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    struct zip_t *zip = zip_open(url.path.UTF8String, 0, 'r');
    if (!zip) {
        if (scoped) [url stopAccessingSecurityScopedResource];
        return 0;
    }
    BOOL hasCert = NO, hasPlugin = NO, hasApp = NO;
    NSInteger total = zip_entries_total(zip);
    for (NSInteger i = 0; i < total; i++) {
        if (zip_entry_openbyindex(zip, (size_t)i) < 0) continue;
        const char *nm = zip_entry_name(zip);
        NSString *name = nm ? [NSString stringWithUTF8String:nm] : @"";
        NSString *ext = name.pathExtension.lowercaseString;
        if ([name hasPrefix:@"Payload/"] && [name containsString:@".app/"]) hasApp = YES;
        else if ([ext isEqualToString:@"p12"] || [ext isEqualToString:@"pfx"] ||
            [ext isEqualToString:@"mobileprovision"]) hasCert = YES;
        else if ([ext isEqualToString:@"dylib"] ||
                 [name.lastPathComponent isEqualToString:@"meta.json"]) hasPlugin = YES;
        zip_entry_close(zip);
        if (hasApp) break;
    }
    zip_close(zip);
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (hasApp) return 3;
    return hasCert ? 1 : (hasPlugin ? 2 : 0);
}

// 无后缀/未知后缀文件按内容识别（聊天框三点分享传过来的文件常丢后缀，
// 只认扩展名会跳转过来却不导入）。返回分流类别 + 应补的扩展名：
// 类别 1=证书 2=插件 3=IPA，0=认不出。
- (int)sniffFileAtURL:(NSURL *)url ext:(NSString **)outExt {
    if (outExt) *outExt = nil;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:url.path];
    NSData *head = [fh readDataOfLength:16];
    [fh closeFile];
    unsigned long long size = [[[NSFileManager defaultManager]
        attributesOfItemAtPath:url.path error:nil] fileSize];
    if (scoped) [url stopAccessingSecurityScopedResource];
    const unsigned char *b = (const unsigned char *)head.bytes;
    if (head.length < 4) return 0;
    // ZIP 家族（IPA/证书包/插件包都是 zip）：看包内结构
    if (b[0] == 'P' && b[1] == 'K' &&
        ((b[2] == 3 && b[3] == 4) || (b[2] == 5 && b[3] == 6) || (b[2] == 7 && b[3] == 8))) {
        int z = [self classifyZipAtURL:url];
        if (z == 3) { if (outExt) *outExt = @"ipa"; return 3; }
        if (z == 1) { if (outExt) *outExt = @"zip"; return 1; }
        if (outExt) *outExt = @"zip";
        return 2; // 插件包或认不出的 zip，交插件页报错（与 .zip 旧行为一致）
    }
    // deb 是 ar 归档
    if (head.length >= 8 && memcmp(b, "!<arch>\n", 8) == 0) {
        if (outExt) *outExt = @"deb";
        return 2;
    }
    // Mach-O（32/64 位、大小端、fat/fat64）→ dylib 插件
    static const unsigned char macho[][4] = {
        {0xFE, 0xED, 0xFA, 0xCF}, {0xCF, 0xFA, 0xED, 0xFE},
        {0xFE, 0xED, 0xFA, 0xCE}, {0xCE, 0xFA, 0xED, 0xFE},
        {0xCA, 0xFE, 0xBA, 0xBE}, {0xCA, 0xFE, 0xBA, 0xBF},
    };
    for (size_t i = 0; i < sizeof(macho) / sizeof(macho[0]); i++) {
        if (memcmp(b, macho[i], 4) == 0) {
            if (outExt) *outExt = @"dylib";
            return 2;
        }
    }
    // p12 与 mobileprovision 都是 DER 序列（0x30 开头）且体积小；
    // 具体是哪种由证书页 classifyFile 再按内容分（先试解析描述文件）
    if (b[0] == 0x30 && size > 0 && size < 5 * 1024 * 1024) {
        if (outExt) *outExt = @"p12";
        return 1;
    }
    return 0;
}

// 分享文件先复制成本地副本再分流。副本放 Library/Caches/ShareImport，
// 不放 NSTemporaryDirectory：启动清理会整清临时区，冷启动分享时副本
// 可能还没被下游读走就被删（能选、跳转过来却不导入的一个根因）。
// 复制走 NSFileCoordinator：文件 App「最近项目」/iCloud 等提供方的大文件
// 可能还没下载到本地（占位文件），直接 copyItem 会失败或拿到不完整文件，
// 协调读取会先让提供方把文件物化下载完——小文件多半已在本地所以一直正常，
// 大文件不行正是这个差别。
- (NSURL *)localCopyOfURL:(NSURL *)url {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
                      stringByAppendingPathComponent:@"ShareImport"];
    [fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
    // 顺手清掉一小时前的旧分享副本（本次批次的都是新的，不会误删）
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-3600];
    for (NSString *item in [fm contentsOfDirectoryAtPath:root error:nil]) {
        NSString *pp = [root stringByAppendingPathComponent:item];
        NSDate *mod = [fm attributesOfItemAtPath:pp error:nil].fileModificationDate;
        if (mod && [mod compare:cutoff] == NSOrderedAscending)
            [fm removeItemAtPath:pp error:nil];
    }
    NSString *dir = [root stringByAppendingPathComponent:
                     [@"shareimp-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    // iCloud 等 ubiquitous 占位文件先触发下载并等物化完成（本方法在后台队列跑），
    // 否则协调复制可能拿到占位文件/直接失败——大文件在「最近项目」里常是占位状态
    NSNumber *isUbiquitous = nil;
    [url getResourceValue:&isUbiquitous forKey:NSURLIsUbiquitousItemKey error:nil];
    if (isUbiquitous.boolValue) {
        NSString *status = nil;
        [url getResourceValue:&status forKey:NSURLUbiquitousItemDownloadingStatusKey error:nil];
        if (![status isEqualToString:NSURLUbiquitousItemDownloadingStatusCurrent]) {
            [LogStore append:[NSString stringWithFormat:@"分享文件未下载到本地，等待下载：%@", url.lastPathComponent]];
            [fm startDownloadingUbiquitousItemAtURL:url error:nil];
            for (int i = 0; i < 240; i++) { // 最多等 120 秒
                [NSThread sleepForTimeInterval:0.5];
                status = nil;
                [url getResourceValue:&status forKey:NSURLUbiquitousItemDownloadingStatusKey error:nil];
                if ([status isEqualToString:NSURLUbiquitousItemDownloadingStatusCurrent]) break;
            }
        }
    }
    NSString *name = url.lastPathComponent.length ? url.lastPathComponent : @"file";
    NSString *dest = [dir stringByAppendingPathComponent:name];
    NSURL *destURL = [NSURL fileURLWithPath:dest];
    __block BOOL ok = NO;
    __block NSError *copyErr = nil;
    NSFileCoordinator *coord = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    NSError *coordErr = nil;
    [coord coordinateReadingItemAtURL:url options:0 error:&coordErr
        byAccessor:^(NSURL *newURL) {
            ok = [fm copyItemAtURL:newURL toURL:destURL error:&copyErr];
        }];
    if (!ok) {
        // 协调失败时再直拷一次兜底（本地文件协调一般不会失败）
        NSError *err2 = nil;
        ok = [fm copyItemAtURL:url toURL:destURL error:&err2];
        if (!ok)
            [LogStore append:[NSString stringWithFormat:
                @"分享文件复制失败：%@（%@）", url.lastPathComponent,
                (copyErr ?: coordErr ?: err2).localizedDescription ?: @"未知错误"]];
    }
    if (ok) {
        unsigned long long sz = [fm attributesOfItemAtPath:dest error:nil].fileSize;
        [LogStore append:[NSString stringWithFormat:
            @"分享文件已复制：%@（%.1f MB）", name, sz / 1048576.0]];
    }
    return ok ? destURL : nil;
}

// 本地副本补/换扩展名（无后缀嗅探认出类型后，下游按扩展名判断）
- (NSURL *)renameCopy:(NSURL *)copy ext:(NSString *)ext {
    if ([copy.pathExtension.lowercaseString isEqualToString:ext]) return copy;
    NSString *base = [copy.lastPathComponent stringByDeletingPathExtension];
    if (!base.length) base = @"file";
    NSString *dest = [copy.path.stringByDeletingLastPathComponent
                      stringByAppendingPathComponent:[base stringByAppendingPathExtension:ext]];
    NSError *err = nil;
    BOOL ok = [[NSFileManager defaultManager] moveItemAtPath:copy.path toPath:dest error:&err];
    return ok ? [NSURL fileURLWithPath:dest] : copy;
}

// 系统分享页 / 「打开方式」传入的文件，按类型分流：
// IPA → 修改页载入；p12/pfx/mobileprovision/证书 zip → 证书页导入；
// dylib/deb/插件 zip → 修改页打开插件页导入。认不出的 zip 也交插件页报错提示。
- (void)handleIncomingURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    [ViewController setShareImportActive:YES]; // 拦住可能还在跑的启动清理
    // 回调当下先 startAccessing 拿到安全作用域权限并持有 URL，
    // 复制/嗅探放后台队列做：大文件同步复制堵主线程会卡住界面甚至被系统杀，
    // 小文件没事、大文件不导入。权限持有到复制完成再 stop。
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    NSMutableArray<NSNumber *> *scopedFlags = [NSMutableArray array];
    for (UIOpenURLContext *ctx in contexts) {
        NSURL *url = ctx.URL;
        if (!url.isFileURL) continue;
        NSString *ext = url.pathExtension.lowercaseString;
        [LogStore append:[NSString stringWithFormat:
            @"收到分享文件：%@（后缀 %@，原地打开 %@）", url.lastPathComponent,
            ext.length ? ext : @"无", ctx.options.openInPlace ? @"是" : @"否"]];
        [urls addObject:url];
        [scopedFlags addObject:@([url startAccessingSecurityScopedResource])];
    }
    if (!urls.count) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSURL *> *ipas = [NSMutableArray array];
        NSMutableArray<NSURL *> *certs = [NSMutableArray array];
        NSMutableArray<NSURL *> *plugins = [NSMutableArray array];
        NSMutableArray<NSURL *> *pems = [NSMutableArray array];
        BOOL copyFailed = NO;
        for (NSUInteger i = 0; i < urls.count; i++) {
            NSURL *url = urls[i];
            // 先协调复制成本地副本（大文件占位物化），再对副本分类/嗅探
            NSURL *copy = [self localCopyOfURL:url];
            if (scopedFlags[i].boolValue) [url stopAccessingSecurityScopedResource];
            if (!copy) { copyFailed = YES; continue; }
            // 关掉原地打开后系统会把分享文件拷进 Documents/Inbox，副本已安全落盘，
            // 删掉 Inbox 原件防大文件堆积（只删自己沙盒 Inbox 里的）
            if ([url.path containsString:@"/Documents/Inbox/"])
                [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
            NSString *ext = copy.pathExtension.lowercaseString;
            BOOL known = [ext isEqualToString:@"pem"] || [ext isEqualToString:@"crt"] ||
                [ext isEqualToString:@"cer"] || [ext isEqualToString:@"key"] ||
                [ext isEqualToString:@"ipa"] || [ext isEqualToString:@"p12"] ||
                [ext isEqualToString:@"pfx"] || [ext isEqualToString:@"mobileprovision"] ||
                [ext isEqualToString:@"dylib"] || [ext isEqualToString:@"deb"] ||
                [ext isEqualToString:@"zip"];
            if (known) {
                if ([ext isEqualToString:@"pem"] || [ext isEqualToString:@"crt"] ||
                    [ext isEqualToString:@"cer"] || [ext isEqualToString:@"key"]) [pems addObject:copy];
                else if ([ext isEqualToString:@"ipa"]) [ipas addObject:copy];
                else if ([ext isEqualToString:@"p12"] || [ext isEqualToString:@"pfx"] ||
                         [ext isEqualToString:@"mobileprovision"]) [certs addObject:copy];
                else if ([ext isEqualToString:@"dylib"] || [ext isEqualToString:@"deb"])
                    [plugins addObject:copy];
                else { // zip：看包内结构
                    int z = [self classifyZipAtURL:copy];
                    if (z == 3) [ipas addObject:[self renameCopy:copy ext:@"ipa"]];
                    else if (z == 1) [certs addObject:copy];
                    else [plugins addObject:copy];
                }
            } else {
                // PEM 内容（证书链/私钥）→ 域名直达配置
                NSData *head = [[NSFileHandle fileHandleForReadingAtPath:copy.path] readDataOfLength:65536];
                NSString *headStr = head ? [[NSString alloc] initWithData:head encoding:NSUTF8StringEncoding] : nil;
                if ([headStr containsString:@"BEGIN CERTIFICATE"] || [headStr containsString:@"PRIVATE KEY"]) {
                    [pems addObject:copy];
                    continue;
                }
                // 无后缀/未知后缀：按内容识别，补后缀再分流
                NSString *sniffExt = nil;
                int kind = [self sniffFileAtURL:copy ext:&sniffExt];
                if (!kind || !sniffExt) continue;
                copy = [self renameCopy:copy ext:sniffExt];
                [LogStore append:[NSString stringWithFormat:
                    @"分享文件无后缀，按内容识别为 .%@：%@", sniffExt, url.lastPathComponent]];
                if (kind == 3) [ipas addObject:copy];
                else if (kind == 1) [certs addObject:copy];
                else [plugins addObject:copy];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self routeSharedIPAs:ipas certs:certs plugins:plugins pems:pems copyFailed:copyFailed];
        });
    });
}

// 分享文件复制/分类完成（主线程）：分流到对应页面；认不出/复制失败明确提示
- (void)routeSharedIPAs:(NSArray<NSURL *> *)ipas certs:(NSArray<NSURL *> *)certs
                plugins:(NSArray<NSURL *> *)plugins pems:(NSArray<NSURL *> *)pems
             copyFailed:(BOOL)copyFailed {
    BOOL sawFile = YES;
    UITabBarController *tab = (UITabBarController *)self.window.rootViewController;
    if (!ipas.count && !certs.count && !plugins.count && !pems.count) {
        // 声明了 public.data 后分享页对通用文件也会列出本 app；
        // 认不出的文件明确提示，不要静默无反应
        if (sawFile) {
            [LogStore append:@"分享文件无法识别，未导入"];
            dispatch_async(dispatch_get_main_queue(), ^{
                BOOL en = [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"];
                UIAlertController *a = [UIAlertController
                    alertControllerWithTitle:copyFailed
                        ? (en ? @"Import Failed" : @"导入失败")
                        : (en ? @"Unrecognized File" : @"无法识别的文件")
                    message:copyFailed
                        ? (en ? @"Could not copy the shared file. Save it to Files first, then share it again."
                              : @"分享文件复制失败。请先把文件保存到「文件」App，再重新分享导入。")
                        : (en ? @"This file is not an IPA, certificate or plugin package."
                              : @"该文件不是 IPA、证书或插件包，无法导入处理。")
                    preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:en ? @"OK" : @"好"
                    style:UIAlertActionStyleDefault handler:nil]];
                UIViewController *host = tab.presentedViewController ?: tab;
                [host presentViewController:a animated:YES completion:nil];
            });
        }
        return;
    }
    // 有弹窗开着时先关掉、等关完再分流，免得导入的弹窗/页面被顶掉
    void (^route)(void) = ^{
        // 一次只处理一类（分享页通常单文件）：证书 > 插件 > IPA，
        // 避免多类同时弹框互相打架；同类多个文件一起导入
        if (pems.count) {
            [ShareDomainConfigViewController presentFrom:tab importedPEMFiles:pems];
            return;
        }
        if (certs.count) {
            UINavigationController *nav = tab.viewControllers[2]; // 证书
            CertViewController *cert = (CertViewController *)nav.viewControllers.firstObject;
            if (![cert isKindOfClass:[CertViewController class]]) return;
            [nav popToRootViewControllerAnimated:NO];
            tab.selectedIndex = 2;
            [cert importFilesAtURLs:certs];
            return;
        }
        UINavigationController *nav = tab.viewControllers.firstObject; // 修改
        ViewController *vc = (ViewController *)nav.viewControllers.firstObject;
        if (![vc isKindOfClass:[ViewController class]]) return;
        [nav popToRootViewControllerAnimated:NO];
        tab.selectedIndex = 0;
        [vc loadViewIfNeeded];
        if (plugins.count) {
            [vc importPluginFilesAtURLs:plugins];
            return;
        }
        [vc loadIPAFromURL:ipas.firstObject];
    };
    if (tab.presentedViewController)
        [tab dismissViewControllerAnimated:NO completion:route];
    else
        route();
}

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts {
    [self handleIncomingURLContexts:URLContexts];
}

@end
