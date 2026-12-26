#import "SourcesViewController.h"
#import "SourceStore.h"
#import "SourceDetailViewController.h"
#import "SourceAppViewController.h"
#import "CertStore.h"

static BOOL UseEn(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"]; }
static NSString *CL(NSString *zh, NSString *en) { return UseEn() ? en : zh; }

static NSString *FmtTime(NSTimeInterval t) {
    if (t <= 0) return CL(@"未同步", @"Not synced");
    NSTimeInterval diff = [[NSDate date] timeIntervalSince1970] - t;
    if (diff < 120) return CL(@"刚刚", @"Just now");
    if (diff < 3600) return [NSString stringWithFormat:CL(@"%.0f 分钟前", @"%.0f min ago"), diff / 60];
    if (diff < 86400) return [NSString stringWithFormat:CL(@"%.0f 小时前", @"%.0f h ago"), diff / 3600];
    static NSDateFormatter *fmt;
    if (!fmt) { fmt = [[NSDateFormatter alloc] init]; fmt.dateFormat = @"MM-dd HH:mm"; }
    return [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}

// 圆角图标（远程图或首字占位）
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

#pragma mark - 源列表行

@interface SourceCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *infoLabel;
@property (nonatomic, strong) UILabel *urlLabel;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@end

@implementation SourceCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    UIView *cv = self.contentView;
    _iconView = [[UIImageView alloc] init];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_iconView];
    _nameLabel = [[UILabel alloc] init];
    _nameLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_nameLabel];
    _infoLabel = [[UILabel alloc] init];
    _infoLabel.font = [UIFont systemFontOfSize:13];
    _infoLabel.textColor = [UIColor secondaryLabelColor];
    _infoLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_infoLabel];
    _urlLabel = [[UILabel alloc] init];
    _urlLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    _urlLabel.textColor = [UIColor tertiaryLabelColor];
    _urlLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_urlLabel];
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    _spinner.hidesWhenStopped = YES;
    [cv addSubview:_spinner];
    [NSLayoutConstraint activateConstraints:@[
        [_iconView.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:14],
        [_iconView.topAnchor constraintEqualToAnchor:cv.topAnchor constant:12],
        [_iconView.widthAnchor constraintEqualToConstant:52],
        [_iconView.heightAnchor constraintEqualToConstant:52],
        [_nameLabel.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:12],
        [_nameLabel.topAnchor constraintEqualToAnchor:cv.topAnchor constant:12],
        [_nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_spinner.leadingAnchor constant:-8],
        [_infoLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
        [_infoLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:3],
        [_infoLabel.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-14],
        [_urlLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
        [_urlLabel.topAnchor constraintEqualToAnchor:_infoLabel.bottomAnchor constant:3],
        [_urlLabel.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-14],
        [_urlLabel.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-12],
        [_spinner.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-16],
        [_spinner.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor],
    ]];
    return self;
}
@end

#pragma mark - 顶部统计卡（做成表格行：宽度由表格决定，与下面的源列表卡片永远等宽、同样避让外屏右侧栏）

@interface SourceStatsCell : UITableViewCell
@property (nonatomic, strong) UILabel *statSources;
@property (nonatomic, strong) UILabel *statSynced;
@property (nonatomic, strong) UILabel *statApps;
@property (nonatomic, copy) void (^onRefresh)(void);
@end

@implementation SourceStatsCell {
    UILabel *_title;
    UILabel *_sub;
    UIButton *_btnRefresh;
    UIView *_box1, *_box2, *_box3;
    UILabel *_cap1, *_cap2, *_cap3;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *cv = self.contentView;

    _title = [[UILabel alloc] init];
    _title.text = CL(@"发现软件", @"Discover");
    _title.font = [UIFont boldSystemFontOfSize:26];
    [cv addSubview:_title];
    _sub = [[UILabel alloc] init];
    _sub.text = CL(@"点击右上侧+号添加订阅源。", @"Tap + at the top right to add a source.");
    _sub.font = [UIFont systemFontOfSize:13];
    _sub.textColor = [UIColor secondaryLabelColor];
    _sub.numberOfLines = 2;
    [cv addSubview:_sub];

    // 卡片上只留刷新一个圆钮（添加和更多在导航栏悬浮，和订阅源页的返回/刷新钮同款）
    _btnRefresh = [UIButton buttonWithType:UIButtonTypeSystem];
    [_btnRefresh setImage:[UIImage systemImageNamed:@"arrow.clockwise"] forState:UIControlStateNormal];
    _btnRefresh.backgroundColor = [UIColor tertiarySystemBackgroundColor];
    _btnRefresh.layer.cornerRadius = 22;
    _btnRefresh.tintColor = [UIColor labelColor];
    [cv addSubview:_btnRefresh];
    [_btnRefresh addTarget:self action:@selector(tapRefresh) forControlEvents:UIControlEventTouchUpInside];

    _statSources = [[UILabel alloc] init];
    _statSynced = [[UILabel alloc] init];
    _statApps = [[UILabel alloc] init];
    _cap1 = [[UILabel alloc] init]; _cap1.text = CL(@"订阅", @"Sources");
    _cap2 = [[UILabel alloc] init]; _cap2.text = CL(@"已同步", @"Synced");
    _cap3 = [[UILabel alloc] init]; _cap3.text = CL(@"应用", @"Apps");
    NSArray<UILabel *> *nums = @[_statSources, _statSynced, _statApps];
    NSArray<UILabel *> *caps = @[_cap1, _cap2, _cap3];
    NSMutableArray *boxes = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        UIView *box = [[UIView alloc] init];
        box.backgroundColor = [UIColor tertiarySystemBackgroundColor];
        box.layer.cornerRadius = 12;
        box.layer.masksToBounds = YES;
        nums[i].font = [UIFont boldSystemFontOfSize:20];
        caps[i].font = [UIFont systemFontOfSize:12];
        caps[i].textColor = [UIColor secondaryLabelColor];
        [box addSubview:nums[i]];
        [box addSubview:caps[i]];
        [cv addSubview:box];
        [boxes addObject:box];
    }
    _box1 = boxes[0]; _box2 = boxes[1]; _box3 = boxes[2];
    return self;
}

