#import "SourceDetailViewController.h"
#import <objc/runtime.h>
#import "SourceStore.h"
#import "DownloadManager.h"
#import "SignedStore.h"
#import "InstallFlow.h"
#import "CertStore.h"
#import "ViewController.h"

static BOOL UseEn(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"]; }
static NSString *CL(NSString *zh, NSString *en) { return UseEn() ? en : zh; }

static UIImage *RoundedIcon(UIImage *img, NSString *name, CGFloat size) {
    // 渲染结果缓存：大源滚动时每格重绘圆角图是主要卡顿源之一
    static NSCache *cache;
    if (!cache) cache = [[NSCache alloc] init];
    NSString *ck = img ? [NSString stringWithFormat:@"img:%p:%.0f", img, size]
                       : [NSString stringWithFormat:@"ph:%@:%.0f", name.length ? [name substringToIndex:1] : @"?", size];
    UIImage *hit = [cache objectForKey:ck];
    if (hit) return hit;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size)];
    UIImage *out = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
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
    [cache setObject:out forKey:ck];
    return out;
}

static NSString *FmtSize(long long bytes) {
    if (bytes <= 0) return @"";
    return [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile];
}

static NSString *FmtDate(NSString *iso) {
    if (iso.length >= 10 && [iso characterAtIndex:4] == '-') return [iso substringToIndex:10];
    return iso ?: @"";
}

#pragma mark - 公告卡片

@interface SourceAnnouncementCell : UITableViewCell
@property (nonatomic, strong) UILabel *bodyLabel;
@property (nonatomic, strong) UILabel *toggleLabel;
@end

@implementation SourceAnnouncementCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *cv = self.contentView;
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"megaphone.fill"]];
    icon.tintColor = [UIColor systemOrangeColor];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:icon];
    UILabel *title = [[UILabel alloc] init];
    title.text = CL(@"公告", @"Announcement");
    title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:title];
    _toggleLabel = [[UILabel alloc] init];
    _toggleLabel.font = [UIFont systemFontOfSize:13];
    _toggleLabel.textColor = [UIColor systemBlueColor];
    _toggleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_toggleLabel];
    _bodyLabel = [[UILabel alloc] init];
    _bodyLabel.font = [UIFont systemFontOfSize:14];
    _bodyLabel.textColor = [UIColor secondaryLabelColor];
    _bodyLabel.numberOfLines = 4;
    _bodyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_bodyLabel];
    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:16],
        [icon.topAnchor constraintEqualToAnchor:cv.topAnchor constant:13],
        [icon.widthAnchor constraintEqualToConstant:18],
        [icon.heightAnchor constraintEqualToConstant:18],
        [title.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:6],
        [title.centerYAnchor constraintEqualToAnchor:icon.centerYAnchor],
        [_toggleLabel.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-16],
        [_toggleLabel.centerYAnchor constraintEqualToAnchor:icon.centerYAnchor],
        [_bodyLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:16],
        [_bodyLabel.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-16],
        [_bodyLabel.topAnchor constraintEqualToAnchor:icon.bottomAnchor constant:8],
        [_bodyLabel.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-12],
    ]];
    return self;
}
@end

#pragma mark - 应用卡片（独立卡片，第三行直接下载，展开看更多版本）

@interface SourceAppCardCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIButton *expandButton;
@property (nonatomic, strong) UILabel *versionPill;
@property (nonatomic, strong) UILabel *sizeLabel;
@property (nonatomic, strong) UIButton *actionButton;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UIStackView *expandedStack;
@property (nonatomic, copy) NSString *iconURL;
@property (nonatomic, copy) NSString *groupKey;
@property (nonatomic, copy) NSString *latestKey;
@property (nonatomic, copy) void (^onAction)(NSString *key);
@property (nonatomic, copy) void (^onToggleExpand)(NSString *groupKey);
- (UIButton *)makeEntryButton;
@end

