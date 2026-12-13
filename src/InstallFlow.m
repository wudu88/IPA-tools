#import "InstallFlow.h"
#import "InstallServer.h"
#import "SignedStore.h"
#import "ShareDomainConfig.h"
#import "ShareDomainConfigViewController.h"
#import "LogStore.h"
#import "CertStore.h"
#import "CertPickViewController.h"
#import "SignRunner.h"
#import <CoreImage/CoreImage.h>
#import <Security/Security.h>
#import <stdlib.h>

static BOOL UseEn(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"]; }
static NSString *CL(NSString *zh, NSString *en) { return UseEn() ? en : zh; }

// 安装界面显示的版本行：版本号（构建号），缺哪项显示哪项，都没有返回空串
static NSString *VersionLine(NSDictionary *item) {
    NSString *ver = item[@"version"];
    NSString *build = item[@"build"];
    if ([ver length] && [build length] && ![ver isEqualToString:build])
        return [NSString stringWithFormat:CL(@"版本 %@（%@）", @"Version %@ (%@)"), ver, build];
    if ([ver length]) return [NSString stringWithFormat:CL(@"版本 %@", @"Version %@"), ver];
    if ([build length]) return [NSString stringWithFormat:CL(@"构建 %@", @"Build %@"), build];
    return @"";
}

static void ShowAlert(UIViewController *host, NSString *title, NSString *message) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:message
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"好", @"OK") style:UIAlertActionStyleDefault handler:nil]];
    [host presentViewController:ac animated:YES completion:nil];
}

#pragma mark - 本机安装进度面板

@interface InstallProgressViewController : UIViewController
- (instancetype)initWithItem:(NSDictionary *)item;
- (void)beginInstall;
@end

@interface InstallProgressViewController ()
@property (nonatomic, strong) NSDictionary *item;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *versionLabel;
@property (nonatomic, strong) UIProgressView *progress;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, strong) UIButton *deleteButton;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, assign) NSTimeInterval startAt;
@property (nonatomic, assign) long long lastServed;
@property (nonatomic, assign) NSTimeInterval lastProgressAt;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, assign) NSInteger triggerAttempts;
@property (nonatomic, assign) NSTimeInterval lastTriggerAt;
@property (nonatomic, assign) BOOL preflightFailed;
@property (nonatomic, assign) UIBackgroundTaskIdentifier bgTask;
@end

@implementation InstallProgressViewController

- (instancetype)initWithItem:(NSDictionary *)item {
    self = [super init];
    if (self) {
        _item = item;
        _bgTask = UIBackgroundTaskInvalid;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.title = CL(@"本机安装", @"Install on This Device");

    self.iconView = [[UIImageView alloc] init];
    self.iconView.layer.cornerRadius = 14;
    self.iconView.layer.masksToBounds = YES;
    self.iconView.contentMode = UIViewContentModeScaleAspectFill;
    NSString *iconPath = [SignedStore iconPathForSigned:self.item];
    if (iconPath) self.iconView.image = [UIImage imageWithContentsOfFile:iconPath];
    [self.view addSubview:self.iconView];

    self.nameLabel = [[UILabel alloc] init];
    self.nameLabel.font = [UIFont boldSystemFontOfSize:19];
    self.nameLabel.textAlignment = NSTextAlignmentCenter;
    self.nameLabel.numberOfLines = 2;
    self.nameLabel.text = self.item[@"appName"] ?: self.item[@"fileName"];
    [self.view addSubview:self.nameLabel];

    self.versionLabel = [[UILabel alloc] init];
    self.versionLabel.font = [UIFont systemFontOfSize:15];
    self.versionLabel.textColor = [UIColor secondaryLabelColor];
    self.versionLabel.textAlignment = NSTextAlignmentCenter;
    self.versionLabel.text = VersionLine(self.item);
    [self.view addSubview:self.versionLabel];
    if (!self.versionLabel.text.length || ![self.item[@"build"] length]) {
        // 老记录可能没存版本号/构建号：后台从包里补读，读到再显示（不挡安装触发）
        NSString *path = [SignedStore filePathForSigned:self.item];
        __weak typeof(self) ws = self;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSDictionary *insp = path ? [SignedStore inspectIPA:path] : nil;
            if (!insp) return;
            NSMutableDictionary *merged = [ws.item mutableCopy] ?: [NSMutableDictionary dictionary];
            if (![merged[@"version"] length]) merged[@"version"] = insp[@"version"];
            if (![merged[@"build"] length]) merged[@"build"] = insp[@"build"];
            NSString *line = VersionLine(merged);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ws && line.length) { ws.versionLabel.text = line; [ws.view setNeedsLayout]; }
            });
        });
    }

    self.progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    [self.view addSubview:self.progress];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.font = [UIFont systemFontOfSize:15];
    self.statusLabel.textColor = [UIColor secondaryLabelColor];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.text = CL(@"正在等待系统开始下载…\n出现安装确认时请点「安装」；下载期间请停留在本应用内。",
                               @"Waiting for the system to start downloading…\nTap Install when prompted, and stay in this app while it downloads.");
    [self.view addSubview:self.statusLabel];

    self.detailLabel = [[UILabel alloc] init];
    self.detailLabel.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
    self.detailLabel.textColor = [UIColor secondaryLabelColor];
    self.detailLabel.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:self.detailLabel];

    self.retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.retryButton setTitle:CL(@"重新发起安装", @"Restart Install") forState:UIControlStateNormal];
    self.retryButton.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    self.retryButton.hidden = YES;
    [self.retryButton addTarget:self action:@selector(beginInstall) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.retryButton];

    // 删除安装文件：只在下载完成后出现（下载中文件还在被系统拉取，不能删），
    // 点后删掉已签名的安装文件（SignedPackages 里的记录连同 IPA），再关闭本页
    self.deleteButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.deleteButton setTitle:CL(@"删除安装文件", @"Delete Install File") forState:UIControlStateNormal];
    [self.deleteButton setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    self.deleteButton.titleLabel.font = [UIFont systemFontOfSize:17];
    self.deleteButton.hidden = YES;
    [self.deleteButton addTarget:self action:@selector(onDeleteInstallFile) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.deleteButton];

    self.closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.closeButton setTitle:CL(@"关闭", @"Close") forState:UIControlStateNormal];
    self.closeButton.titleLabel.font = [UIFont systemFontOfSize:17];
    [self.closeButton addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.closeButton];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = MIN(self.view.bounds.size.width - 48, 420);
    CGFloat cx = self.view.bounds.size.width / 2;
    CGFloat y = self.view.safeAreaInsets.top + 44;
    self.iconView.frame = CGRectMake(cx - 32, y, 64, 64);
    y += 64 + 14;
    self.nameLabel.frame = CGRectMake(cx - w / 2, y, w, 52);
    y += 52;
    CGFloat versionH = self.versionLabel.text.length ? 22 : 0;
    self.versionLabel.frame = CGRectMake(cx - w / 2, y, w, versionH);
    y += versionH + 18;
    self.progress.frame = CGRectMake(cx - w / 2, y, w, 6);
    y += 22;
    self.detailLabel.frame = CGRectMake(cx - w / 2, y, w, 20);
    y += 28;
    self.statusLabel.frame = CGRectMake(cx - w / 2, y, w, 90);
    y += 96;
    self.retryButton.frame = CGRectMake(cx - 90, y, 180, 40);
    CGFloat bottomY = self.view.bounds.size.height - self.view.safeAreaInsets.bottom - 64;
    if (self.deleteButton.hidden) {
        self.closeButton.frame = CGRectMake(cx - 60, bottomY, 120, 44);
    } else {
        // 底部并排：删除安装文件（左）+ 关闭（右），整组居中
        CGFloat deleteW = 170, closeW = 100, gap = 16;
        CGFloat x = cx - (deleteW + gap + closeW) / 2;
        self.deleteButton.frame = CGRectMake(x, bottomY, deleteW, 44);
        self.closeButton.frame = CGRectMake(x + deleteW + gap, bottomY, closeW, 44);
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [UIApplication sharedApplication].idleTimerDisabled = YES; // 下载期间不熄屏，保住前台服务器
    self.bgTask = [[UIApplication sharedApplication] beginBackgroundTaskWithName:@"IPAToolsInstall" expirationHandler:nil];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    [self.timer invalidate];
    self.timer = nil;
    if (self.bgTask != UIBackgroundTaskInvalid) {
        [[UIApplication sharedApplication] endBackgroundTask:self.bgTask];
        self.bgTask = UIBackgroundTaskInvalid;
    }
}

