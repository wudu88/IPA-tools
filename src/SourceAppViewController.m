#import "SourceAppViewController.h"
#import "SourceStore.h"
#import "DownloadManager.h"
#import "SignedStore.h"
#import "InstallFlow.h"
#import "CertStore.h"
#import "ViewController.h"

static BOOL UseEn(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"]; }
static NSString *CL(NSString *zh, NSString *en) { return UseEn() ? en : zh; }

static UIImage *RoundedIcon(UIImage *img, NSString *name, CGFloat size) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *clip = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size, size) cornerRadius:size * 0.23];
        [clip addClip];
        if (img) {
            [img drawInRect:CGRectMake(0, 0, size, size)];
        } else {
            [[UIColor secondarySystemFillColor] setFill];
            UIRectFill(CGRectMake(0, 0, size, size));
            NSString *ch = name.length ? [name substringToIndex:1] : @"?";
            NSDictionary *attrs = @{NSFontAttributeName: [UIFont boldSystemFontOfSize:size * 0.42],
                                    NSForegroundColorAttributeName: [UIColor secondaryLabelColor]};
            CGSize sz = [ch sizeWithAttributes:attrs];
            [ch drawAtPoint:CGPointMake((size - sz.width) / 2, (size - sz.height) / 2) withAttributes:attrs];
        }
    }];
}

static NSString *FmtSize(long long bytes) {
    if (bytes <= 0) return @"";
    return [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile];
}

static NSString *FmtDate(NSString *iso) {
    if (iso.length >= 10 && [iso characterAtIndex:4] == '-') return [iso substringToIndex:10];
    return iso ?: @"";
}

#pragma mark - 版本行

@interface SourceVersionCell : UITableViewCell
@property (nonatomic, strong) UILabel *versionLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UIButton *actionButton;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) NSLayoutConstraint *progressHeight;
@property (nonatomic, strong) NSLayoutConstraint *progressTop;
@property (nonatomic, copy) NSString *entryKey;
@property (nonatomic, copy) void (^onAction)(NSString *key);
@end

@implementation SourceVersionCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *cv = self.contentView;
    _versionLabel = [[UILabel alloc] init];
    _versionLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    _versionLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_versionLabel];
    _metaLabel = [[UILabel alloc] init];
    _metaLabel.font = [UIFont systemFontOfSize:13];
    _metaLabel.textColor = [UIColor secondaryLabelColor];
    _metaLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_metaLabel];
    _actionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _actionButton.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _actionButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_actionButton addTarget:self action:@selector(tapAction) forControlEvents:UIControlEventTouchUpInside];
    [cv addSubview:_actionButton];
    _progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progressView.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_progressView];
    _progressHeight = [_progressView.heightAnchor constraintEqualToConstant:0];
    _progressTop = [_progressView.topAnchor constraintEqualToAnchor:_metaLabel.bottomAnchor constant:0];
    [NSLayoutConstraint activateConstraints:@[
        [_versionLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:16],
        [_versionLabel.topAnchor constraintEqualToAnchor:cv.topAnchor constant:12],
        [_versionLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_actionButton.leadingAnchor constant:-10],
        [_metaLabel.leadingAnchor constraintEqualToAnchor:_versionLabel.leadingAnchor],
        [_metaLabel.topAnchor constraintEqualToAnchor:_versionLabel.bottomAnchor constant:3],
        [_metaLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_actionButton.leadingAnchor constant:-10],
        [_progressView.leadingAnchor constraintEqualToAnchor:_versionLabel.leadingAnchor],
        [_progressView.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-16],
        _progressTop,
        _progressHeight,
        [_progressView.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-12],
        [_actionButton.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-16],
        [_actionButton.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor],
        [_actionButton.widthAnchor constraintGreaterThanOrEqualToConstant:52],
    ]];
    return self;
}
- (void)tapAction { if (self.onAction) self.onAction(self.entryKey); }
- (void)setDownloading:(BOOL)downloading {
    _progressView.hidden = !downloading;
    _progressHeight.constant = downloading ? 4 : 0;
    _progressTop.constant = downloading ? 7 : 0;
}
@end

#pragma mark - 详情页

@interface SourceAppViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation SourceAppViewController {
    NSDictionary *_meta;
    NSDictionary *_group;
    UITableView *_table;
    UIView *_header;
    UIImageView *_headerIcon;
    UILabel *_headerName;
    UILabel *_headerSub;
    UILabel *_headerBid;
}

- (instancetype)initWithSource:(NSDictionary *)meta group:(NSDictionary *)group {
    self = [super init];
    if (self) { _meta = meta; _group = group; }
    return self;
}

