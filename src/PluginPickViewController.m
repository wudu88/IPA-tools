#import "PluginPickViewController.h"
#import <compression.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "zip.h"

static BOOL UseEn(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"]; }
static NSString *CL(NSString *zh, NSString *en) { return UseEn() ? en : zh; }
// 本次运行内被「更新」过的插件（文件名 → 新版本号），列表里给它们不一样的显示
static NSMutableDictionary<NSString *, NSString *> *gUpdatedMarks;

@interface PluginPickViewController () <UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate>
@end

@implementation PluginPickViewController {
    NSArray<NSString *> *_names;
    UITableView *_table;
    UILabel *_emptyLabel;
    UIView *_headerView;
    UILabel *_hintLabel;
    UIView *_bottomBar;
}

+ (NSString *)pluginsDir {
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *dir = [docs stringByAppendingPathComponent:@"Plugins"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (NSArray<NSString *> *)importedNames {
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self pluginsDir] error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *f in files) {
        if ([[f.pathExtension lowercaseString] isEqualToString:@"dylib"]) [out addObject:f];
    }
    return [out sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

+ (NSString *)defaultMethodForName:(NSString *)name {
    return @"main"; // 默认通过主程序，只有选了通过 LoadControl 才走它
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = CL(@"添加插件", @"Add Plugins");
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 60;
    _table.sectionHeaderTopPadding = 0; // 系统默认会在分区头上再叠一层内边距，不清零改 header 高度也没用
    [self.view addSubview:_table];
    _emptyLabel = [[UILabel alloc] init];
    _emptyLabel.text = CL(@"还没有插件，点击右上侧导入 .dylib 或 .zip 文件", @"No plugins yet. Tap Import to add .dylib or .zip files.");
    _emptyLabel.textColor = [UIColor secondaryLabelColor];
    _emptyLabel.font = [UIFont systemFontOfSize:15];
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.numberOfLines = 0;
    [self.view addSubview:_emptyLabel];
    _headerView = [[UIView alloc] init];
    _hintLabel = [[UILabel alloc] init];
    _hintLabel.text = CL(@"点一行把插件加入当前 IPA 的列表；导入支持 .dylib 和 .zip 压缩包（带配置的压缩包会按包内设置加入）。",
                         @"Tap a row to add the plugin to the current IPA. Import supports .dylib and .zip files (a configured export zip is applied as saved).");
    _hintLabel.font = [UIFont systemFontOfSize:13];
    _hintLabel.textColor = [UIColor secondaryLabelColor];
    _hintLabel.numberOfLines = 0;
    [_headerView addSubview:_hintLabel];
    UIBarButtonItem *importItem = [[UIBarButtonItem alloc] initWithTitle:CL(@"导入", @"Import")
                                                                   style:UIBarButtonItemStylePlain
                                                                  target:self
                                                                  action:@selector(onImport)];
    if (self.navigationController.presentingViewController) {
        // 以浮层弹出时：右上角同时给「完成」（确认返回）和「导入」
        UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:CL(@"完成", @"Done")
                                                                 style:UIBarButtonItemStyleDone
                                                                target:self
                                                                action:@selector(onDone)];
        self.navigationItem.rightBarButtonItems = @[done, importItem];
    } else {
        self.navigationItem.rightBarButtonItem = importItem;
    }
    // 底部操作条：全选 / 清空（作用于当前 IPA 的插件列表）
    _bottomBar = [[UIView alloc] init];
    _bottomBar.backgroundColor = [UIColor systemBackgroundColor];
    UIView *sep = [[UIView alloc] init];
    sep.backgroundColor = [UIColor separatorColor];
    sep.tag = 901;
    [_bottomBar addSubview:sep];
    UIButton *allBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [allBtn setTitle:CL(@"全选", @"Select All") forState:UIControlStateNormal];
    allBtn.titleLabel.font = [UIFont systemFontOfSize:16];
    allBtn.tag = 902;
    [allBtn addTarget:self action:@selector(onSelectAll) forControlEvents:UIControlEventTouchUpInside];
    [_bottomBar addSubview:allBtn];
    UIButton *clearBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [clearBtn setTitle:CL(@"清空", @"Clear") forState:UIControlStateNormal];
    [clearBtn setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    clearBtn.titleLabel.font = [UIFont systemFontOfSize:16];
    clearBtn.tag = 903;
    [clearBtn addTarget:self action:@selector(onClear) forControlEvents:UIControlEventTouchUpInside];
    [_bottomBar addSubview:clearBtn];
    [self.view addSubview:_bottomBar];
    [self reload];
}

- (void)onSelectAll {
    if (self.onSelectAllNames && _names.count) self.onSelectAllNames(_names);
    [self reload];
}

- (void)onClear {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"清空插件列表？", @"Clear the plugin list?")
                                                                  message:CL(@"当前 IPA 列表里的插件会被全部标记为删除（灰色显示，可在列表里逐个恢复）。", @"All plugins in the current IPA's list will be marked for removal (shown greyed; each can be restored in the list).")
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"清空", @"Clear") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        if (self.onClearAll) self.onClearAll();
        [self reload];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat barH = 52 + self.view.safeAreaInsets.bottom;
    _bottomBar.frame = CGRectMake(0, self.view.bounds.size.height - barH, self.view.bounds.size.width, barH);
    UIView *sep = [_bottomBar viewWithTag:901];
    sep.frame = CGRectMake(0, 0, _bottomBar.bounds.size.width, 0.5);
    UIView *allBtn = [_bottomBar viewWithTag:902];
    allBtn.frame = CGRectMake(16, 4, 120, 44);
    UIView *clearBtn = [_bottomBar viewWithTag:903];
    clearBtn.frame = CGRectMake(_bottomBar.bounds.size.width - 136, 4, 120, 44);
    _table.frame = CGRectMake(0, 0, self.view.bounds.size.width, self.view.bounds.size.height - barH);
    _emptyLabel.frame = CGRectInset(self.view.bounds, 32, 160);
    CGFloat tw = _table.bounds.size.width;
    if (tw > 0) {
        CGSize sz = [_hintLabel sizeThatFits:CGSizeMake(tw - 40, CGFLOAT_MAX)];
        _hintLabel.frame = CGRectMake(20, 6, tw - 40, sz.height);
        _headerView.frame = CGRectMake(0, 0, tw, sz.height + 12);
        _table.tableHeaderView = _headerView;
    }
}

// 列表结构与证书选择页一致：一个分区多行，行间只有分隔线，间距完全由行高决定

- (void)reload {
    _names = [PluginPickViewController importedNames];
    _emptyLabel.hidden = _names.count > 0;
    [_table reloadData];
}

- (BOOL)nameInUse:(NSString *)name {
    if (!self.namesInUseProvider) return NO;
    return [self.namesInUseProvider() containsObject:name];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _names.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"pl"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"pl"];
    NSString *name = _names[indexPath.row];
    cell.textLabel.text = [name stringByDeletingPathExtension];
    cell.textLabel.numberOfLines = 0;
    NSString *path = [[PluginPickViewController pluginsDir] stringByAppendingPathComponent:name];
    unsigned long long size = [[[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil] fileSize];
    NSDictionary *info = [PluginPickViewController dylibInfoAtPath:path];
    NSMutableString *detail = [NSMutableString string];
    if (info[@"id"]) [detail appendFormat:@"%@ · ", info[@"id"]];
    if (info[@"version"]) [detail appendFormat:@"v%@ · ", info[@"version"]];
    if (size >= 1024 * 1024) [detail appendFormat:@"%.1f MB", size / 1000000.0];
    else [detail appendFormat:@"%.1f KB", size / 1000.0];
    NSString *updVer = gUpdatedMarks[name];
    if (updVer) {
        // 刚更新过的插件：详情后面挂一段橙色「已更新」标记，和普通插件区分开
        NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithString:detail];
        NSString *badge = [NSString stringWithFormat:CL(@"  · 已更新 v%@", @"  · Updated v%@"), updVer];
        [as appendAttributedString:[[NSAttributedString alloc] initWithString:badge
            attributes:@{NSForegroundColorAttributeName: [UIColor systemOrangeColor],
                         NSFontAttributeName: [UIFont boldSystemFontOfSize:13]}]];
        cell.detailTextLabel.attributedText = as;
    } else {
        cell.detailTextLabel.text = detail;
    }
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    cell.accessoryType = [self nameInUse:name] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *name = _names[indexPath.row];
    if (self.onToggleName) self.onToggleName(name);
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *name = _names[indexPath.row];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:CL(@"删除", @"Delete")
        handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
            completion(YES);
            // 若它正在当前列表里，先移出再删文件
            if ([self nameInUse:name] && self.onToggleName) self.onToggleName(name);
            [[NSFileManager defaultManager] removeItemAtPath:[[PluginPickViewController pluginsDir] stringByAppendingPathComponent:name] error:nil];
            [self reload];
        }];
    UISwipeActionsConfiguration *cfg = [UISwipeActionsConfiguration configurationWithActions:@[del]];
    cfg.performsFirstActionWithFullSwipe = NO;
    return cfg;
}