- (void)onClose { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)onDeleteInstallFile {
    NSString *sid = self.item[@"id"];
    if (!sid.length) { [self onClose]; return; }
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"删除安装文件？", @"Delete the install file?")
        message:[NSString stringWithFormat:CL(@"「%@」已签名的安装文件会从应用库里删除，无法恢复。已安装到桌面的应用不受影响。",
                                             @"The signed install file for \"%@\" will be deleted from the library and cannot be recovered. The installed app is not affected."),
                 self.item[@"appName"] ?: self.item[@"fileName"] ?: @""]
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"删除", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [SignedStore deleteSigned:sid];
        [LogStore append:[NSString stringWithFormat:CL(@"安装完成后删除安装文件：%@", @"Deleted install file after install: %@"),
                          ws.item[@"fileName"] ?: sid]];
        [ws onClose];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)beginInstall {
    self.finished = NO;
    self.retryButton.hidden = YES;
    self.deleteButton.hidden = YES;
    [self.view setNeedsLayout];
    self.progress.progress = 0;
    self.detailLabel.text = @"";
    self.statusLabel.text = CL(@"正在等待系统开始下载…\n出现安装确认时请点「安装」；下载期间请停留在本应用内。",
                               @"Waiting for the system to start downloading…\nTap Install when prompted, and stay in this app while it downloads.");
    [[InstallServer shared] resetStatsForPackage:self.item[@"id"]];
    self.startAt = [NSDate timeIntervalSinceReferenceDate];
    self.lastServed = 0;
    self.lastProgressAt = self.startAt;
    self.triggerAttempts = 0;
    self.preflightFailed = NO;
    [self.timer invalidate];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.3 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    [self preflightThenTrigger:NO];
}

// 触发前先自己取一次清单（带 selfcheck 标记，不算系统取清单）：
// 域名解析（VPN/网络）、TLS、本地服务器任何一环断了，系统安装器都是静默不出弹窗，
// 预检能把原因记进日志；预检失败先重启一次安装服务再试，仍失败也照常触发一次
//（系统安装器的解析路径可能与 app 不同），并提前露出重试按钮，不再干等 30 秒
- (void)preflightThenTrigger:(BOOL)isRetryAfterRestart {
    NSString *manifest = [[InstallServer shared] localManifestURLForPackage:self.item[@"id"]];
    NSURL *checkURL = [NSURL URLWithString:[manifest stringByAppendingString:@"?selfcheck=1"]];
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 5;
    cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];
    __weak typeof(self) ws = self;
    [[session dataTaskWithURL:checkURL completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        [session invalidateAndCancel];
        BOOL ok = !err && [(NSHTTPURLResponse *)resp statusCode] == 200 && data.length > 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ws || ws.finished) return;
            if (ok) {
                [LogStore append:@"本机安装预检通过（域名/证书/本地服务正常），触发系统安装"];
                [ws triggerInstall];
                return;
            }
            [LogStore append:[NSString stringWithFormat:@"本机安装预检失败：%@（错误 %ld）%@",
                              err.localizedDescription ?: @"清单无响应", (long)err.code,
                              isRetryAfterRestart ? @"，重启服务后仍失败" : @"，重启安装服务后重试"]];
            if (!isRetryAfterRestart) {
                [[InstallServer shared] stop];
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    BOOL started = [[InstallServer shared] start];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (!ws || ws.finished) return;
                        if (started) [ws preflightThenTrigger:YES];
                        else { ws.preflightFailed = YES; ws.retryButton.hidden = NO; [ws triggerInstall]; }
                    });
                });
            } else {
                ws.preflightFailed = YES;
                ws.retryButton.hidden = NO;
                ws.statusLabel.text = CL(@"安装域名或本地服务暂时连不上（开着 VPN 时更常见）。已再触发一次系统安装；若仍不出弹窗，请关 VPN 或换个网络后点下方重试。",
                                         @"The install domain or local service is unreachable (common with a VPN on). Triggered once more; if no prompt appears, turn off the VPN or switch networks and tap retry below.");
                [ws triggerInstall];
            }
        });
    }] resume];
}

- (void)triggerInstall {
    self.triggerAttempts++;
    self.lastTriggerAt = [NSDate timeIntervalSinceReferenceDate];
    NSString *manifest = [[InstallServer shared] localManifestURLForPackage:self.item[@"id"]];
    // url 参数整体百分号编码，避免系统解析 itms-services 时把清单地址截断/误读
    NSString *enc = [manifest stringByAddingPercentEncodingWithAllowedCharacters:
                     [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"]];
    NSURL *url = [NSURL URLWithString:[@"itms-services://?action=download-manifest&url=" stringByAppendingString:enc]];
    __weak typeof(self) ws = self;
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL success) {
        [LogStore append:[NSString stringWithFormat:@"本机安装触发第 %ld 次：openURL %@",
                          (long)ws.triggerAttempts, success ? @"成功" : @"失败"]];
        if (!success && ws && !ws.finished && ws.triggerAttempts < 3) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ if (ws && !ws.finished) [ws triggerInstall]; });
        }
    }];
}