- (void)tapRefresh { if (self.onRefresh) self.onRefresh(); }

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.contentView.bounds.size.width;
    _btnRefresh.frame = CGRectMake(W - 60, 18, 44, 44);
    _title.frame = CGRectMake(18, 20, W - 84, 32);
    _sub.frame = CGRectMake(18, 56, W - 84, 36);
    CGFloat bw = (W - 36 - 16) / 3.0;
    NSArray<UIView *> *boxes = @[_box1, _box2, _box3];
    NSArray<UILabel *> *nums = @[_statSources, _statSynced, _statApps];
    NSArray<UILabel *> *caps = @[_cap1, _cap2, _cap3];
    for (int i = 0; i < 3; i++) {
        boxes[i].frame = CGRectMake(18 + i * (bw + 8), 104, bw, 58);
        nums[i].frame = CGRectMake(12, 7, bw - 20, 26);
        caps[i].frame = CGRectMake(12, 34, bw - 20, 18);
    }
}

@end

#pragma mark - 主页

@interface SourcesViewController () <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating, UIDocumentPickerDelegate>
@end

@implementation SourcesViewController {
    UITableView *_table;
    UIBarButtonItem *_btnMore;
    UILabel *_emptyLabel;
    UISearchController *_search;
    NSArray<NSDictionary *> *_sources;
    NSMutableSet<NSString *> *_syncing;
    NSArray<NSDictionary *> *_results; // 搜索结果：group + sourceId/sourceName
    BOOL _searching;
    NSInteger _searchGen;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = CL(@"发现", @"Discover");
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    _sources = @[];
    _syncing = [NSMutableSet set];
    _results = @[];

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 92;
    _table.sectionHeaderTopPadding = 0;
    [_table registerClass:[SourceCell class] forCellReuseIdentifier:@"src"];
    [_table registerClass:[UITableViewCell class] forCellReuseIdentifier:@"app"];
    [self.view addSubview:_table];

    [_table registerClass:[SourceStatsCell class] forCellReuseIdentifier:@"stats"];

    // 导航栏右上角：添加 + 「更多」菜单（导出/导入订阅），iOS 27 悬浮玻璃圆钮；刷新留在统计卡上
    __weak typeof(self) wsMenu = self;
    UIAction *actExport = [UIAction actionWithTitle:CL(@"导出订阅", @"Export Sources")
        image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil
        handler:^(__kindof UIAction *a) { [wsMenu onExportSources]; }];
    UIAction *actImport = [UIAction actionWithTitle:CL(@"导入订阅", @"Import Sources")
        image:[UIImage systemImageNamed:@"square.and.arrow.down"] identifier:nil
        handler:^(__kindof UIAction *a) { [wsMenu onImportSources]; }];
    // 图标用不带圈的 ellipsis：玻璃圆钮本身就是圈，再套一个圈就重复了
    _btnMore = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis"]
                                                style:UIBarButtonItemStylePlain target:nil action:nil];
    UIAction *actUDID = [UIAction actionWithTitle:CL(@"解锁 UDID", @"Unlock UDID")
        image:[UIImage systemImageNamed:@"lock.open"] identifier:nil
        handler:^(__kindof UIAction *a) { [wsMenu promptUnlockUDIDForSource:nil]; }];
    _btnMore.menu = [UIMenu menuWithChildren:@[actExport, actImport, actUDID]];
    // 添加和更多都放导航栏，两个独立按钮：中间加固定间隔分成两组，
    // 再关掉共享背景（sharesBackground 是 iOS 26+ 属性，16.5 SDK 无头文件，用 KVC 守卫设置）。
    // 外屏竖排栏的堆叠 = 横排从左到右映射到从上到下（真机验证：数组首项在栏里靠下），
    // 所以数组里 ⋯ 放前面、+ 放后面，栏里才是 + 在上、⋯ 在下
    UIBarButtonItem *btnAdd = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                              target:self action:@selector(promptAddSource)];
    UIBarButtonItem *gap = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace
                                                                          target:nil action:nil];
    gap.width = 8;
    for (UIBarButtonItem *b in @[btnAdd, _btnMore]) {
        if ([[b class] instancesRespondToSelector:@selector(setSharesBackground:)]) {
            [b setValue:@NO forKey:@"sharesBackground"];
        }
    }
    self.navigationItem.rightBarButtonItems = @[_btnMore, gap, btnAdd];

    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.searchResultsUpdater = self;
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.searchBar.placeholder = CL(@"搜索所有软件源", @"Search all sources");
    self.navigationItem.searchController = _search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    _emptyLabel = [[UILabel alloc] init];
    _emptyLabel.text = CL(@"还没有订阅源\n点击右上侧+号添加订阅源", @"No sources yet.\nTap + at the top right to add a source.");
    _emptyLabel.textColor = [UIColor secondaryLabelColor];
    _emptyLabel.font = [UIFont systemFontOfSize:15];
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.numberOfLines = 0;
    [self.view addSubview:_emptyLabel];

    [self reloadSources];
    [self removeSeededSourceIfNeeded];
    [self reloadSources];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadSources];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _table.frame = self.view.bounds;
    _emptyLabel.frame = CGRectInset(self.view.bounds, 32, 200);
}