- (void)onDone {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)onImport {
    // 4.9.45：旧 UTI 过滤在 iOS 27 上可能让插件文件全灰；改现代 API，
    // 扩展名类型 + zip + public.data 兜底，选错由导入结果弹窗明说。
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    for (NSString *ext in @[@"dylib", @"deb"]) {
        UTType *ty = [UTType typeWithFilenameExtension:ext];
        if (ty) [types addObject:ty];
    }
    UTType *zipType = [UTType typeWithIdentifier:@"public.zip-archive"];
    if (zipType) [types addObject:zipType];
    [types addObject:UTTypeData];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    picker.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:picker animated:YES completion:nil];
}

// 结果提示必须延后弹：文件选择器刚选完还在退场中，立刻 present 会直接抛异常闪退（证书导入那边同理，用的也是延后弹）
- (void)showImportResult:(NSString *)message {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"导入结果", @"Import Result")
                                                                      message:message
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"好", @"OK") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
    });
}

// 是不是 Mach-O 文件（dylib 必须是）：薄/胖、32/64 位的魔数任一命中即可，挡掉改名混进来的假文件
+ (BOOL)isMachOFile:(NSString *)path {
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *head = [fh readDataOfLength:4];
    [fh closeFile];
    if (head.length < 4) return NO;
    const unsigned char *b = (const unsigned char *)head.bytes;
    static const unsigned char magics[][4] = {
        {0xFE, 0xED, 0xFA, 0xCE}, {0xFE, 0xED, 0xFA, 0xCF},
        {0xCE, 0xFA, 0xED, 0xFE}, {0xCF, 0xFA, 0xED, 0xFE},
        {0xCA, 0xFE, 0xBA, 0xBE}, {0xCA, 0xFE, 0xBA, 0xBF},
        {0xBE, 0xBA, 0xFE, 0xCA}, {0xBF, 0xBA, 0xFE, 0xCA},
    };
    for (int i = 0; i < 8; i++) {
        if (memcmp(b, magics[i], 4) == 0) return YES;
    }
    return NO;
}