@implementation SourceAppCardCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *cv = self.contentView;

    _iconView = [[UIImageView alloc] init];
    [_iconView.widthAnchor constraintEqualToConstant:52].active = YES;
    [_iconView.heightAnchor constraintEqualToConstant:52].active = YES;
    _nameLabel = [[UILabel alloc] init];
    _nameLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    _nameLabel.numberOfLines = 1;
    _detailLabel = [[UILabel alloc] init];
    _detailLabel.font = [UIFont systemFontOfSize:13];
    _detailLabel.textColor = [UIColor secondaryLabelColor];
    _detailLabel.numberOfLines = 1;
    UIStackView *textStack = [[UIStackView alloc] initWithArrangedSubviews:@[_nameLabel, _detailLabel]];
    textStack.axis = UILayoutConstraintAxisVertical;
    textStack.spacing = 3;
    _expandButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _expandButton.titleLabel.font = [UIFont systemFontOfSize:13];
    [_expandButton setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    [_expandButton addTarget:self action:@selector(tapExpand) forControlEvents:UIControlEventTouchUpInside];
    [_expandButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[_iconView, textStack, _expandButton]];
    header.axis = UILayoutConstraintAxisHorizontal;
    header.spacing = 12;
    header.alignment = UIStackViewAlignmentTop;

    _versionPill = [[UILabel alloc] init];
    _versionPill.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    _versionPill.textColor = [UIColor systemBlueColor];
    _versionPill.backgroundColor = [[UIColor systemBlueColor] colorWithAlphaComponent:0.12];
    _versionPill.layer.cornerRadius = 11;
    _versionPill.layer.masksToBounds = YES;
    _versionPill.textAlignment = NSTextAlignmentCenter;
    [_versionPill.heightAnchor constraintEqualToConstant:22].active = YES;
    _sizeLabel = [[UILabel alloc] init];
    _sizeLabel.font = [UIFont systemFontOfSize:13];
    _sizeLabel.textColor = [UIColor secondaryLabelColor];
    UIView *spacer = [[UIView alloc] init];
    [spacer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _actionButton = [self makeEntryButton];
    _actionButton.tag = 1;
    UIStackView *actionRow = [[UIStackView alloc] initWithArrangedSubviews:@[_versionPill, _sizeLabel, spacer, _actionButton]];
    actionRow.axis = UILayoutConstraintAxisHorizontal;
    actionRow.spacing = 8;
    actionRow.alignment = UIStackViewAlignmentCenter;

    _progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progressView.hidden = YES;

    _expandedStack = [[UIStackView alloc] init];
    _expandedStack.axis = UILayoutConstraintAxisVertical;
    _expandedStack.spacing = 8;
    _expandedStack.hidden = YES;

    UIStackView *outer = [[UIStackView alloc] initWithArrangedSubviews:@[header, actionRow, _progressView, _expandedStack]];
    outer.axis = UILayoutConstraintAxisVertical;
    outer.spacing = 10;
    outer.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:outer];
    [NSLayoutConstraint activateConstraints:@[
        [outer.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:14],
        [outer.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-14],
        [outer.topAnchor constraintEqualToAnchor:cv.topAnchor constant:12],
        [outer.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-12],
    ]];
    return self;
}