#pragma mark 数据

- (void)reloadSources {
    _sources = [SourceStore allSources];
    _emptyLabel.hidden = _sources.count > 0 || _searching;
    [_table reloadData];
}

// 4.3.0/4.3.1 曾内置预置过果多官方源，用户要求去掉、自己手动添加：
// 只清一次——被预置过的设备上把那条源删掉；之后用户再手动加同地址也不会被误删
- (void)removeSeededSourceIfNeeded {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud boolForKey:@"seededSourceRemoved"]) return;
    [ud setBool:YES forKey:@"seededSourceRemoved"];
    if (![ud boolForKey:@"sourcesSeeded"]) return; // 没被预置过的设备不用清
    for (NSDictionary *m in [SourceStore allSources]) {
        if ([m[@"url"] isEqualToString:@"https://dl.oneduo.app/guoduo/guoduo.json"]) {
            [SourceStore deleteSource:m[@"id"]];
        }
    }
}

- (void)syncSource:(NSDictionary *)meta quiet:(BOOL)quiet {
    NSString *sid = meta[@"id"];
    if ([_syncing containsObject:sid]) return;
    [_syncing addObject:sid];
    [_table reloadData];
    __weak typeof(self) ws = self;
    NSMutableSet<NSString *> *syncingSet = _syncing;
    [SourceStore syncSource:meta completion:^(BOOL ok, NSString *error) {
        [syncingSet removeObject:sid];
        [ws reloadSources];
        if (ok && [[SourceStore sourceWithId:sid][@"needsUDID"] integerValue] == 1) {
            [ws promptUnlockUDIDForSource:[SourceStore sourceWithId:sid]];
            return;
        }
        if (!ok && !quiet) {
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"同步失败", @"Sync failed")
                message:[NSString stringWithFormat:@"%@\n%@", meta[@"name"], error ?: @""]
                preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"好", @"OK") style:UIAlertActionStyleDefault handler:nil]];
            [ws presentViewController:ac animated:YES completion:nil];
        }
    }];
}