// 解析 dylib 的 LC_ID_DYLIB：安装名就是它的唯一标识，current_version 就是版本号（含 fat 多架构）
+ (NSDictionary *)dylibInfoAtPath:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    const uint8_t *base = (const uint8_t *)data.bytes;
    NSUInteger len = data.length;
    __block NSString *installName = nil;
    __block NSNumber *versionValue = nil;
    void (^parseThin)(const uint8_t *, NSUInteger) = ^(const uint8_t *p, NSUInteger size) {
        if (installName || size < 28) return;
        uint32_t magic;
        memcpy(&magic, p, 4);
        NSUInteger hs;
        if (magic == 0xfeedfacf) hs = 32;
        else if (magic == 0xfeedface) hs = 28;
        else return;
        if (size < hs + 4) return;
        uint32_t ncmds;
        memcpy(&ncmds, p + 16, 4);
        NSUInteger off = hs;
        for (uint32_t i = 0; i < ncmds && off + 8 <= size; i++) {
            uint32_t cmd, cmdsize;
            memcpy(&cmd, p + off, 4);
            memcpy(&cmdsize, p + off + 4, 4);
            if (cmdsize < 24 || off + cmdsize > size) break;
            if (cmd == 0xD) { // LC_ID_DYLIB
                uint32_t nameOff, ver;
                memcpy(&nameOff, p + off + 8, 4);
                memcpy(&ver, p + off + 16, 4);
                if (nameOff < cmdsize) {
                    const char *s = (const char *)(p + off + nameOff);
                    installName = [[NSString alloc] initWithBytes:s length:strnlen(s, cmdsize - nameOff) encoding:NSUTF8StringEncoding];
                }
                versionValue = @(ver);
                return;
            }
            off += cmdsize;
        }
    };
    if (len >= 8 && base[0] == 0xCA && base[1] == 0xFE && base[2] == 0xBA && base[3] == 0xBE) {
        uint32_t nfat = ((uint32_t)base[4] << 24) | ((uint32_t)base[5] << 16) | ((uint32_t)base[6] << 8) | base[7];
        for (uint32_t i = 0; i < nfat && !installName; i++) {
            NSUInteger rec = 8 + (NSUInteger)i * 20;
            if (rec + 20 > len) break;
            uint32_t off = ((uint32_t)base[rec + 8] << 24) | ((uint32_t)base[rec + 9] << 16) | ((uint32_t)base[rec + 10] << 8) | base[rec + 11];
            uint32_t size = ((uint32_t)base[rec + 12] << 24) | ((uint32_t)base[rec + 13] << 16) | ((uint32_t)base[rec + 14] << 8) | base[rec + 15];
            if (off + size <= len && size > 0) parseThin(base + off, size);
        }
    } else {
        parseThin(base, len);
    }
    if (!installName && !versionValue) return nil;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    if (installName) out[@"id"] = installName;
    if (versionValue) {
        uint32_t v = versionValue.unsignedIntValue;
        out[@"versionValue"] = versionValue;
        out[@"version"] = [NSString stringWithFormat:@"%u.%u.%u", v >> 16, (v >> 8) & 0xFF, v & 0xFF];
    }
    return out;
}