- (UIButton *)makeEntryButton {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    b.layer.cornerRadius = 17;
    b.layer.masksToBounds = YES;
    b.contentEdgeInsets = UIEdgeInsetsMake(7, 14, 7, 14);
    b.imageView.contentMode = UIViewContentModeScaleAspectFit;
    [b setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [b.heightAnchor constraintEqualToConstant:34].active = YES;
    [b setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [b addTarget:self action:@selector(tapEntry:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)tapExpand { if (self.onToggleExpand) self.onToggleExpand(self.groupKey); }
- (void)tapEntry:(UIButton *)b {
    NSString *key = (b.tag == 1) ? self.latestKey : objc_getAssociatedObject(b, "entryKey");
    if (key && self.onAction) self.onAction(key);
}
@end

#pragma mark - 源详情页

@interface SourceDetailViewController () <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating>
@end

@implementation SourceDetailViewController {
    NSDictionary *_meta;
    UITableView *_table;
    UILabel *_emptyLabel;
    UISearchController *_search;
    NSArray<NSDictionary *> *_groups;
    NSArray<NSDictionary *> *_shownAll;   // 过滤后的全部
    NSArray<NSDictionary *> *_shown;      // 当前已展示（分页前 N 个，滚动到底部再加）
    NSInteger _displayLimit;
    NSString *_announcementCache;
    BOOL _announcementCacheValid;
    NSMutableSet<NSString *> *_expandedKeys;
    BOOL _syncing;
    BOOL _announcementExpanded;
    NSDictionary<NSString *, NSDictionary *> *_entryByKey;
}

- (instancetype)initWithSource:(NSDictionary *)meta {
    self = [super init];
    if (self) { _meta = meta; _expandedKeys = [NSMutableSet set]; }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _meta[@"name"];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    _groups = @[];
    _shownAll = @[];
    _shown = @[];
    _displayLimit = 100;

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 118;
    _table.sectionHeaderTopPadding = 0;
    [self.view addSubview:_table];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"]
        style:UIBarButtonItemStylePlain target:self action:@selector(onSync)];

    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.searchResultsUpdater = self;
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.searchBar.placeholder = CL(@"在这个源里搜索", @"Search this source");
    self.navigationItem.searchController = _search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    _emptyLabel = [[UILabel alloc] init];
    _emptyLabel.textColor = [UIColor secondaryLabelColor];
    _emptyLabel.font = [UIFont systemFontOfSize:15];
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.numberOfLines = 0;
    [self.view addSubview:_emptyLabel];

    // 先把公告/骨架上屏（meta 里就有），分组在后台算完再刷新列表
    _emptyLabel.text = CL(@"正在加载…", @"Loading…");
    _emptyLabel.hidden = [self announcement] != nil;
    [_table reloadData];
    [self reloadGroups];
    // 没同步过，或是旧版本同步的（meta 里还没有公告字段）→ 自动同步一次补上
    if (!_syncing && ([_meta[@"lastSync"] doubleValue] == 0 || !_meta[@"message"])) [self onSync];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // 只刷可见行（下载状态变化），大源全表 reloadData 很卡
    NSArray *vis = [_table indexPathsForVisibleRows];
    if (vis.count) [_table reloadRowsAtIndexPaths:vis withRowAnimation:UITableViewRowAnimationNone];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _table.frame = self.view.bounds;
    _emptyLabel.frame = CGRectInset(self.view.bounds, 32, 180);
}

- (void)reloadGroups {
    // 大源（两万多条）读索引+分组放后台，页面先打开不卡死
    NSString *sid = _meta[@"id"];
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *groups = [SourceStore groupedAppsForSource:sid];
        NSMutableDictionary *byKey = [NSMutableDictionary dictionary];
        for (NSDictionary *g in groups)
            for (NSDictionary *e in g[@"versions"])
                byKey[[NSString stringWithFormat:@"%@|%@|%@", sid, e[@"b"], e[@"v"]]] = e;
        dispatch_async(dispatch_get_main_queue(), ^{
            SourceDetailViewController *ss = ws;
            if (!ss) return;
            ss->_groups = groups;
            ss->_entryByKey = byKey;
            [ss finishReloadGroups];
        });
    });
}

- (void)finishReloadGroups {
    _displayLimit = 100;
    _announcementCacheValid = NO;
    [self applyFilter:_search.searchBar.text];
    NSDictionary *fresh = [SourceStore sourceWithId:_meta[@"id"]];
    if (fresh) { _meta = fresh; self.title = _meta[@"name"]; }
    _emptyLabel.text = _syncing ? CL(@"正在同步…", @"Syncing…")
        : ([_meta[@"lastSync"] doubleValue] == 0 ? CL(@"这个源还没同步\n点击右上侧刷新拉取应用列表", @"Not synced yet.\nTap refresh to fetch the app list.")
                                                 : CL(@"没有匹配的应用", @"No matching apps."));
    _emptyLabel.hidden = _shown.count > 0;
    [_table reloadData];
}

- (void)applyFilter:(NSString *)q {
    q = [q stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    if (!q.length) {
        _shownAll = _groups;
    } else {
        NSMutableArray *out = [NSMutableArray array];
        for (NSDictionary *g in _groups) {
            // 预建小写搜索键，不再逐组 lowercase
            NSString *key = g[@"q"] ?: [[NSString stringWithFormat:@"%@\n%@", g[@"name"] ?: @"", g[@"bid"] ?: @""] lowercaseString];
            if ([key rangeOfString:q].location != NSNotFound) [out addObject:g];
        }
        _shownAll = out;
    }
    // 只展示前 N 个：两万多个 section 一次全建是打开/滚动卡的主因，滚到底部再追加
    NSInteger n = MIN(_displayLimit, (NSInteger)_shownAll.count);
    _shown = [_shownAll subarrayWithRange:NSMakeRange(0, n)];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    _displayLimit = 100;
    [self applyFilter:searchController.searchBar.text];
    _emptyLabel.hidden = _shown.count > 0;
    [_table reloadData];
}

- (void)onSync {
    if (_syncing) return;
    _syncing = YES;
    _emptyLabel.text = CL(@"正在同步…", @"Syncing…");
    _emptyLabel.hidden = _shown.count > 0;
    __weak typeof(self) ws = self;
    [SourceStore syncSource:_meta completion:^(BOOL ok, NSString *error) {
        SourceDetailViewController *ss = ws;
        if (ss) ss->_syncing = NO;
        [ss reloadGroups];
        if (ok && [[SourceStore sourceWithId:ss->_meta[@"id"]][@"needsUDID"] integerValue] == 1) {
            UIAlertController *ac = [UIAlertController
                alertControllerWithTitle:CL(@"解锁 UDID", @"Unlock UDID")
                message:CL(@"这个源仍未解锁，当前 UDID 可能不对。确认输入已解锁的设备 UDID 后将重新同步。",
                           @"Still locked; the current UDID may be wrong. Confirm the unlocked UDID to sync again.")
                preferredStyle:UIAlertControllerStyleAlert];
            [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                tf.placeholder = @"00008160-XXXXXXXXXXXXXXXX";
                tf.text = [CertStore thisDeviceUDID] ?: @"";
                tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
                tf.autocorrectionType = UITextAutocorrectionTypeNo;
            }];
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"保存并同步", @"Save & Sync")
                style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                NSString *v = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:
                               [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (v.length) { [CertStore setThisDeviceUDID:v manual:YES]; [ws onSync]; }
            }]];
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
            [ws presentViewController:ac animated:YES completion:nil];
            return;
        }
        if (!ok) {
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"同步失败", @"Sync failed")
                message:error ?: @"" preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"好", @"OK") style:UIAlertActionStyleDefault handler:nil]];
            [ws presentViewController:ac animated:YES completion:nil];
        }
    }];
}