- (void)tick {
    if (self.finished) return;
    InstallServer *srv = [InstallServer shared];
    NSString *pid = self.item[@"id"];
    NSString *path = [SignedStore filePathForSigned:self.item];
    long long total = path ? (long long)[[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil].fileSize : 0;
    long long served = [srv servedBytesForPackage:pid];
    BOOL started = [srv downloadStartedForPackage:pid];
    NSTimeInterval elapsed = [NSDate timeIntervalSinceReferenceDate] - self.startAt;
    if (total > 0 && served >= total) {
        self.finished = YES;
        self.progress.progress = 1.0;
        self.detailLabel.text = [NSString stringWithFormat:@"%.1f / %.1f MB", total / 1000000.0, total / 1000000.0];
        self.statusLabel.text = CL(@"下载完成，系统正在安装，等待桌面图标加载完成。",
                                    @"Download complete; the system is installing. Wait for the home-screen icon to finish loading.");
        [LogStore append:[NSString stringWithFormat:CL(@"本机安装下载完成：%@", @"Local install download complete: %@"), self.item[@"name"] ?: @""]];
        self.deleteButton.hidden = NO; // 下载完成，底部多出「删除安装文件」
        [self.view setNeedsLayout];
        [self.timer invalidate];
        self.timer = nil;
        return;
    }
    if (served != self.lastServed) {
        self.lastServed = served;
        self.lastProgressAt = [NSDate timeIntervalSinceReferenceDate];
    }
    if (started && total > 0) {
        self.progress.progress = (float)((double)served / (double)total);
        self.detailLabel.text = [NSString stringWithFormat:@"%.1f / %.1f MB · %d%%",
                                 served / 1000000.0, total / 1000000.0, (int)(100.0 * served / total)];
        // 进度长时间不动：多半是上一次安装还在进行、系统忽略了这次重复发起，给出明确提示而不是干等
        if ([NSDate timeIntervalSinceReferenceDate] - self.lastProgressAt > 15) {
            if (self.retryButton.hidden) {
                [LogStore append:[NSString stringWithFormat:CL(@"本机安装下载停滞：%@（%d%%）", @"Local install stalled: %@ (%d%%)"),
                                  self.item[@"name"] ?: @"", (int)(100.0 * served / total)]];
            }
            self.statusLabel.text = CL(@"下载停住了，进度长时间没有变化。\n如果上一次安装还在进行中，请等它装完，不要重复发起；确认没有在装的话，可点下方按钮重新发起。",
                                       @"The download has stalled.\nIf a previous install is still running, wait for it to finish instead of starting again. Otherwise, tap below to restart.");
            self.retryButton.hidden = NO;
        } else {
            self.statusLabel.text = CL(@"正在下载…", @"Downloading…");
        }
    } else if (![srv manifestRequestedForPackage:pid] && self.triggerAttempts > 0 &&
               [NSDate timeIntervalSinceReferenceDate] - self.lastTriggerAt > 8 && self.triggerAttempts < 3) {
        // 系统连清单都没来取 = 弹窗根本没拉起（偶发被系统吞掉），自动再触发，不用用户反复点
        [LogStore append:@"系统未取清单，自动重新触发安装"];
        [self triggerInstall];
    } else if (elapsed > 15) {
        if ([[InstallServer shared] publicCertActive]) {
            self.statusLabel.text = CL(@"系统还没开始下载。可能是这个包的证书不包含本机，或当前网络解析不到安装域名。\n检查后可点下方按钮重试。",
                                       @"The system hasn't started downloading. This package's certificate may not include this device, or the install domain didn't resolve.\nCheck, then tap below to retry.");
        } else {
            self.statusLabel.text = CL(@"系统还没开始下载。可能是信任未开启、或这个包的证书不包含本机。\n检查后可点下方按钮重试。",
                                       @"The system hasn't started downloading. Trust may be off, or this package's certificate doesn't include this device.\nCheck, then tap below to retry.");
        }
        self.retryButton.hidden = NO;
    }
}

@end

#pragma mark - DNSPod 域名直达（其他设备免信任分发）

// 原理：通配符证书（自备，见 ShareConfig.h）。分发时给一个随机子域名临时加一条 A 记录，指向
// 本机当前局域网 IP；对方设备解析这个全新域名（无缓存、即时生效）连过来，TLS 按 SNI
// 命中通配符证书、系统原生信任——对方不用装任何描述文件，扫码点安装即可。
// 停止分发时删除这条记录。令牌只存钥匙串，请求走 HTTPS POST，令牌不进 URL。
static NSString * const kDNSPodService = @"com.du.ipatools.dnspod";

static NSString *DNSPodSavedToken(void) { return [[ShareDomainConfig shared] savedToken]; }
static void DNSPodSaveToken(NSString *token) { [[ShareDomainConfig shared] saveToken:token]; }

// 令牌只来自应用内输入并存于本机钥匙串；开源版不内置任何令牌。
static NSString *DNSPodEffectiveToken(void) {
    return DNSPodSavedToken();
}

static NSString *DNSPodFormEncode(NSString *s) {
    static NSCharacterSet *allowed = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ allowed = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"]; });
    return [s stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

static void DNSPodPost(NSString *action, NSDictionary<NSString *, NSString *> *params, void (^done)(NSDictionary *resp)) {
    NSString *token = DNSPodEffectiveToken();
    if (!token.length) { done(nil); return; }
    NSMutableDictionary *all = [params mutableCopy];
    all[@"login_token"] = token;
    all[@"format"] = @"json";
    NSMutableString *body = [NSMutableString string];
    for (NSString *k in all) {
        if (body.length) [body appendString:@"&"];
        [body appendFormat:@"%@=%@", DNSPodFormEncode(k), DNSPodFormEncode(all[k])];
    }
    NSURL *url = [NSURL URLWithString:[@"https://dnsapi.cn/" stringByAppendingString:action]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    req.timeoutInterval = 15;
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];
    [[session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSDictionary *json = nil;
        if (data) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) json = obj;
        }
        [session invalidateAndCancel];
        dispatch_async(dispatch_get_main_queue(), ^{ done(json); });
    }] resume];
}

static BOOL DNSPodOK(NSDictionary *resp) {
    id st = resp[@"status"];
    return [st isKindOfClass:[NSDictionary class]] && [st[@"code"] isEqualToString:@"1"];
}

static void DNSPodCreateShareRecord(NSString *sub, NSString *ip, void (^done)(NSString *recordId)) {
    DNSPodPost(@"Record.Create", @{@"domain": [ShareDomainConfig shared].domain, @"sub_domain": sub, @"record_type": @"A",
                                   @"record_line": @"默认", @"value": ip, @"ttl": @"600", @"remark": @"IPA工具分发"},
    ^(NSDictionary *resp) {
        NSString *rid = nil;
        if (DNSPodOK(resp)) {
            id rec = resp[@"record"];
            if ([rec isKindOfClass:[NSDictionary class]]) rid = rec[@"id"];
        }
        done(rid);
    });
}