// 把一个 dylib 文件收进库里。返回：0 新增 / 1 更新（版本变了，已替换）/ 2 已存在（没变，跳过）/ 3 无效
// 更新时把 {name: {old, new}} 记进 note（可为 nil）
- (int)ingestDylibAtPath:(NSString *)src note:(NSMutableDictionary *)note {
    if (![PluginPickViewController isMachOFile:src]) return 3;
    NSString *name = src.lastPathComponent;
    NSString *dest = [[PluginPickViewController pluginsDir] stringByAppendingPathComponent:name];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:dest]) {
        return [fm copyItemAtPath:src toPath:dest error:nil] ? 0 : 3;
    }
    NSDictionary *oldInfo = [PluginPickViewController dylibInfoAtPath:dest];
    NSDictionary *newInfo = [PluginPickViewController dylibInfoAtPath:src];
    NSNumber *ov = oldInfo[@"versionValue"];
    NSNumber *nv = newInfo[@"versionValue"];
    if (ov && nv) {
        if (ov.unsignedIntValue == nv.unsignedIntValue) return 2;
    } else {
        // 有一方读不到版本号：大小一样就当没变
        unsigned long long os = [[fm attributesOfItemAtPath:dest error:nil] fileSize];
        unsigned long long ns = [[fm attributesOfItemAtPath:src error:nil] fileSize];
        if (os == ns) return 2;
    }
    [fm removeItemAtPath:dest error:nil];
    if (![fm copyItemAtPath:src toPath:dest error:nil]) return 3;
    if (note) note[name] = @{@"old": oldInfo[@"version"] ?: @"?", @"new": newInfo[@"version"] ?: @"?"};
    if (!gUpdatedMarks) gUpdatedMarks = [NSMutableDictionary dictionary];
    gUpdatedMarks[name] = newInfo[@"version"] ?: @"";
    return 1;
}

// 导入一个 zip：解出里面的 dylib 进库；带 LCSign 配置（meta.json）时把配置一并交出去
// 整体套 @try：压缩包内容千奇百怪，任何一步出意外都只算导入失败，绝不闪退
// 返回统计字典 {new, updated, existed, invalid, notes:{name:{old,new}}}
- (NSDictionary *)importZipAtURL:(NSURL *)url specs:(NSMutableArray<NSDictionary *> *)specs {
    @try {
        return [self importZipInnerAtURL:url specs:specs];
    } @catch (NSException *e) {
        return @{@"new": @0, @"updated": @0, @"existed": @0, @"invalid": @0, @"notes": @{}};
    }
}