#pragma mark 下载动作

- (NSString *)keyForEntry:(NSDictionary *)e {
    return [NSString stringWithFormat:@"%@|%@|%@", _meta[@"id"], e[@"b"], e[@"v"]];
}

- (NSString *)groupKeyForGroup:(NSDictionary *)g {
    return [NSString stringWithFormat:@"%@|%@", g[@"bid"] ?: @"", g[@"name"] ?: @""];
}

- (NSDictionary *)entryForKey:(NSString *)key {
    return _entryByKey[key];
}

- (void)refreshRowForKey:(NSString *)key {
    NSInteger offset = [self announcement] ? 1 : 0;
    for (NSUInteger i = 0; i < _shown.count; i++) {
        for (NSDictionary *e in _shown[i][@"versions"]) {
            if ([[self keyForEntry:e] isEqualToString:key]) {
                [_table reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:offset + (NSInteger)i]]
                              withRowAnimation:UITableViewRowAnimationNone];
                return;
            }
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
            SourceDetailViewController *ss = ws;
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

#pragma mark 表格（公告 + 每应用一张独立卡片）

- (NSString *)announcement {
    if (_search.searchBar.text.length) return nil;
    if (!_announcementCacheValid) {
        NSString *msg = [_meta[@"message"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        _announcementCache = msg.length ? msg : nil;
        _announcementCacheValid = YES;
    }
    return _announcementCache;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return ([self announcement] ? 1 : 0) + (NSInteger)_shown.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 1;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    NSInteger offset = [self announcement] ? 1 : 0;
    if (offset && section == 0) return 12;
    if (section == offset) return _groups.count ? 30 : 6;
    return 6;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return 6;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    NSInteger offset = [self announcement] ? 1 : 0;
    if (section != offset || !_groups.count) return nil;
    return [NSString stringWithFormat:CL(@"%ld 个应用 · %ld 条版本记录", @"%ld apps · %ld version entries"),
        (long)[_meta[@"appKinds"] integerValue], (long)[_meta[@"entryCount"] integerValue]];
}

- (void)styleEntryButton:(UIButton *)b forEntry:(NSDictionary *)e key:(NSString *)key {
    BOOL downloading = [[DownloadManager shared] isDownloading:key];
    BOOL downloaded = [[NSFileManager defaultManager] fileExistsAtPath:[DownloadManager destinationPathForKey:key]];
    NSString *title; NSString *icon; UIColor *color;
    if (downloading) {
        double f = [[DownloadManager shared] progressForKey:key];
        title = [NSString stringWithFormat:CL(@"取消 %.0f%%", @"Cancel %.0f%%"), f * 100];
        icon = @"xmark.circle.fill"; color = [UIColor systemRedColor];
    } else if (downloaded) {
        title = CL(@"处理", @"Process"); icon = @"wrench.and.screwdriver.fill"; color = [UIColor systemBlueColor];
    } else if ([e[@"l"] integerValue] == 1) {
        title = CL(@"解锁", @"Unlock"); icon = @"lock.fill"; color = [UIColor systemOrangeColor];
    } else if ([e[@"z"] integerValue] == 1) {
        title = CL(@"蓝奏云", @"Lanzou"); icon = @"cloud.fill"; color = [UIColor secondaryLabelColor];
    } else {
        title = CL(@"下载", @"Get"); icon = @"arrow.down.circle.fill"; color = [UIColor systemBlueColor];
    }
    [b setTitle:[NSString stringWithFormat:@" %@", title] forState:UIControlStateNormal];
    [b setImage:[UIImage systemImageNamed:icon
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]
        forState:UIControlStateNormal];
    [b setTitleColor:color forState:UIControlStateNormal];
    b.tintColor = color;
    b.backgroundColor = [color colorWithAlphaComponent:0.14];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *ann = [self announcement];
    NSInteger offset = ann ? 1 : 0;
    if (ann && indexPath.section == 0) {
        SourceAnnouncementCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ann"];
        if (!cell) cell = [[SourceAnnouncementCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ann"];
        cell.bodyLabel.text = ann;
        BOOL longText = ann.length > 120 || [ann componentsSeparatedByString:@"\n"].count > 4;
        cell.bodyLabel.numberOfLines = _announcementExpanded ? 0 : 4;
        cell.toggleLabel.text = longText ? (_announcementExpanded ? CL(@"收起", @"Less") : CL(@"展开", @"More")) : @"";
        return cell;
    }
    SourceAppCardCell *cell = [tableView dequeueReusableCellWithIdentifier:@"card"];
    if (!cell) cell = [[SourceAppCardCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"card"];
    NSDictionary *g = _shown[indexPath.section - offset];
    NSArray *versions = g[@"versions"];
    NSDictionary *latest = versions.firstObject;
    NSString *gkey = [self groupKeyForGroup:g];
    BOOL expanded = [_expandedKeys containsObject:gkey];
    BOOL expandable = versions.count > 1 || [g[@"bid"] length] > 0;

    cell.groupKey = gkey;
    cell.nameLabel.text = g[@"name"];
    NSMutableString *detail = [NSMutableString stringWithFormat:@"v%@", latest[@"v"] ?: @""];
    if (versions.count > 1) [detail appendFormat:CL(@" · 共 %ld 个版本", @" · %ld versions"), (long)versions.count];
    if ([g[@"sub"] length]) [detail appendFormat:@" · %@", g[@"sub"]];
    cell.detailLabel.text = detail;

    cell.expandButton.hidden = !expandable;
    [cell.expandButton setTitle:expanded ? CL(@"收起 ⌃", @"Less ⌃") : CL(@"展开 ⌄", @"More ⌄") forState:UIControlStateNormal];

    cell.iconURL = g[@"icon"];
    cell.iconView.image = RoundedIcon(nil, g[@"name"], 52);
    NSString *iconURL = g[@"icon"];
    __weak SourceAppCardCell *wc = cell;
    [SourceIconLoader loadIcon:iconURL completion:^(UIImage *img) {
        if (img && wc && [wc.iconURL isEqualToString:iconURL]) wc.iconView.image = RoundedIcon(img, g[@"name"], 52);
    }];

    cell.versionPill.text = [NSString stringWithFormat:@"  v%@  ", latest[@"v"] ?: @""];
    // 未展开也显示更新日期，和展开区旧版本行一致：日期 · 大小
    NSString *dateText = FmtDate(latest[@"d"]);
    cell.sizeLabel.text = dateText.length
        ? [NSString stringWithFormat:@"%@ · %@", dateText, FmtSize([latest[@"s"] longLongValue])]
        : FmtSize([latest[@"s"] longLongValue]);
    NSString *latestKey = [self keyForEntry:latest];
    cell.latestKey = latestKey;
    [self styleEntryButton:cell.actionButton forEntry:latest key:latestKey];

    // 进度条：任一版本在下载就显示
    NSString *dlKey = nil;
    for (NSDictionary *e in versions) {
        NSString *k = [self keyForEntry:e];
        if ([[DownloadManager shared] isDownloading:k]) { dlKey = k; break; }
    }
    cell.progressView.hidden = !dlKey;
    if (dlKey) cell.progressView.progress = (float)[[DownloadManager shared] progressForKey:dlKey];

    // 展开区：Bundle ID + 其他版本
    for (UIView *v in [cell.expandedStack.arrangedSubviews copy]) {
        [cell.expandedStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    cell.expandedStack.hidden = !expanded;
    if (expanded) {
        if ([g[@"bid"] length]) {
            UILabel *bid = [[UILabel alloc] init];
            bid.text = g[@"bid"];
            bid.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
            bid.textColor = [UIColor tertiaryLabelColor];
            bid.numberOfLines = 1;
            [cell.expandedStack addArrangedSubview:bid];
        }
        for (NSUInteger i = 1; i < versions.count; i++) {
            NSDictionary *e = versions[i];
            NSString *k = [self keyForEntry:e];
            UILabel *lab = [[UILabel alloc] init];
            NSMutableString *t = [NSMutableString stringWithFormat:@"v%@", e[@"v"] ?: @""];
            if ([FmtDate(e[@"d"]) length]) [t appendFormat:@" · %@", FmtDate(e[@"d"])];
            if ([e[@"s"] longLongValue] > 0) [t appendFormat:@" · %@", FmtSize([e[@"s"] longLongValue])];
            lab.text = t;
            lab.font = [UIFont systemFontOfSize:14];
            lab.textColor = [UIColor secondaryLabelColor];
            UIView *sp = [[UIView alloc] init];
            [sp setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
            UIButton *b = [cell makeEntryButton];
            objc_setAssociatedObject(b, "entryKey", k, OBJC_ASSOCIATION_COPY_NONATOMIC);
            [self styleEntryButton:b forEntry:e key:k];
            UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[lab, sp, b]];
            row.axis = UILayoutConstraintAxisHorizontal;
            row.spacing = 8;
            row.alignment = UIStackViewAlignmentCenter;
            [cell.expandedStack addArrangedSubview:row];
        }
    }

    __weak typeof(self) ws = self;
    cell.onAction = ^(NSString *key) { [ws onActionForKey:key]; };
    cell.onToggleExpand = ^(NSString *gk) {
        SourceDetailViewController *ss = ws;
        if (!ss) return;
        if ([ss->_expandedKeys containsObject:gk]) [ss->_expandedKeys removeObject:gk];
        else [ss->_expandedKeys addObject:gk];
        NSInteger off = [ss announcement] ? 1 : 0;
        for (NSUInteger i = 0; i < ss->_shown.count; i++) {
            if ([[ss groupKeyForGroup:ss->_shown[i]] isEqualToString:gk]) {
                [ss->_table reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:off + (NSInteger)i]]
                                  withRowAnimation:UITableViewRowAnimationAutomatic];
                break;
            }
        }
    };
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger offset = [self announcement] ? 1 : 0;
    NSInteger idx = indexPath.section - offset;
    if (idx >= (NSInteger)_shown.count - 20 && _shown.count < _shownAll.count) {
        NSInteger oldCount = _shown.count;
        _displayLimit += 100;
        [self applyFilter:_search.searchBar.text];
        NSInteger newCount = _shown.count;
        if (newCount > oldCount) {
            NSMutableIndexSet *secs = [NSMutableIndexSet indexSet];
            for (NSInteger i = oldCount; i < newCount; i++) [secs addIndex:offset + i];
            [_table insertSections:secs withRowAnimation:UITableViewRowAnimationNone];
        }
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ([self announcement] && indexPath.section == 0) {
        _announcementExpanded = !_announcementExpanded;
        [_table reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationAutomatic];
    }
}

@end