- (NSString *)keyForEntry:(NSDictionary *)e {
    return [NSString stringWithFormat:@"%@|%@|%@", _meta[@"id"], e[@"b"], e[@"v"]];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _group[@"name"];
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 64;
    _table.sectionHeaderTopPadding = 0;
    [_table registerClass:[SourceVersionCell class] forCellReuseIdentifier:@"ver"];
    [self.view addSubview:_table];

    _header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 350, 118)];
    _headerIcon = [[UIImageView alloc] init];
    _headerIcon.image = RoundedIcon(nil, _group[@"name"], 76);
    [_header addSubview:_headerIcon];
    _headerName = [[UILabel alloc] init];
    _headerName.text = _group[@"name"];
    _headerName.font = [UIFont boldSystemFontOfSize:20];
    _headerName.numberOfLines = 2;
    [_header addSubview:_headerName];
    _headerSub = [[UILabel alloc] init];
    _headerSub.text = [_group[@"sub"] length] ? _group[@"sub"] : _meta[@"name"];
    _headerSub.font = [UIFont systemFontOfSize:13];
    _headerSub.textColor = [UIColor secondaryLabelColor];
    _headerSub.numberOfLines = 2;
    [_header addSubview:_headerSub];
    _headerBid = [[UILabel alloc] init];
    _headerBid.text = _group[@"bid"];
    _headerBid.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    _headerBid.textColor = [UIColor tertiaryLabelColor];
    [_header addSubview:_headerBid];
    _table.tableHeaderView = _header;

    __weak typeof(self) ws = self;
    [SourceIconLoader loadIcon:_group[@"icon"] completion:^(UIImage *img) {
        SourceAppViewController *ss = ws;
        if (img && ss) ss->_headerIcon.image = RoundedIcon(img, ss->_group[@"name"], 76);
    }];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [_table reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _table.frame = self.view.bounds;
    CGFloat w = self.view.bounds.size.width;
    UIEdgeInsets sa = self.view.safeAreaInsets;
    CGFloat left = 20 + sa.left;
    CGFloat right = w - 20 - sa.right;
    _header.frame = CGRectMake(0, 0, w, 118);
    _headerIcon.frame = CGRectMake(left, 16, 76, 76);
    CGFloat tx = left + 76 + 14;
    _headerName.frame = CGRectMake(tx, 18, right - tx, 48);
    _headerSub.frame = CGRectMake(tx, 66, right - tx, 32);
    _headerBid.frame = CGRectMake(tx, 96, right - tx, 16);
    _table.tableHeaderView = _header;
}

#pragma mark 下载动作

- (NSDictionary *)entryForKey:(NSString *)key {
    for (NSDictionary *e in _group[@"versions"]) if ([[self keyForEntry:e] isEqualToString:key]) return e;
    return nil;
}

- (void)refreshRowForKey:(NSString *)key {
    NSArray *vers = _group[@"versions"];
    for (NSUInteger i = 0; i < vers.count; i++) {
        if ([[self keyForEntry:vers[i]] isEqualToString:key]) {
            [_table reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:(NSInteger)i]]
                          withRowAnimation:UITableViewRowAnimationNone];
            return;
        }
    }
}

- (void)onActionForKey:(NSString *)key {
    NSDictionary *e = [self entryForKey:key];
    if (!e) return;
    if ([[DownloadManager shared] isDownloading:key]) {
        [[DownloadManager shared] cancelDownloadForKey:key];
        [self refreshRowForKey:key];
        return;
    }
    NSString *path = [DownloadManager destinationPathForKey:key];
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [self presentDoneActionsForEntry:e path:path canDelete:YES];
        return;
    }
    if ([e[@"l"] integerValue] == 1) {
        NSString *udid = [CertStore thisDeviceUDID];
        NSMutableString *msg = [NSMutableString stringWithString:CL(@"需要解锁后才能下载。", @"Unlock required to download.")];
        if (udid.length) [msg appendFormat:@"\nUDID:\n%@", udid];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"需要解锁", @"Unlock Required")
            message:msg preferredStyle:UIAlertControllerStyleAlert];
        NSString *pay = _meta[@"payURL"];
        if ([pay length]) {
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"去获取", @"Get Unlock Code") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                NSURL *u = [NSURL URLWithString:pay];
                if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
            }]];
        }
        if (udid.length) {
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"复制 UDID", @"Copy UDID") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                [UIPasteboard generalPasteboard].string = udid;
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    if ([e[@"z"] integerValue] == 1) {
        [self showAlert:CL(@"暂不支持蓝奏云链接", @"Not supported yet")
                message:CL(@"这个版本的下载地址是蓝奏云分享链接，第一版先支持直链，这个后面再补。", @"This version is hosted on Lanzou Cloud. Version one supports direct links only; Lanzou comes later.")];
        return;
    }
    __weak typeof(self) ws = self;
    [[DownloadManager shared] startDownloadForKey:key url:e[@"u"]
        progress:^(double f, int64_t w, int64_t t) { [ws refreshRowForKey:key]; }
        completion:^(NSString *filePath, NSError *error) {
            if (!ws) {
                // 页面已关：下好的包直接存入「应用库」，不让它丢在缓存里
                if (filePath) [SignedStore addProcessedFromPath:filePath sourceName:[e[@"u"] lastPathComponent]];
                return;
            }
            [ws refreshRowForKey:key];
            if (filePath) {
                [ws presentDoneActionsForEntry:e path:filePath canDelete:NO];
            } else if (error && error.code != NSUserCancelledError) {
                [ws showAlert:CL(@"下载失败", @"Download failed") message:error.localizedDescription ?: @""];
            }
        }];
    [self refreshRowForKey:key];
}