- (NSDictionary *)importZipInnerAtURL:(NSURL *)url specs:(NSMutableArray<NSDictionary *> *)specs {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *work = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [@"plugzip-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:nil];
    if (zip_extract(url.path.UTF8String, work.UTF8String, NULL, NULL) != 0) {
        [fm removeItemAtPath:work error:nil];
        return @{@"new": @0, @"updated": @0, @"existed": @0, @"invalid": @0, @"notes": @{}};
    }
    // 收集 dylib：顶层 + 一层子目录
    NSMutableArray<NSString *> *dylibPaths = [NSMutableArray array];
    NSString *metaPath = nil;
    NSMutableArray<NSString *> *dirs = [NSMutableArray arrayWithObject:work];
    for (NSString *item in [fm contentsOfDirectoryAtPath:work error:nil]) {
        NSString *p = [work stringByAppendingPathComponent:item];
        BOOL isDir = NO;
        [fm fileExistsAtPath:p isDirectory:&isDir];
        if (isDir) [dirs addObject:p];
    }
    for (NSString *dir in dirs) {
        for (NSString *item in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            NSString *p = [dir stringByAppendingPathComponent:item];
            if ([[item.pathExtension lowercaseString] isEqualToString:@"dylib"]) [dylibPaths addObject:p];
            else if ([item isEqualToString:@"meta.json"] && !metaPath) metaPath = p;
        }
    }
    NSInteger nNew = 0, nUpd = 0, nExisted = 0, nInvalid = 0;
    NSMutableDictionary *notes = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *imported = [NSMutableSet set];
    for (NSString *src in dylibPaths) {
        int r = [self ingestDylibAtPath:src note:notes];
        if (r == 0) { nNew++; [imported addObject:src.lastPathComponent]; }
        else if (r == 1) { nUpd++; [imported addObject:src.lastPathComponent]; }
        else if (r == 2) { nExisted++; [imported addObject:src.lastPathComponent]; }
        else nInvalid++;
    }
    // LCSign 导出配置：format = lcsign-plugin-export-v3，plugins[].target = loadControl 表示走 LoadControl
    // 字段类型逐个验：类型不对就当没这份配置，不能让怪数据把解析搞崩
    if (metaPath && specs) {
        NSData *data = [NSData dataWithContentsOfFile:metaPath];
        id meta = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id format = [meta isKindOfClass:[NSDictionary class]] ? meta[@"format"] : nil;
        id pluginList = [meta isKindOfClass:[NSDictionary class]] ? meta[@"plugins"] : nil;
        if ([format isKindOfClass:[NSString class]] && [format hasPrefix:@"lcsign-plugin-export"] &&
            [pluginList isKindOfClass:[NSArray class]]) {
            NSMutableArray *plugins = [NSMutableArray array];
            for (id pl in pluginList) {
                if ([pl isKindOfClass:[NSDictionary class]]) [plugins addObject:pl];
            }
            [plugins sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                NSNumber *oa = [a[@"order"] isKindOfClass:[NSNumber class]] ? a[@"order"] : @0;
                NSNumber *ob = [b[@"order"] isKindOfClass:[NSNumber class]] ? b[@"order"] : @0;
                return [oa compare:ob];
            }];
            for (NSDictionary *pl in plugins) {
                NSString *file = [pl[@"file"] isKindOfClass:[NSString class]] ? pl[@"file"]
                                 : ([pl[@"name"] isKindOfClass:[NSString class]] ? pl[@"name"] : nil);
                if (!file || ![imported containsObject:file]) continue;
                NSString *method = [pl[@"target"] isEqualToString:@"loadControl"] ? @"lc" : @"main";
                if ([file caseInsensitiveCompare:@"LoadControl.dylib"] == NSOrderedSame) method = @"main";
                [specs addObject:@{@"name": file, @"method": method}];
            }
        }
    }
    [fm removeItemAtPath:work error:nil];
    return @{@"new": @(nNew), @"updated": @(nUpd), @"existed": @(nExisted),
             @"invalid": @(nInvalid), @"notes": notes};
}