// 查看/修改用于订阅源解锁的本机 UDID；source 非空时保存后立即重新同步该源
- (void)promptUnlockUDIDForSource:(NSDictionary *)source {
    NSString *cur = [CertStore thisDeviceUDID] ?: @"";
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:CL(@"解锁 UDID", @"Unlock UDID")
        message:source ? CL(@"这个源仍未解锁，当前 UDID 可能不对。确认输入已解锁的设备 UDID 后将重新同步。",
                             @"Still locked; the current UDID may be wrong. Confirm the unlocked UDID to sync again.")
                       : CL(@"订阅源解锁时使用的本机 UDID。留空保存可清除手动指定。",
                             @"Device UDID used to unlock sources. Save empty to clear the manual value.")
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"00008160-XXXXXXXXXXXXXXXX";
        tf.text = cur;
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"保存", @"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *v = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (v.length) [CertStore setThisDeviceUDID:v manual:YES];
        else [CertStore clearThisDeviceUDID];
        if (source && v.length) [ws syncSource:source quiet:NO];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)refreshAllSources {
    for (NSDictionary *m in _sources) [self syncSource:m quiet:NO];
    if (!_sources.count) [self promptAddSource];
}

- (void)promptAddSource {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"添加软件源", @"Add Source")
        message:CL(@"粘贴源地址（AltStore 格式的 JSON 链接）", @"Paste a source URL (an AltStore-format JSON link).")
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"https://example.com/appstore";
        tf.keyboardType = UIKeyboardTypeURL;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        NSString *clip = [UIPasteboard generalPasteboard].string;
        if ([clip hasPrefix:@"http"]) tf.text = clip;
    }];
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"添加并同步", @"Add & Sync") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *url = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![url hasPrefix:@"http"]) return;
        for (NSDictionary *m in [SourceStore allSources]) {
            if ([m[@"url"] isEqualToString:url]) { [ws syncSource:m quiet:NO]; return; }
        }
        NSDictionary *meta = [SourceStore addSourceWithURL:url];
        [ws reloadSources];
        [ws syncSource:meta quiet:NO];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark 导出 / 导入订阅

- (void)showSimpleAlert:(NSString *)title message:(NSString *)message {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"好", @"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

// 导出：所有订阅链接写进一个文本文件（一行一个），走系统分享
- (void)onExportSources {
    NSArray *sources = [SourceStore allSources];
    if (!sources.count) {
        [self showSimpleAlert:CL(@"还没有订阅源可导出", @"Nothing to export")
                      message:CL(@"先添加至少一个订阅源。", @"Add at least one source first.")];
        return;
    }
    NSMutableString *txt = [NSMutableString string];
    for (NSDictionary *m in sources) [txt appendFormat:@"%@\n", m[@"url"]];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:CL(@"IPA工具订阅源.txt", @"IPA-Tools-sources.txt")];
    NSError *err = nil;
    if (![txt writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&err]) {
        [self showSimpleAlert:CL(@"导出失败", @"Export failed") message:err.localizedDescription ?: @""];
        return;
    }
    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]]
                                                                     applicationActivities:nil];
    av.popoverPresentationController.barButtonItem = _btnMore;
    [self presentViewController:av animated:YES completion:nil];
}

// 导入：选一个订阅文件（导出的 txt，或一行一个链接的文本/JSON）
- (void)onImportSources {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initWithDocumentTypes:@[@"public.plain-text", @"public.json"]
                       inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.count) [self importFromFile:urls.firstObject];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    [self importFromFile:url];
}