static void DNSPodRemoveShareRecord(NSString *recordId) {
    if (!recordId.length) return;
    DNSPodPost(@"Record.Remove", @{@"domain": [ShareDomainConfig shared].domain, @"record_id": recordId}, ^(NSDictionary *resp) {});
}

static NSString *DNSPodStr(id v) { return [v isKindOfClass:[NSString class]] ? v : nil; }

static BOOL DNSPodIsPrivateIPStr(NSString *v) {
    if ([v isEqualToString:@"127.0.0.1"]) return YES;
    NSArray *p = [v componentsSeparatedByString:@"."];
    if (p.count != 4) return NO;
    NSInteger a = [p[0] integerValue], b = [p[1] integerValue];
    return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
}

// 分发临时记录的主机名形状：d + 8 位小写十六进制
static BOOL DNSPodIsShareName(NSString *name) {
    if (name.length != 9 || ![name hasPrefix:@"d"]) return NO;
    NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"];
    for (NSUInteger i = 1; i < name.length; i++)
        if (![hex characterIsMember:[name characterAtIndex:i]]) return NO;
    return YES;
}

// 自动清理残留的分发记录（用户定的规则）：每次冷启动后第一次分享时顺带跑一次，
// 只删四条全中的：A 记录 + 随机分享名 + 备注「IPA工具分发」+ 内网 IP，且更新时间超过 4 小时
//（这类记录建后从不修改，updated_on 即创建时间）。其他任何记录永不触碰；全程静默、失败无妨
static void DNSPodCleanupStaleShareRecords(void) {
    static BOOL done = NO;
    if (done) return;
    done = YES;
    DNSPodPost(@"Record.List", @{@"domain": [ShareDomainConfig shared].domain, @"length": @"100"}, ^(NSDictionary *resp) {
        NSArray *records = [resp[@"records"] isKindOfClass:[NSArray class]] ? resp[@"records"] : nil;
        if (!records) return;
        NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
        fmt.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        fmt.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
        fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss";
        NSDate *cutoff = [[NSDate date] dateByAddingTimeInterval:-4 * 3600];
        for (id r in records) {
            if (![r isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *rec = r;
            if (![DNSPodStr(rec[@"type"]) isEqualToString:@"A"]) continue;
            if (!DNSPodIsShareName(DNSPodStr(rec[@"name"]))) continue;
            if (![DNSPodStr(rec[@"remark"]) isEqualToString:@"IPA工具分发"]) continue;
            if (!DNSPodIsPrivateIPStr(DNSPodStr(rec[@"value"]))) continue;
            NSString *upd = DNSPodStr(rec[@"updated_on"]);
            NSDate *ts = upd ? [fmt dateFromString:upd] : nil;
            if (!ts || [ts compare:cutoff] != NSOrderedAscending) continue;
            NSString *rid = DNSPodStr(rec[@"id"]);
            if (rid.length) DNSPodPost(@"Record.Remove", @{@"domain": [ShareDomainConfig shared].domain, @"record_id": rid}, ^(NSDictionary *x) {});
        }
    });
}

static NSString *DNSPodRandomSub(void) {
    unsigned char b[4];
    arc4random_buf(b, sizeof(b));
    return [NSString stringWithFormat:@"d%02x%02x%02x%02x", b[0], b[1], b[2], b[3]];
}

#pragma mark - 其他设备分发面板

@interface DistributeViewController : UIViewController
- (instancetype)initWithItem:(NSDictionary *)item;
- (instancetype)initWithItems:(NSArray<NSDictionary *> *)items;
@end

@interface DistributeViewController ()
@property (nonatomic, strong) NSDictionary *item;
@property (nonatomic, strong) NSArray<NSString *> *focusIds;
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UILabel *headLabel;
@property (nonatomic, strong) UIImageView *qrView;
@property (nonatomic, strong) UILabel *urlLabel;
@property (nonatomic, strong) UILabel *ipLabel; // 二维码正下方的当前分发 IP（域名直达专用，独立标签不与网址共用）
@property (nonatomic, strong) UILabel *stepsLabel;
@property (nonatomic, strong) UIButton *stopButton;
@property (nonatomic, strong) UIButton *btnPrimary;
@property (nonatomic, strong) UIButton *btnSecondary;
@property (nonatomic, copy) NSString *shareHost;
@property (nonatomic, copy) NSString *recordId;
@property (nonatomic, copy) NSString *shareIP;
@property (nonatomic, assign) BOOL domainActive;
@property (nonatomic, assign) NSInteger shareGen; // 登记的代次，关闭或再次刷新后旧回调作废
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, strong) NSArray<NSDictionary *> *watchList; // {id,name,size}：盯发送进度的包
@property (nonatomic, strong) NSMutableSet<NSString *> *armedIds; // 已观察到「未发完」、发完要弹窗的包
@property (nonatomic, assign) BOOL completionAlertShowing;
@end

@implementation DistributeViewController

- (instancetype)initWithItem:(NSDictionary *)item {
    self = [super init];
    if (self) {
        _item = item;
        _focusIds = item[@"id"] ? @[item[@"id"]] : @[];
    }
    return self;
}

- (instancetype)initWithItems:(NSArray<NSDictionary *> *)items {
    self = [super init];
    if (self) {
        _item = items.firstObject;
        NSMutableArray *ids = [NSMutableArray array];
        for (NSDictionary *m in items) if (m[@"id"]) [ids addObject:m[@"id"]];
        _focusIds = ids;
    }
    return self;
}

// 分发页的定向参数：一个包用 pkg=（页面只显示它一个），一批包用 pkgs=（页面只列这批），没有就显示全部
- (NSString *)focusQuery {
    if (self.focusIds.count == 1) return [NSString stringWithFormat:@"?pkg=%@", self.focusIds.firstObject];
    if (self.focusIds.count > 1) return [NSString stringWithFormat:@"?pkgs=%@", [self.focusIds componentsJoinedByString:@","]];
    return @"";
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.title = CL(@"其他设备安装", @"Install on Another Device");
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self action:@selector(onClose)];

    // 内容放滚动视图里：小屏/外屏高度不够时也能完整看完，停止按钮固定在底部
    self.scroll = [[UIScrollView alloc] init];
    [self.view addSubview:self.scroll];

    self.headLabel = [[UILabel alloc] init];
    self.headLabel.font = [UIFont boldSystemFontOfSize:17];
    self.headLabel.numberOfLines = 0;
    self.headLabel.textAlignment = NSTextAlignmentCenter;
    [self.scroll addSubview:self.headLabel];

    self.qrView = [[UIImageView alloc] init];
    self.qrView.contentMode = UIViewContentModeScaleAspectFit;
    [self.scroll addSubview:self.qrView];

    self.urlLabel = [[UILabel alloc] init];
    self.urlLabel.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    self.urlLabel.textColor = [UIColor secondaryLabelColor];
    self.urlLabel.textAlignment = NSTextAlignmentCenter;
    self.urlLabel.numberOfLines = 0;
    [self.scroll addSubview:self.urlLabel];

    self.ipLabel = [[UILabel alloc] init];
    self.ipLabel.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightSemibold];
    self.ipLabel.textColor = [UIColor labelColor];
    self.ipLabel.textAlignment = NSTextAlignmentCenter;
    self.ipLabel.numberOfLines = 1;
    self.ipLabel.hidden = YES;
    [self.scroll addSubview:self.ipLabel];

    self.stepsLabel = [[UILabel alloc] init];
    self.stepsLabel.font = [UIFont systemFontOfSize:14];
    self.stepsLabel.textColor = [UIColor secondaryLabelColor];
    self.stepsLabel.numberOfLines = 0;
    [self.scroll addSubview:self.stepsLabel];

    self.btnPrimary = [UIButton buttonWithType:UIButtonTypeSystem];
    self.btnPrimary.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [self.btnPrimary addTarget:self action:@selector(onPrimary) forControlEvents:UIControlEventTouchUpInside];
    [self.scroll addSubview:self.btnPrimary];
    self.btnSecondary = [UIButton buttonWithType:UIButtonTypeSystem];
    self.btnSecondary.titleLabel.font = [UIFont systemFontOfSize:15];
    [self.btnSecondary addTarget:self action:@selector(onSecondary) forControlEvents:UIControlEventTouchUpInside];
    [self.scroll addSubview:self.btnSecondary];

    self.stopButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.stopButton setTitle:CL(@"停止分发并关闭", @"Stop Sharing & Close") forState:UIControlStateNormal];
    [self.stopButton setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    self.stopButton.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [self.stopButton addTarget:self action:@selector(onStop) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.stopButton];

    // 模式选择：有公网证书 + 有生效令牌（内置或手输）→ 域名直达；没令牌 → 先引导存令牌；否则旧方式
    if ([[InstallServer shared] publicCertActive]) {
        if (DNSPodEffectiveToken().length) [self beginDomainShare];
        else [self showTokenSetup];
    } else {
        [self showLegacyShare];
    }

}