// ---- .deb 插件包导入（第四期）----
// deb = ar 归档，里面 data.tar.* 是文件本体。支持 data.tar / .gz / .lzma / .xz（系统 libcompression），
// .zst/.bz2 系统没有解码器，明确报不支持。只取里面的 .dylib 进插件库。
static NSData *DebInflate(NSData *data, compression_algorithm algo) {
    compression_stream stream;
    if (compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, algo) != COMPRESSION_STATUS_OK) return nil;
    NSMutableData *out = [NSMutableData data];
    uint8_t buf[65536];
    stream.src_ptr = data.bytes;
    stream.src_size = data.length;
    compression_status st;
    do {
        stream.dst_ptr = buf;
        stream.dst_size = sizeof(buf);
        st = compression_stream_process(&stream, COMPRESSION_STREAM_FINALIZE);
        [out appendBytes:buf length:sizeof(buf) - stream.dst_size];
        if (out.length > 512 * 1024 * 1024) { compression_stream_destroy(&stream); return nil; }
    } while (st == COMPRESSION_STATUS_OK);
    compression_stream_destroy(&stream);
    return st == COMPRESSION_STATUS_END ? out : nil;
}

static NSData *DebGunzip(NSData *data) {
    const uint8_t *p = data.bytes;
    if (data.length < 18 || p[0] != 0x1f || p[1] != 0x8b) return nil;
    NSUInteger off = 10;
    uint8_t flg = p[3];
    if (flg & 0x04) { if (off + 2 > data.length) return nil; off += 2 + (p[off] | (p[off + 1] << 8)); }
    if (flg & 0x08) { while (off < data.length && p[off]) off++; off++; }
    if (flg & 0x10) { while (off < data.length && p[off]) off++; off++; }
    if (flg & 0x02) off += 2;
    if (off + 8 > data.length) return nil;
    return DebInflate([data subdataWithRange:NSMakeRange(off, data.length - off - 8)], COMPRESSION_ZLIB);
}

// 解析 tar，返回 [{name, data}] 只收 .dylib
static NSArray<NSDictionary *> *DebTarDylibs(NSData *tar) {
    NSMutableArray *out = [NSMutableArray array];
    const uint8_t *p = tar.bytes;
    NSUInteger len = tar.length, off = 0;
    NSString *longName = nil;
    while (off + 512 <= len) {
        const uint8_t *h = p + off;
        if (h[0] == 0) break;
        char nameBuf[101] = {0};
        memcpy(nameBuf, h, 100);
        NSString *name = [NSString stringWithUTF8String:nameBuf] ?: @"";
        if (memcmp(h + 257, "ustar", 5) == 0 && h[345]) {
            char prefix[156] = {0};
            memcpy(prefix, h + 345, 155);
            name = [NSString stringWithFormat:@"%s/%@", prefix, name];
        }
        char sizeBuf[13] = {0};
        memcpy(sizeBuf, h + 124, 12);
        unsigned long long size = strtoull(sizeBuf, NULL, 8);
        char type = h[156];
        NSUInteger dataOff = off + 512;
        if (dataOff + size > len) break;
        NSData *body = [tar subdataWithRange:NSMakeRange(dataOff, (NSUInteger)size)];
        if (type == 'L') { // GNU 长文件名
            longName = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
            longName = [longName stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\0"]];
        } else if (type == 'x') { // pax 头，找 path=
            NSString *s = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding] ?: @"";
            NSRange r = [s rangeOfString:@" path="];
            if (r.location != NSNotFound) {
                NSString *rest = [s substringFromIndex:r.location + r.length];
                NSRange nl = [rest rangeOfString:@"\n"];
                longName = nl.location == NSNotFound ? rest : [rest substringToIndex:nl.location];
            }
        } else if (type == '0' || type == 0) {
            NSString *full = longName ?: name;
            if ([[full.pathExtension lowercaseString] isEqualToString:@"dylib"] && size > 0) {
                [out addObject:@{@"name": full.lastPathComponent, @"data": body}];
            }
            longName = nil;
        } else {
            longName = nil;
        }
        off = dataOff + ((size + 511) / 512) * 512;
    }
    return out;
}