// 从文件内容里提取源地址：JSON（字符串数组 / 带 url 的对象数组 / {sources:[...]}）或纯文本一行一个
- (NSArray<NSString *> *)parseSourceURLsFromData:(NSData *)data {
    if (!data.length) return @[];
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    void (^push)(NSString *) = ^(NSString *u) {
        u = [u stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (([u hasPrefix:@"https://"] || [u hasPrefix:@"http://"]) && ![seen containsObject:u]) {
            [seen addObject:u];
            [out addObject:u];
        }
    };
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSArray *arr = nil;
    if ([json isKindOfClass:[NSArray class]]) arr = json;
    else if ([json isKindOfClass:[NSDictionary class]]) arr = json[@"sources"] ?: json[@"urls"];
    if ([arr isKindOfClass:[NSArray class]]) {
        for (id item in arr) {
            if ([item isKindOfClass:[NSString class]]) push(item);
            else if ([item isKindOfClass:[NSDictionary class]]) push(item[@"url"] ?: item[@"sourceURL"] ?: @"");
        }
        if (out.count) return out;
    }
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) push(line);
    return out;
}

- (void)importFromFile:(NSURL *)url {
    NSData *data = [NSData dataWithContentsOfURL:url];
    // 导入模式下系统给的是 Inbox 里的副本，读完删掉
    if ([url.path containsString:@"/Documents/Inbox/"]) [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
    NSArray<NSString *> *urls = [self parseSourceURLsFromData:data];
    if (!urls.count) {
        [self showSimpleAlert:CL(@"没找到订阅链接", @"No source links found")
                      message:CL(@"这个文件里没有可导入的源地址（每行一个 http 链接，或本应用导出的订阅文件）。", @"No importable source URLs in this file (one http link per line, or a sources file exported by this app).")];
        return;
    }
    NSMutableSet *existing = [NSMutableSet set];
    for (NSDictionary *m in [SourceStore allSources]) [existing addObject:m[@"url"]];
    NSInteger added = 0, skipped = 0;
    NSMutableArray *toSync = [NSMutableArray array];
    for (NSString *u in urls) {
        if ([existing containsObject:u]) { skipped++; continue; }
        [existing addObject:u];
        [toSync addObject:[SourceStore addSourceWithURL:u]];
        added++;
    }
    [self reloadSources];
    for (NSDictionary *m in toSync) [self syncSource:m quiet:YES];
    [self showSimpleAlert:CL(@"导入完成", @"Import done")
                  message:[NSString stringWithFormat:CL(@"新增 %ld 个订阅源，跳过 %ld 个已存在的。新增的源正在后台同步。", @"Added %ld sources and skipped %ld already present. New sources are syncing in the background."), (long)added, (long)skipped]];
}

#pragma mark 搜索

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *q = [searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    _searching = searchController.isActive && q.length > 0;
    NSInteger gen = ++_searchGen;
    if (!_searching) { _results = @[]; [_table reloadData]; _emptyLabel.hidden = _sources.count > 0; return; }
    NSString *ql = q.lowercaseString;
    NSArray *sources = _sources;
    __weak typeof(self) ws = self;
    // 全源搜索放后台（大源上万条不卡输入），代次守卫丢弃过期结果
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *found = [NSMutableArray array];
        for (NSDictionary *m in sources) {
            NSArray *entries = [SourceStore indexEntriesForSource:m[@"id"]];
            if (!entries.count) continue;
            NSMutableArray *matched = [NSMutableArray array];
            for (NSDictionary *e in entries) {
                NSString *key = e[@"k"] ?: [[NSString stringWithFormat:@"%@\n%@", e[@"n"] ?: @"", e[@"b"] ?: @""] lowercaseString];
                if ([key rangeOfString:ql].location != NSNotFound) [matched addObject:e];
            }
            for (NSDictionary *g in [SourceStore groupedAppsForEntries:matched]) {
                NSMutableDictionary *row = [g mutableCopy];
                row[@"sourceId"] = m[@"id"];
                row[@"sourceName"] = m[@"name"];
                [found addObject:row];
            }
        }
        [found sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [b[@"latestTs"] compare:a[@"latestTs"]];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            SourcesViewController *ss = ws;
            if (!ss || gen != ss->_searchGen) return;
            ss->_results = found;
            ss->_emptyLabel.hidden = YES;
            [ss->_table reloadData];
        });
    });
}

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return _searching ? 1 : 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (_searching) return (NSInteger)_results.count;
    return section == 0 ? 1 : (NSInteger)_sources.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!_searching && indexPath.section == 0) return 178; // 统计卡固定高
    return UITableViewAutomaticDimension;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (_searching) return [NSString stringWithFormat:CL(@"搜索结果（%ld）", @"Results (%ld)"), (long)_results.count];
    if (section == 0) return nil;
    return _sources.count ? [NSString stringWithFormat:CL(@"全部软件源（%ld）", @"All Sources (%ld)"), (long)_sources.count] : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!_searching && indexPath.section == 0) {
        SourceStatsCell *cell = [tableView dequeueReusableCellWithIdentifier:@"stats" forIndexPath:indexPath];
        NSInteger synced = 0;
        NSInteger apps = 0;
        for (NSDictionary *m in _sources) {
            if ([m[@"lastSync"] doubleValue] > 0) synced++;
            apps += [m[@"appKinds"] integerValue];
        }
        cell.statSources.text = [NSString stringWithFormat:@"%ld", (long)_sources.count];
        cell.statSynced.text = [NSString stringWithFormat:@"%ld", (long)synced];
        cell.statApps.text = [NSString stringWithFormat:@"%ld", (long)apps];
        __weak typeof(self) ws = self;
        cell.onRefresh = ^{ [ws refreshAllSources]; };
        return cell;
    }
    if (_searching) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"app" forIndexPath:indexPath];
        NSDictionary *g = _results[indexPath.row];
        cell.textLabel.text = g[@"name"];
        cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        NSDictionary *latest = [g[@"versions"] firstObject];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"v%@ · %@ · %@",
            latest[@"v"] ?: @"", g[@"bid"], g[@"sourceName"]];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.imageView.image = RoundedIcon(nil, g[@"name"], 40);
        NSString *iconURL = g[@"icon"];
        __weak UITableViewCell *wc = cell;
        [SourceIconLoader loadIcon:iconURL completion:^(UIImage *img) {
            if (img && wc) wc.imageView.image = RoundedIcon(img, g[@"name"], 40);
        }];
        return cell;
    }
    SourceCell *cell = [tableView dequeueReusableCellWithIdentifier:@"src" forIndexPath:indexPath];
    NSDictionary *m = _sources[indexPath.row];
    cell.nameLabel.text = m[@"name"];
    cell.infoLabel.text = [NSString stringWithFormat:CL(@"%ld 个应用  %@", @"%ld apps  %@"),
        (long)[m[@"appKinds"] integerValue], FmtTime([m[@"lastSync"] doubleValue])];
    cell.urlLabel.text = m[@"url"];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    BOOL syncing = [_syncing containsObject:m[@"id"]];
    if (syncing) [cell.spinner startAnimating]; else [cell.spinner stopAnimating];
    cell.iconView.image = RoundedIcon(nil, m[@"name"], 52);
    NSString *iconURL = m[@"iconURL"];
    __weak SourceCell *wc = cell;
    [SourceIconLoader loadIcon:iconURL completion:^(UIImage *img) {
        if (img && wc) wc.iconView.image = RoundedIcon(img, m[@"name"], 52);
    }];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!_searching && indexPath.section == 0) return; // 统计卡不可点
    if (_searching) {
        NSDictionary *g = _results[indexPath.row];
        NSDictionary *meta = [SourceStore sourceWithId:g[@"sourceId"]];
        if (!meta) return;
        SourceAppViewController *vc = [[SourceAppViewController alloc] initWithSource:meta group:g];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    NSDictionary *m = _sources[indexPath.row];
    SourceDetailViewController *vc = [[SourceDetailViewController alloc] initWithSource:m];
    [self.navigationController pushViewController:vc animated:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (_searching || indexPath.section == 0) return nil;
    NSDictionary *m = _sources[indexPath.row];
    __weak typeof(self) ws = self;
    UIContextualAction *sync = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:CL(@"同步", @"Sync") handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [ws syncSource:m quiet:NO];
            done(YES);
        }];
    sync.backgroundColor = [UIColor systemBlueColor];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:CL(@"删除", @"Delete") handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"删除这个源？", @"Delete this source?")
                message:m[@"name"] preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"删除", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
                [SourceStore deleteSource:m[@"id"]];
                [ws reloadSources];
            }]];
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
            [ws presentViewController:ac animated:YES completion:nil];
            done(YES);
        }];
    UIContextualAction *copy = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:CL(@"复制链接", @"Copy Link") handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [UIPasteboard generalPasteboard].string = m[@"url"];
            done(YES);
        }];
    copy.backgroundColor = [UIColor systemGrayColor];
    return [UISwipeActionsConfiguration configurationWithActions:@[del, sync, copy]];
}

@end