- (void)setHeadForItem {
    if (self.focusIds.count > 1) {
        self.headLabel.text = [NSString stringWithFormat:CL(@"正在分发：本批签名的 %lu 个应用\n对方在分发页里选自己证书的那一个安装", @"Sharing the %lu apps signed in this batch.\nEach device picks the one signed with its own certificate on the page."), (unsigned long)self.focusIds.count];
    } else if (self.item) {
        NSString *verLine = VersionLine(self.item);
        self.headLabel.text = [NSString stringWithFormat:CL(@"正在分发：《%@》%@\n对方在分发页里点它的「安装」", @"Sharing: %@%@\nThe other device taps its Install button on the distribution page."),
                               self.item[@"appName"] ?: self.item[@"fileName"],
                               verLine.length ? [@"\n" stringByAppendingString:verLine] : @""];
    } else {
        self.headLabel.text = CL(@"分发全部已签名的应用", @"Sharing all signed apps");
    }
}

- (void)showLegacyShare {
    self.domainActive = NO;
    self.btnPrimary.hidden = YES;
    self.btnSecondary.hidden = YES;
    self.qrView.hidden = NO;
    self.urlLabel.hidden = NO;
    self.ipLabel.hidden = YES;
    [self setHeadForItem];
    NSString *landing = [[[InstallServer shared] httpLandingURL] stringByAppendingString:[self focusQuery]];
    self.qrView.image = [self qrImageForString:landing size:230];
    self.urlLabel.text = landing;
    self.stepsLabel.text = CL(@"对方设备：① 扫码打开页面 ② 按页面提示装信任描述文件并开启完全信任（只需一次）③ 进入分发页点「安装」。\n安装期间请保持本机停留在 IPA工具 前台；分发期间，同一局域网内拿到这个链接的人也能看到这些应用。",
                              @"On the other device: 1) Scan to open the page. 2) Follow it to install the trust profile and enable full trust (once). 3) Open the distribution page and tap Install.\nKeep this device on IPA Tools in the foreground during installs. Anyone on the same LAN with this link can see these apps while sharing is on.");
    [self.view setNeedsLayout];
}

- (void)showConfigGuide {
    self.domainActive = NO;
    self.qrView.hidden = YES;
    self.urlLabel.hidden = YES;
    self.ipLabel.hidden = YES;
    self.headLabel.text = CL(@"分发可以更简单", @"Sharing can be simpler");
    ShareDomainConfig *cfg = [ShareDomainConfig shared];
    self.stepsLabel.text = [NSString stringWithFormat:CL(@"%@\n配置你自己的域名、通配证书和 DNSPod 令牌后，对方扫码即可直接安装，不用装信任描述文件。也可以先用旧方式分发。",
        @"%@\nConfigure your own domain, wildcard certificate and DNSPod token for scan-and-install sharing without a trust profile. Or use the old method for now."),
        cfg.statusText];
    [self.btnPrimary setTitle:CL(@"配置域名直达", @"Configure Domain Sharing") forState:UIControlStateNormal];
    [self.btnSecondary setTitle:CL(@"先用旧方式分发", @"Use the old sharing method") forState:UIControlStateNormal];
    self.btnPrimary.hidden = NO;
    self.btnSecondary.hidden = NO;
    [self.view setNeedsLayout];
}

- (void)showTokenSetup {
    self.qrView.hidden = YES;
    self.urlLabel.hidden = YES;
    self.ipLabel.hidden = YES;
    self.headLabel.text = CL(@"分发可以更简单", @"Sharing can be simpler");
    self.stepsLabel.text = [NSString stringWithFormat:CL(@"输入一次你的 DNSPod 令牌（为 %@ 创建的 ID 和 Token），分发时 app 会自动给一个随机子域名登记到本机地址：对方设备扫码就能直接点安装，不用再装信任描述文件。\n令牌只存在本机钥匙串里，只用来修改该域名的解析。",
                              @"Enter your DNSPod token once (the ID and Token created for %@). When sharing, the app registers a random subdomain pointing at this device: the other device just scans and taps Install — no trust profile needed.\nThe token stays in this device's Keychain and is only used to edit that domain's DNS."),
                              [ShareDomainConfig shared].domain];
    [self.btnPrimary setTitle:CL(@"输入 DNSPod 令牌", @"Enter DNSPod Token") forState:UIControlStateNormal];
    [self.btnSecondary setTitle:CL(@"先用旧方式分发", @"Use the old sharing method") forState:UIControlStateNormal];
    self.btnPrimary.hidden = NO;
    self.btnSecondary.hidden = NO;
    [self.view setNeedsLayout];
}

- (void)onPrimary {
    if (self.domainActive) [self refreshShare];
    else if ([[InstallServer shared] publicCertActive]) [self promptForToken];
    else [ShareDomainConfigViewController presentFrom:self importedPEMFiles:nil];
}
- (void)onSecondary { [self showLegacyShare]; }