// 返回统计字典（同 zip 导入），另带 unsupported=1 表示压缩格式不支持
- (NSDictionary *)importDebAtURL:(NSURL *)url {
    @try {
        NSData *deb = [NSData dataWithContentsOfURL:url];
        const uint8_t *p = deb.bytes;
        if (deb.length < 8 || memcmp(p, "!<arch>\n", 8) != 0) {
            return @{@"new": @0, @"updated": @0, @"existed": @0, @"invalid": @1, @"notes": @{}};
        }
        NSData *tar = nil;
        BOOL unsupported = NO;
        NSUInteger off = 8;
        while (off + 60 <= deb.length) {
            char nameBuf[17] = {0};
            memcpy(nameBuf, p + off, 16);
            NSString *name = [[NSString stringWithUTF8String:nameBuf]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            char sizeBuf[11] = {0};
            memcpy(sizeBuf, p + off + 48, 10);
            unsigned long long size = strtoull(sizeBuf, NULL, 10);
            NSUInteger dataOff = off + 60;
            if (dataOff + size > deb.length) break;
            if ([name hasPrefix:@"data.tar"]) {
                NSData *body = [deb subdataWithRange:NSMakeRange(dataOff, (NSUInteger)size)];
                if ([name isEqualToString:@"data.tar"]) tar = body;
                else if ([name hasSuffix:@".gz"]) tar = DebGunzip(body);
                else if ([name hasSuffix:@".lzma"] || [name hasSuffix:@".xz"]) tar = DebInflate(body, COMPRESSION_LZMA);
                else unsupported = YES; // .zst/.bz2 等
                break;
            }
            off = dataOff + size + (size % 2);
        }
        if (!tar) {
            return @{@"new": @0, @"updated": @0, @"existed": @0, @"invalid": @1,
                     @"notes": @{}, @"unsupported": @(unsupported)};
        }
        NSArray *dylibs = DebTarDylibs(tar);
        if (!dylibs.count) {
            return @{@"new": @0, @"updated": @0, @"existed": @0, @"invalid": @1, @"notes": @{}};
        }
        NSString *work = [NSTemporaryDirectory() stringByAppendingPathComponent:
                          [@"plugdeb-" stringByAppendingString:[NSUUID UUID].UUIDString]];
        [[NSFileManager defaultManager] createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:nil];
        NSInteger nNew = 0, nUpd = 0, nExisted = 0, nInvalid = 0;
        NSMutableDictionary *notes = [NSMutableDictionary dictionary];
        for (NSDictionary *d in dylibs) {
            NSString *path = [work stringByAppendingPathComponent:d[@"name"]];
            if (![d[@"data"] writeToFile:path atomically:YES]) { nInvalid++; continue; }
            int r = [self ingestDylibAtPath:path note:notes];
            if (r == 0) nNew++; else if (r == 1) nUpd++; else if (r == 2) nExisted++; else nInvalid++;
        }
        [[NSFileManager defaultManager] removeItemAtPath:work error:nil];
        return @{@"new": @(nNew), @"updated": @(nUpd), @"existed": @(nExisted),
                 @"invalid": @(nInvalid), @"notes": notes};
    } @catch (NSException *e) {
        return @{@"new": @0, @"updated": @0, @"existed": @0, @"invalid": @1, @"notes": @{}};
    }
}

// 分享页传入的文件在安全作用域里，先复制到临时区再走手动导入的同一套逻辑
- (void)importFilesAtURLs:(NSArray<NSURL *> *)urls {
    if (!urls.count) return;
    [self loadViewIfNeeded];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [@"pluginimp-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableArray<NSURL *> *copied = [NSMutableArray array];
    int idx = 0;
    for (NSURL *url in urls) {
        // 每个文件一个子目录，保留原文件名（插件名就是文件名，不能加前缀）
        NSString *sub = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%d", idx]];
        [fm createDirectoryAtPath:sub withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *dest = [sub stringByAppendingPathComponent:url.lastPathComponent ?: @"file"];
        idx++;
        BOOL scoped = [url startAccessingSecurityScopedResource];
        BOOL ok = [fm copyItemAtURL:url toURL:[NSURL fileURLWithPath:dest] error:nil];
        if (scoped) [url stopAccessingSecurityScopedResource];
        if (ok) [copied addObject:[NSURL fileURLWithPath:dest]];
    }
    if (copied.count) [self documentPicker:nil didPickDocumentsAtURLs:copied];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSInteger nNew = 0, nUpd = 0, nExisted = 0, nInvalid = 0;
    NSMutableDictionary *notes = [NSMutableDictionary dictionary];
    NSMutableArray<NSDictionary *> *specs = [NSMutableArray array];
    BOOL debUnsupported = NO;
    for (NSURL *url in urls) {
        NSString *ext = [url.pathExtension lowercaseString];
        if ([ext isEqualToString:@"dylib"]) {
            int r = [self ingestDylibAtPath:url.path note:notes];
            if (r == 0) nNew++;
            else if (r == 1) nUpd++;
            else if (r == 2) nExisted++;
            else nInvalid++;
        } else if ([ext isEqualToString:@"deb"]) {
            NSDictionary *t = [self importDebAtURL:url];
            nNew += [t[@"new"] integerValue];
            nUpd += [t[@"updated"] integerValue];
            nExisted += [t[@"existed"] integerValue];
            nInvalid += [t[@"invalid"] integerValue];
            [notes addEntriesFromDictionary:t[@"notes"] ?: @{}];
            if ([t[@"unsupported"] boolValue]) debUnsupported = YES;
        } else if ([ext isEqualToString:@"zip"]) {
            NSDictionary *t = [self importZipAtURL:url specs:specs];
            nNew += [t[@"new"] integerValue];
            nUpd += [t[@"updated"] integerValue];
            nExisted += [t[@"existed"] integerValue];
            nInvalid += [t[@"invalid"] integerValue];
            [notes addEntriesFromDictionary:t[@"notes"] ?: @{}];
        } else {
            nInvalid++;
        }
    }
    [self reload];
    if (specs.count && self.onImportSpecs) {
        self.onImportSpecs(specs);
        [self reload];
    }
    // 结果按 新增 / 更新（带版本变化）/ 已存在 / 无效 分开报，不再笼统说「导入了 N 个」
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (nNew) [parts addObject:[NSString stringWithFormat:CL(@"新增 %ld 个", @"%ld new"), (long)nNew]];
    if (nUpd) {
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        for (NSString *name in [notes.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
            NSDictionary *nt = notes[name];
            [lines addObject:[NSString stringWithFormat:@"%@ %@ → %@", [name stringByDeletingPathExtension], nt[@"old"], nt[@"new"]]];
        }
        [parts addObject:[NSString stringWithFormat:CL(@"更新 %ld 个：\n%@", @"%ld updated:\n%@"), (long)nUpd, [lines componentsJoinedByString:@"\n"]]];
    }
    if (nExisted) [parts addObject:[NSString stringWithFormat:CL(@"%ld 个已存在（版本相同，未重复导入）", @"%ld already existed (same version, skipped)"), (long)nExisted]];
    if (nInvalid) [parts addObject:[NSString stringWithFormat:CL(@"%ld 个不是有效的插件文件，已跳过", @"%ld invalid file(s) skipped"), (long)nInvalid]];
    if (debUnsupported) [parts addObject:CL(@"这个 .deb 用了 zst/bz2 压缩，暂不支持（支持 gz/lzma/xz）", @"This .deb uses zst/bz2 compression, not supported yet (gz/lzma/xz work)")];
    if (specs.count) [parts addObject:CL(@"已按压缩包里的配置加入当前列表", @"Added to the current list with the settings from the archive")];
    if (parts.count == 0) {
        [self showImportResult:CL(@"没有导入任何插件，只支持 .dylib、.deb 和装有 dylib 的 .zip 压缩包。", @"Nothing imported. Only .dylib, .deb and .zip archives containing dylibs are supported.")];
    } else {
        [self showImportResult:[parts componentsJoinedByString:@"\n"]];
    }
}

@end