- (void)presentDoneActionsForEntry:(NSDictionary *)e path:(NSString *)path canDelete:(BOOL)canDelete {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"下载完成", @"Downloaded")
        message:[NSString stringWithFormat:@"%@ v%@（%@）", e[@"n"], e[@"v"], FmtSize([e[@"s"] longLongValue])]
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"立即处理（去修改页）", @"Process Now (Modify Tab)") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [ws loadPathIntoEditor:path];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"签名安装", @"Sign & Install") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        if (ws) [InstallFlow signAndInstallFrom:ws path:path sourceName:[e[@"u"] lastPathComponent]];
    }]];
    if (canDelete) {
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"删除下载文件", @"Delete Downloaded File") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
            SourceAppViewController *ss = ws;
            if (ss) [ss->_table reloadData];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"以后再说", @"Later") style:UIAlertActionStyleCancel handler:nil]];
    // 指示箭头指向下载的那个应用行（找不到可见行才居中）
    UIView *anchor = nil;
    for (UITableViewCell *cell in _table.visibleCells) {
        if ([cell respondsToSelector:@selector(latestKey)] &&
            [[cell valueForKey:@"latestKey"] isEqualToString:[self keyForEntry:e]]) { anchor = cell; break; }
    }
    ac.popoverPresentationController.sourceView = anchor ?: self.view;
    ac.popoverPresentationController.sourceRect = anchor ? anchor.bounds
        : CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2, 1, 1);
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)loadPathIntoEditor:(NSString *)path {
    UITabBarController *tab = self.tabBarController;
    UINavigationController *nav0 = [tab.viewControllers firstObject];
    UIViewController *root = [nav0.viewControllers firstObject];
    if ([root isKindOfClass:[ViewController class]]) {
        [(ViewController *)root loadIPAFromURL:[NSURL fileURLWithPath:path]];
    }
    [self.navigationController popToRootViewControllerAnimated:NO];
    tab.selectedIndex = 0;
}

- (void)showAlert:(NSString *)title message:(NSString *)message {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"好", @"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark 表格（一个版本一个分区一张卡）

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return (NSInteger)[_group[@"versions"] count]; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return section == 0 ? 22 : 4; }
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return 4; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? CL(@"全部版本", @"All Versions") : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    SourceVersionCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ver" forIndexPath:indexPath];
    NSDictionary *e = _group[@"versions"][indexPath.section];
    NSString *key = [self keyForEntry:e];
    cell.entryKey = key;
    cell.versionLabel.text = [NSString stringWithFormat:@"v%@", e[@"v"]];
    BOOL downloading = [[DownloadManager shared] isDownloading:key];
    BOOL downloaded = [[NSFileManager defaultManager] fileExistsAtPath:[DownloadManager destinationPathForKey:key]];
    NSMutableString *meta = [NSMutableString string];
    if ([FmtDate(e[@"d"]) length]) [meta appendString:FmtDate(e[@"d"])];
    if ([e[@"s"] longLongValue] > 0) [meta appendFormat:@" · %@", FmtSize([e[@"s"] longLongValue])];
    if ([e[@"l"] integerValue] == 1) [meta appendString:CL(@" · 已锁定", @" · Locked")];
    else if ([e[@"z"] integerValue] == 1) [meta appendString:CL(@" · 蓝奏云", @" · Lanzou")];
    if (downloading) {
        double f = [[DownloadManager shared] progressForKey:key];
        [meta appendFormat:CL(@" · 下载中 %.0f%%", @" · Downloading %.0f%%"), f * 100];
        cell.progressView.progress = (float)f;
        [cell.actionButton setTitle:CL(@"取消", @"Cancel") forState:UIControlStateNormal];
        [cell.actionButton setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    } else {
        if (downloaded) {
            [cell.actionButton setTitle:CL(@"处理", @"Process") forState:UIControlStateNormal];
            [cell.actionButton setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
        } else if ([e[@"l"] integerValue] == 1) {
            [cell.actionButton setTitle:CL(@"已锁定", @"Locked") forState:UIControlStateNormal];
            [cell.actionButton setTitleColor:[UIColor tertiaryLabelColor] forState:UIControlStateNormal];
        } else if ([e[@"z"] integerValue] == 1) {
            [cell.actionButton setTitle:CL(@"蓝奏云", @"Lanzou") forState:UIControlStateNormal];
            [cell.actionButton setTitleColor:[UIColor tertiaryLabelColor] forState:UIControlStateNormal];
        } else {
            [cell.actionButton setTitle:CL(@"下载", @"Get") forState:UIControlStateNormal];
            [cell.actionButton setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
        }
    }
    cell.metaLabel.text = meta;
    [cell setDownloading:downloading];
    __weak typeof(self) ws = self;
    cell.onAction = ^(NSString *k) { [ws onActionForKey:k]; };
    return cell;
}

@end