// 域名直达的展示态：二维码 + 二维码下的当前分发 IP + 三行说明，
// 网址（含域名与会话令牌）不展示；IP 明写方便排查扫码失败（WiFi/热点选错一眼可见）
- (void)applyDomainShare:(NSString *)shareURL {
    self.domainActive = YES;
    [self setHeadForItem];
    self.qrView.hidden = NO;
    self.qrView.image = [self qrImageForString:shareURL size:230];
    self.urlLabel.hidden = YES;
    // IP 行无条件显示（取不到也明写，方便排查）：独立标签、固定行高，不依赖 sizeThatFits
    self.ipLabel.hidden = NO;
    self.ipLabel.text = [NSString stringWithFormat:CL(@"当前分发 IP：%@", @"Sharing IP: %@"),
                         self.shareIP.length ? self.shareIP : CL(@"未获取到", @"unavailable")];
    [LogStore append:[NSString stringWithFormat:@"分发页显示 IP：%@", self.shareIP ?: @"无"]];
    NSString *expiryNote = [ShareDomainConfig shared].expiringSoon
        ? CL(@"证书即将到期，请尽快续期并在配置里更换。\n", @"Certificate expiring soon — renew and replace it in settings.\n") : @"";
    self.stepsLabel.text = [expiryNote stringByAppendingString:CL(@"需要连接同一 WiFi 才能扫码安装。\n如无法安装，请开启本机热点让对方连接，再点「刷新二维码」。\n安装不会消耗本机流量；期间请不要关闭 app 或切换到后台。",
                              @"Both devices must be on the same Wi-Fi to scan and install.\nIf it doesn't work, turn on this device's Personal Hotspot, have them join it, then tap Refresh QR Code.\nInstalling uses no cellular data. Keep this app open during installs — don't close it or switch away.")];
    [self.btnPrimary setTitle:CL(@"刷新二维码", @"Refresh QR Code") forState:UIControlStateNormal];
    self.btnPrimary.hidden = NO;
    self.btnPrimary.enabled = YES;
    self.btnSecondary.hidden = YES;
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
}

// 登记新域名 → 立刻出码（不等解析生效、不展示等待过程，用户定的：IP 确定了就可以刷新出码）
- (void)registerShareWithIP:(NSString *)ip failure:(void (^)(void))failure {
    self.shareIP = ip; // 先记下选用的 IP，出码时直接显示，不等回调再赋值
    NSInteger gen = ++self.shareGen;
    NSString *sub = DNSPodRandomSub();
    NSString *host = [NSString stringWithFormat:@"%@.%@", sub, [ShareDomainConfig shared].domain];
    DNSPodCreateShareRecord(sub, ip, ^(NSString *recordId) {
        if (gen != self.shareGen) { // 已关闭/已再次刷新：删掉这条没人用的记录
            DNSPodRemoveShareRecord(recordId);
            return;
        }
        if (!recordId) { failure(); return; }
        self.recordId = recordId;
        self.shareIP = ip;
        self.shareHost = host;
        NSString *shareURL = [[NSString stringWithFormat:@"https://%@:18443/t/%@/", host, [[InstallServer shared] sessionToken]] stringByAppendingString:[self focusQuery]];
        [self applyDomainShare:shareURL];
    });
}

// 刷新二维码：重新登记一个新域名（避开旧名缓存）。热点开着就优先走热点：
// 用户点刷新多半是刚开了热点让对方连（AP 隔离时 WiFi 地址对方根本访问不到，
// 旧逻辑保持 WiFi 地址会让刷新后的二维码依然打不开）；没热点才用 WiFi
- (void)refreshShare {
    self.btnPrimary.enabled = NO;
    self.headLabel.text = CL(@"正在刷新二维码…", @"Refreshing the QR code…");
    DNSPodRemoveShareRecord(self.recordId);
    self.recordId = nil;
    InstallServer *srv = [InstallServer shared];
    NSString *hs = [srv hotspotIP], *wf = [srv wifiIP];
    NSString *ip = hs ?: wf ?: [srv lanIP];
    [LogStore append:[NSString stringWithFormat:@"刷新二维码：热点 %@ WiFi %@ 选用 %@", hs ?: @"无", wf ?: @"无", ip ?: @"无"]];
    [self registerShareWithIP:ip failure:^{
        self.btnPrimary.enabled = YES;
        ShowAlert(self, CL(@"刷新失败", @"Refresh failed"), CL(@"新二维码登记失败，请检查网络后重试。", @"Couldn't register the new QR code. Check the network and try again."));
        [self setHeadForItem];
    }];
}

- (void)promptForToken {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"DNSPod 令牌", @"DNSPod Token")
        message:CL(@"填入在 DNSPod 创建的 API 令牌的 ID 和 Token。", @"Enter the ID and Token of the API token you created in DNSPod.")
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"ID"; tf.keyboardType = UIKeyboardTypeNumberPad; }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"Token"; }];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"保存并开始分发", @"Save & Start Sharing") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *tid = [ac.textFields[0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *tok = [ac.textFields[1].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!tid.length || !tok.length) return;
        DNSPodSaveToken([NSString stringWithFormat:@"%@,%@", tid, tok]);
        [self beginDomainShare];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)beginDomainShare {
    DNSPodCleanupStaleShareRecords(); // 第一次分享时顺带清理残留记录（后台并行，不挡出码）
    self.btnPrimary.hidden = YES;
    self.btnSecondary.hidden = YES;
    self.qrView.hidden = YES;
    self.urlLabel.hidden = YES;
    self.ipLabel.hidden = YES;
    self.headLabel.text = CL(@"正在登记分发域名…", @"Registering the share domain…");
    self.stepsLabel.text = @"";
    [self.view setNeedsLayout];
    // 热点开着优先热点地址（对方多半连的热点），否则 WiFi
    NSString *ip = [[InstallServer shared] hotspotIP] ?: [[InstallServer shared] lanIP];
    [LogStore append:[NSString stringWithFormat:@"开始分发：登记地址 %@", ip ?: @"无"]];
    [self registerShareWithIP:ip failure:^{
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"域名登记失败", @"Domain registration failed")
            message:CL(@"没能给分发域名添加解析（令牌可能不对，或网络不通）。", @"Couldn't add the share domain record (the token may be wrong, or the network is down).")
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"重新输入令牌", @"Re-enter Token") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self promptForToken]; }]];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"用旧方式分发", @"Use the old method") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self showLegacyShare]; }]];
        [self presentViewController:ac animated:YES completion:nil];
    }];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat bottomReserve = self.view.safeAreaInsets.bottom + 62;
    self.scroll.frame = CGRectMake(0, 0, self.view.bounds.size.width, self.view.bounds.size.height - bottomReserve);
    CGFloat w = MIN(self.view.bounds.size.width - 48, 460);
    CGFloat cx = self.view.bounds.size.width / 2;
    CGFloat y = 22;
    CGSize hs = [self.headLabel sizeThatFits:CGSizeMake(w, CGFLOAT_MAX)];
    self.headLabel.frame = CGRectMake(cx - w / 2, y, w, hs.height);
    y += hs.height + 18;
    if (!self.qrView.hidden) {
        self.qrView.frame = CGRectMake(cx - 115, y, 230, 230);
        y += 230 + 12;
    }
    if (!self.ipLabel.hidden) {
        self.ipLabel.frame = CGRectMake(cx - w / 2, y, w, 22);
        y += 22 + 14;
    }
    if (!self.urlLabel.hidden) {
        CGSize us = [self.urlLabel sizeThatFits:CGSizeMake(w, CGFLOAT_MAX)];
        self.urlLabel.frame = CGRectMake(cx - w / 2, y, w, us.height);
        y += us.height + 16;
    }
    CGSize ss = [self.stepsLabel sizeThatFits:CGSizeMake(w, CGFLOAT_MAX)];
    self.stepsLabel.frame = CGRectMake(cx - w / 2, y, w, ss.height);
    y += ss.height + 24;
    if (!self.btnPrimary.hidden) {
        self.btnPrimary.frame = CGRectMake(cx - w / 2, y, w, 44);
        y += 44 + 8;
    }
    if (!self.btnSecondary.hidden) {
        self.btnSecondary.frame = CGRectMake(cx - w / 2, y, w, 40);
        y += 40 + 8;
    }
    self.scroll.contentSize = CGSizeMake(self.view.bounds.size.width, y);
    self.stopButton.frame = CGRectMake(cx - 110, self.view.bounds.size.height - self.view.safeAreaInsets.bottom - 62, 220, 42);
}

- (UIImage *)qrImageForString:(NSString *)str size:(CGFloat)size {
    NSData *data = [str dataUsingEncoding:NSUTF8StringEncoding];
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [filter setValue:data forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *img = filter.outputImage;
    if (!img) return nil;
    CGFloat scale = size / img.extent.size.width;
    CIImage *scaled = [img imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
    CIContext *ctx = [CIContext contextWithOptions:nil];
    CGImageRef cg = [ctx createCGImage:scaled fromRect:scaled.extent];
    UIImage *ui = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return ui;
}

- (void)onClose { self.shareGen++; [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)onStop {
    self.shareGen++;
    DNSPodRemoveShareRecord(self.recordId); // 域名直达模式下把临时解析删掉（旧方式无记录，自动跳过）
    [[InstallServer shared] stop];
    [self dismissViewControllerAnimated:YES completion:nil];
}

// 盯着对方的下载：服务器只能确认「完整发完」（安装最后一步在对方设备上、无回执），
// 发完就弹完成提示，问关闭分发还是留在这页等下一台
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    NSMutableArray *watch = [NSMutableArray array];
    NSArray *all = [SignedStore allSigned];
    NSArray *ids = self.focusIds.count ? self.focusIds : [all valueForKey:@"id"];
    for (NSString *pid in ids) {
        for (NSDictionary *m in all) {
            if (![m[@"id"] isEqualToString:pid]) continue;
            NSString *path = [SignedStore filePathForSigned:m];
            long long size = path ? (long long)[[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil].fileSize
                                  : [m[@"size"] longLongValue];
            if (size > 0) [watch addObject:@{@"id": pid, @"name": m[@"appName"] ?: m[@"fileName"] ?: @"", @"size": @(size)}];
            break;
        }
    }
    self.watchList = watch;
    // 打开页面时就已经「发完」的统计是旧的（比如刚本机装过同一个包），不武装，避免误弹
    self.armedIds = [NSMutableSet set];
    for (NSDictionary *w in watch) {
        if ([[InstallServer shared] servedBytesForPackage:w[@"id"]] < [w[@"size"] longLongValue]) {
            [self.armedIds addObject:w[@"id"]];
        }
    }
    [self.pollTimer invalidate];
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(pollDownloads) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.pollTimer invalidate];
    self.pollTimer = nil;
}

- (void)pollDownloads {
    if (self.completionAlertShowing) return;
    InstallServer *srv = [InstallServer shared];
    for (NSDictionary *w in self.watchList) {
        NSString *pid = w[@"id"];
        long long size = [w[@"size"] longLongValue];
        long long served = [srv servedBytesForPackage:pid];
        if (served < size) {
            [self.armedIds addObject:pid]; // 新一轮下载开始/进行中，重新武装（多台设备依次装时每轮都弹）
            continue;
        }
        if (![self.armedIds containsObject:pid]) continue;
        [self.armedIds removeObject:pid];
        [LogStore append:[NSString stringWithFormat:CL(@"其他设备下载完成：%@", @"Other device download complete: %@"), w[@"name"] ?: @""]];
        self.completionAlertShowing = YES;
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"对方已下载完成", @"Download complete on the other device")
            message:[NSString stringWithFormat:CL(@"「%@」已完整发送到对方设备，安装随后在对方设备上完成。是否关闭分发？", @"\"%@\" has been fully sent to the other device; installation finishes there shortly. Close distribution?"), w[@"name"]]
            preferredStyle:UIAlertControllerStyleAlert];
        __weak typeof(self) ws = self;
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"关闭分发", @"Close Distribution") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            ws.completionAlertShowing = NO;
            [ws onStop];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"留在本页", @"Stay Here") style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            ws.completionAlertShowing = NO;
        }]];
        [self presentViewController:ac animated:YES completion:nil];
        return; // 一次弹一个
    }
}

@end

#pragma mark - 入口

@implementation InstallFlow

+ (void)startServerThen:(void (^)(BOOL ok))block {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL ok = [[InstallServer shared] start];
        dispatch_async(dispatch_get_main_queue(), ^{ block(ok); });
    });
}

+ (void)installLocalFrom:(UIViewController *)host item:(NSDictionary *)item {
    // 这个包的下载刚进行过一半又没下完：多半上一次安装还在跑，重复发起会让进度停滞，先提醒
    InstallServer *srv = [InstallServer shared];
    NSString *path = [SignedStore filePathForSigned:item];
    long long total = path ? (long long)[[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil].fileSize : 0;
    long long served = [srv servedBytesForPackage:item[@"id"]];
    NSTimeInterval idle = [NSDate timeIntervalSinceReferenceDate] - [srv lastActivityForPackage:item[@"id"]];
    if ([srv downloadStartedForPackage:item[@"id"]] && total > 0 && served > 0 && served < total && idle < 180) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"安装可能还在进行中", @"An install may already be running")
            message:[NSString stringWithFormat:CL(@"这个应用刚才已下载 %d%%，上一次安装可能还没完成。重复发起可能让进度停滞，建议等它装完。确定要重新发起吗？",
                                                 @"This app already downloaded %d%%; the previous install may not be finished. Starting again can stall progress. Restart anyway?"),
                     (int)(100.0 * served / total)]
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"先等等", @"Wait") style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"重新发起", @"Restart") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [srv resetStatsForPackage:item[@"id"]];
            [self installLocalFrom:host item:item];
        }]];
        [host presentViewController:ac animated:YES completion:nil];
        return;
    }
    [self startServerThen:^(BOOL ok) {
        if (!ok) {
            ShowAlert(host, CL(@"安装服务启动失败", @"Install service failed to start"),
                      CL(@"本地安装服务没能启动（证书生成或端口占用问题），请稍后重试。", @"The local install service couldn't start (certificate or port issue). Please try again later."));
            return;
        }
        if ([[InstallServer shared] publicCertActive]) {
            // 公网证书模式：系统原生信任，跳过描述文件/信任检测那一整套，直接进安装进度
            InstallProgressViewController *vc = [[InstallProgressViewController alloc] initWithItem:item];
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
            [host presentViewController:nav animated:YES completion:^{ [vc beginInstall]; }];
            return;
        }
        [self checkTrustAndInstallFrom:host item:item];
    }];
}

+ (void)checkTrustAndInstallFrom:(UIViewController *)host item:(NSDictionary *)item {
    [[InstallServer shared] diagnoseTrust:^(NSDictionary *diag) {
        if ([diag[@"httpsOK"] boolValue]) {
            InstallProgressViewController *vc = [[InstallProgressViewController alloc] initWithItem:item];
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
            [host presentViewController:nav animated:YES completion:^{ [vc beginInstall]; }];
            return;
        }
        // 把诊断结论说清楚：是服务没起来、还是信任开关没开、还是别的 TLS 错误（带错误码便于定位）
        NSString *stage = diag[@"stage"];
        NSInteger code = [diag[@"errorCode"] integerValue];
        NSString *diagLine;
        if ([stage isEqualToString:@"serverDown"]) {
            diagLine = CL(@"检测结果：本地服务没有响应。请完全关掉 IPA工具 再打开，然后重试。", @"Check result: the local service isn't responding. Fully close IPA Tools, reopen it, and try again.");
        } else if ([stage isEqualToString:@"untrusted"]) {
            diagLine = [NSString stringWithFormat:CL(@"检测结果：证书还没被系统信任（错误 %ld）。只装描述文件还不够，必须再打开「证书信任设置」里的开关。", @"Check result: the certificate isn't trusted yet (error %ld). Installing the profile isn't enough — the Certificate Trust Settings switch must also be on."), (long)code];
        } else {
            diagLine = [NSString stringWithFormat:CL(@"检测结果：证书校验没通过（错误 %ld）。请把这个错误码截图发给我定位。", @"Check result: certificate validation failed (error %ld). Please send a screenshot of this code for diagnosis."), (long)code];
        }
        NSString *message = [NSString stringWithFormat:@"%@\n\n%@",
            CL(@"本机安装要先给这台设备装一个信任描述文件：\n1. 点「下载描述文件」，下载后到「设置」顶部点已下载的描述文件完成安装；\n2. 再到 设置 → 通用 → 关于本机 → 证书信任设置，打开「IPA Tools Local CA」；\n3. 回到这里重新点安装。",
               @"On-device install needs a trust profile on this device first:\n1. Tap Download Profile, then install it from the top of Settings.\n2. In Settings → General → About → Certificate Trust Settings, enable IPA Tools Local CA.\n3. Come back and tap Install again."),
            diagLine];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"先信任安装证书（只需一次）", @"Trust the install certificate first (once)")
            message:message
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"下载描述文件", @"Download Profile") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSURL *url = [NSURL URLWithString:@"http://127.0.0.1:18080/ca.mobileconfig"];
            [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"已完成，重新检测", @"Done — Check Again") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self checkTrustAndInstallFrom:host item:item];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [host presentViewController:ac animated:YES completion:nil];
    }];
}

+ (void)distributeFrom:(UIViewController *)host item:(NSDictionary *)item {
    [self distributeFrom:host items:item ? @[item] : @[]];
}

+ (void)distributeFrom:(UIViewController *)host items:(NSArray<NSDictionary *> *)items {
    [self startServerThen:^(BOOL ok) {
        if (!ok) {
            ShowAlert(host, CL(@"分发服务启动失败", @"Sharing failed to start"),
                      CL(@"局域网分发服务没能启动，请稍后重试。", @"The LAN sharing service couldn't start. Please try again later."));
            return;
        }
        if (![[InstallServer shared] lanIP]) {
            ShowAlert(host, CL(@"没有可用的局域网地址", @"No LAN address"),
                      CL(@"请先连接 WiFi，或开启个人热点，再重新打开分发。", @"Connect to Wi-Fi, or turn on Personal Hotspot, then open sharing again."));
            return;
        }
        DistributeViewController *vc = [[DistributeViewController alloc] initWithItems:items];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [host presentViewController:nav animated:YES completion:nil];
    }];
}

@end

#pragma mark - 签名安装（下载完成弹窗用）

@implementation InstallFlow (SignInstall)

// 用指定证书签名后直接本机安装
+ (void)signFrom:(UIViewController *)host path:(NSString *)path sourceName:(NSString *)sourceName certIds:(NSArray<NSString *> *)certIds {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"正在签名…", @"Signing…")
                                                                message:nil
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [host presentViewController:ac animated:YES completion:nil];
    [SignRunner signIPAAtPath:path sourceName:sourceName certIds:certIds pluginPlan:@{}
                          log:^(NSString *line) { [LogStore append:line]; }
                   completion:^(NSInteger ok, NSInteger total, NSArray<NSDictionary *> *metas) {
        [ac dismissViewControllerAnimated:YES completion:^{
            if (ok > 0 && metas.count) {
                [InstallFlow installLocalFrom:host item:metas.firstObject];
            } else {
                ShowAlert(host, CL(@"签名失败", @"Signing failed"),
                          CL(@"签名没成功，详情看首页日志。", @"Signing failed. See the log on the Modify tab."));
            }
        }];
    }];
}

// 默认用本机证书签名安装；没有本机证书时弹选证书，选完接着签
+ (void)signAndInstallFrom:(UIViewController *)host path:(NSString *)path sourceName:(NSString *)sourceName {
    NSString *localId = nil;
    for (NSDictionary *cert in [CertStore allCerts]) {
        if ([[CertStore scopeForCert:cert] isEqualToString:@"local"]) { localId = cert[@"id"]; break; }
    }
    if (localId) {
        [self signFrom:host path:path sourceName:sourceName certIds:@[localId]];
        return;
    }
    CertPickViewController *c = [[CertPickViewController alloc] init];
    __weak UIViewController *wh = host;
    c.onDoneBlock = ^{
        NSArray *ids = [CertPickViewController selectedCertIds];
        if (ids.count && wh) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [InstallFlow signFrom:wh path:path sourceName:sourceName certIds:ids];
            });
        }
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:c];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent,
                                                UISheetPresentationControllerDetent.largeDetent];
    nav.sheetPresentationController.prefersGrabberVisible = YES;
    [host presentViewController:nav animated:YES completion:nil];
}

@end
