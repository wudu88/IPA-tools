#import "SignedViewController.h"
#import "SignedStore.h"
#import "CertStore.h"
#import "ViewController.h"
#import "InstallFlow.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static BOOL UseEn(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"]; }
static NSString *CL(NSString *zh, NSString *en) { return UseEn() ? en : zh; }
static NSString *FmtDateTime(NSTimeInterval t) {
    static NSDateFormatter *fmt;
    if (!fmt) {
        fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"yyyy-MM-dd HH:mm";
    }
    return [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}

// 应用库列表的自定义行：图标 + 名称 + 圆角药丸标记（已签名/未签名、证书名）+ 三行信息
@interface ProcessedCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UIView *signedPill;
@property (nonatomic, strong) UILabel *signedPillLabel;
@property (nonatomic, strong) UIView *certPill;
@property (nonatomic, strong) UILabel *certPillLabel;
@property (nonatomic, strong) UIView *scopePill;
@property (nonatomic, strong) UILabel *scopePillLabel;
@property (nonatomic, strong) UILabel *idLabel;
@property (nonatomic, strong) UILabel *infoLabel;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UIButton *editButton;
@property (nonatomic, copy) void (^onEdit)(void);
@end

// 圆角药丸：浅色底 + 居中文字，四周留白（里面的 UILabel 是它唯一的子视图）
static UIView *MakePill(void) {
    UIView *pill = [[UIView alloc] init];
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.layer.cornerRadius = 8;
    pill.layer.masksToBounds = YES;
    UILabel *l = [[UILabel alloc] init];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    l.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    l.textAlignment = NSTextAlignmentCenter;
    [pill addSubview:l];
    [NSLayoutConstraint activateConstraints:@[
        [l.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:7],
        [l.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-7],
        [l.topAnchor constraintEqualToAnchor:pill.topAnchor constant:3],
        [l.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-3],
    ]];
    return pill;
}

@implementation ProcessedCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *cv = self.contentView;
    _iconView = [[UIImageView alloc] init];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFill;
    [cv addSubview:_iconView];
    _nameLabel = [[UILabel alloc] init];
    _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _nameLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_nameLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _signedPill = MakePill();
    _signedPillLabel = _signedPill.subviews.firstObject;
    _certPill = MakePill();
    _certPillLabel = _certPill.subviews.firstObject;
    [_certPillLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _certPillLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _scopePill = MakePill();
    _scopePillLabel = _scopePill.subviews.firstObject;
    // 标题行横向排列：名称（可截断）+ 已签名药丸 + 证书药丸 + 范围药丸；隐藏的药丸自动让位
    UIStackView *titleStack = [[UIStackView alloc] initWithArrangedSubviews:@[_nameLabel, _signedPill, _certPill, _scopePill]];
    titleStack.translatesAutoresizingMaskIntoConstraints = NO;
    titleStack.axis = UILayoutConstraintAxisHorizontal;
    titleStack.spacing = 6;
    titleStack.alignment = UIStackViewAlignmentCenter;
    [cv addSubview:titleStack];
    UIFont *detailFont = [UIFont systemFontOfSize:15];
    _idLabel = [[UILabel alloc] init];
    _infoLabel = [[UILabel alloc] init];
    _dateLabel = [[UILabel alloc] init];
    for (UILabel *l in @[_idLabel, _infoLabel, _dateLabel]) {
        l.translatesAutoresizingMaskIntoConstraints = NO;
        l.font = detailFont;
        l.textColor = [UIColor secondaryLabelColor];
        l.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [cv addSubview:l];
    }
    // 卡片右下角的扳手按钮：点它直接把这个包导入第一页操作
    _editButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _editButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_editButton setImage:[UIImage systemImageNamed:@"wrench.and.screwdriver"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightRegular]]
        forState:UIControlStateNormal];
    _editButton.imageView.contentMode = UIViewContentModeScaleAspectFit;
    _editButton.tintColor = [UIColor labelColor];
    _editButton.backgroundColor = [UIColor tertiarySystemBackgroundColor];
    _editButton.layer.cornerRadius = 18;
    _editButton.layer.masksToBounds = YES;
    [_editButton addTarget:self action:@selector(tapEdit) forControlEvents:UIControlEventTouchUpInside];
    [cv addSubview:_editButton];
    [NSLayoutConstraint activateConstraints:@[
        [_iconView.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:16],
        [_iconView.topAnchor constraintEqualToAnchor:cv.topAnchor constant:14],
        [_iconView.widthAnchor constraintEqualToConstant:56],
        [_iconView.heightAnchor constraintEqualToConstant:56],
        [titleStack.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:12],
        [titleStack.topAnchor constraintEqualToAnchor:_iconView.topAnchor constant:1],
        [titleStack.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-16],
        [_idLabel.leadingAnchor constraintEqualToAnchor:titleStack.leadingAnchor],
        [_idLabel.topAnchor constraintEqualToAnchor:titleStack.bottomAnchor constant:4],
        [_idLabel.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-16],
        [_infoLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
        [_infoLabel.topAnchor constraintEqualToAnchor:_idLabel.bottomAnchor constant:3],
        [_infoLabel.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-16],
        [_dateLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
        [_dateLabel.topAnchor constraintEqualToAnchor:_infoLabel.bottomAnchor constant:3],
        [_dateLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_editButton.leadingAnchor constant:-8],
        [_dateLabel.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-14],
        [_editButton.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-16],
        [_editButton.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-12],
        [_editButton.widthAnchor constraintEqualToConstant:36],
        [_editButton.heightAnchor constraintEqualToConstant:36],
    ]];
    return self;
}

- (void)tapEdit { if (self.onEdit) self.onEdit(); }

- (void)prepareForReuse {
    [super prepareForReuse];
    self.onEdit = nil;
    [self setSelected:NO animated:NO];
    [self setHighlighted:NO animated:NO];
}

@end

@interface SignedViewController () <UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate>
@end

@implementation SignedViewController {
    NSArray<NSDictionary *> *_items;
    UITableView *_table;
    UILabel *_emptyLabel;
    UIBarButtonItem *_btnAdd;
    UIBarButtonItem *_btnSelect;
    UIBarButtonItem *_selectAllItem;
    UIBarButtonItem *_deleteItem;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = CL(@"应用库", @"Library");
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 80;
    _table.sectionHeaderTopPadding = 0; // 系统默认会在分区头上再叠一层内边距，不清零改 header 高度也没用
    _table.allowsMultipleSelectionDuringEditing = YES; // 原生多选：编辑模式下出系统选择圈
    [self.view addSubview:_table];

    _emptyLabel = [[UILabel alloc] init];
    _emptyLabel.text = CL(@"处理和签名后的应用会在这里显示\n点击右上侧+号可以导入更多应用", @"Processed and signed apps will appear here.\nTap + at the top right to import more apps.");
    _emptyLabel.textColor = [UIColor secondaryLabelColor];
    _emptyLabel.font = [UIFont systemFontOfSize:15];
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.numberOfLines = 0;
    [self.view addSubview:_emptyLabel];

    _btnAdd = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                            target:self
                                                            action:@selector(onAdd)];
    // 「选择」放右侧（同系统文件页），标题位置和各页统一；外屏竖排栏里选择在上、+ 在下
    _btnSelect = [[UIBarButtonItem alloc] initWithTitle:CL(@"选择", @"Select")
                                                  style:UIBarButtonItemStylePlain
                                                 target:self action:@selector(onToggleSelect)];
    UIBarButtonItem *gap = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace
                                                                         target:nil action:nil];
    gap.width = 8;
    self.navigationItem.rightBarButtonItems = @[_btnAdd, gap, _btnSelect];
    // 左上角用系统原生的编辑按钮进多选模式；底部工具栏放全选/删除（原生组件）
    _selectAllItem = [[UIBarButtonItem alloc] initWithTitle:CL(@"全选", @"Select All")
                                                      style:UIBarButtonItemStylePlain
                                                     target:self action:@selector(onSelectAll)];
    _deleteItem = [[UIBarButtonItem alloc] initWithTitle:CL(@"删除", @"Delete")
                                                   style:UIBarButtonItemStylePlain
                                                  target:self action:@selector(onDeleteSelected)];
    _deleteItem.tintColor = [UIColor systemRedColor];
    _deleteItem.enabled = NO;
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace
                                                                          target:nil action:nil];
    self.toolbarItems = @[_selectAllItem, flex, _deleteItem];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.isEditing) [self setEditing:NO animated:NO]; // 离开本页收起选择模式和工具栏
}

// 系统编辑按钮驱动这里：同步表格编辑状态、底部工具栏显隐
- (void)onToggleSelect {
    [self setEditing:!self.isEditing animated:YES];
}

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    [super setEditing:editing animated:animated];
    _btnSelect.title = editing ? CL(@"完成", @"Done") : CL(@"选择", @"Select");
    [_table setEditing:editing animated:animated];
    [self.navigationController setToolbarHidden:!editing animated:animated];
    _btnAdd.enabled = !editing;
    if (editing) [self updateSelectionToolbar];
    // 选择模式下隐藏卡片上的扳手按钮（不用 reloadData，免得打断编辑动画和已勾选状态）。
    // 关键：selectionStyle=None 时系统不画多选的勾选圈填充（全选看着像没选上），
    // 选择模式下必须切回 Default，平时再切回 None 保持卡片干净
    for (UITableViewCell *c in _table.visibleCells) {
        if ([c isKindOfClass:[ProcessedCell class]]) ((ProcessedCell *)c).editButton.hidden = editing;
        c.selectionStyle = editing ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    }
    // 进/出选择模式后整表刷新一次：复用 cell 的选中状态偶发和表格内部状态脱节，
    // 表现为某个卡片怎么点都选不上；刷新后每行状态重新对齐
    [_table reloadData];
    if (editing) [self updateSelectionToolbar];
}

- (void)updateSelectionToolbar {
    NSInteger selected = (NSInteger)_table.indexPathsForSelectedRows.count;
    _deleteItem.enabled = selected > 0;
    _deleteItem.title = selected > 0
        ? [NSString stringWithFormat:CL(@"删除（%ld）", @"Delete (%ld)"), (long)selected]
        : CL(@"删除", @"Delete");
    BOOL allSelected = _items.count > 0 && selected == (NSInteger)_items.count;
    _selectAllItem.title = allSelected ? CL(@"取消全选", @"Deselect All") : CL(@"全选", @"Select All");
}

- (void)onSelectAll {
    NSInteger selected = (NSInteger)_table.indexPathsForSelectedRows.count;
    BOOL allSelected = _items.count > 0 && selected == (NSInteger)_items.count;
    for (NSInteger s = 0; s < (NSInteger)_items.count; s++) {
        NSIndexPath *ip = [NSIndexPath indexPathForRow:0 inSection:s];
        if (allSelected) [_table deselectRowAtIndexPath:ip animated:NO];
        else [_table selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
    }
    [self updateSelectionToolbar];
}

- (void)onDeleteSelected {
    NSArray<NSIndexPath *> *selected = _table.indexPathsForSelectedRows;
    if (!selected.count) return;
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (NSIndexPath *ip in selected) {
        if (ip.section < (NSInteger)_items.count && _items[ip.section][@"id"]) [ids addObject:_items[ip.section][@"id"]];
    }
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:
        [NSString stringWithFormat:CL(@"删除选中的 %ld 个应用？", @"Delete %ld selected apps?"), (long)ids.count]
        message:CL(@"本地保存的 IPA 文件会一并删除，无法恢复。", @"The locally stored IPA files will be deleted too. This cannot be undone.")
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"删除", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        for (NSString *sid in ids) [SignedStore deleteSigned:sid];
        __strong typeof(self) strongSelf = ws;
        if (!strongSelf) return;
        strongSelf->_items = [SignedStore allSigned];
        strongSelf->_emptyLabel.hidden = strongSelf->_items.count > 0;
        [strongSelf->_table reloadData];
        [strongSelf setEditing:NO animated:YES];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSArray *raw = [SignedStore allSigned];
    NSMutableArray *enriched = [NSMutableArray arrayWithCapacity:raw.count];
    for (NSDictionary *m in raw) [enriched addObject:[SignedStore refreshSigned:m]]; // 老记录补读应用信息
    _items = enriched;
    _emptyLabel.hidden = _items.count > 0;
    [_table reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _table.frame = self.view.bounds;
    _emptyLabel.frame = CGRectInset(self.view.bounds, 32, 160);
}

#pragma mark 列表

// 卡片间距收紧（与证书列表一致）
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return 4; }
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return 4; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return _items.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }

// 圆角图标（56x56）；没有图标时用应用名首字占位
- (UIImage *)iconForItem:(NSDictionary *)item {
    NSString *path = [SignedStore iconPathForSigned:item];
    UIImage *img = [UIImage imageWithContentsOfFile:path];
    NSString *name = [item[@"appName"] length] ? item[@"appName"] : [item[@"fileName"] stringByDeletingPathExtension];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(56, 56)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *clip = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 56, 56) cornerRadius:13];
        [clip addClip];
        if (img) {
            [img drawInRect:CGRectMake(0, 0, 56, 56)];
        } else {
            [[UIColor secondarySystemFillColor] setFill];
            UIRectFill(CGRectMake(0, 0, 56, 56));
            NSString *ch = name.length ? [name substringToIndex:1] : @"?";
            NSDictionary *attrs = @{NSFontAttributeName: [UIFont boldSystemFontOfSize:24],
                                    NSForegroundColorAttributeName: [UIColor secondaryLabelColor]};
            CGSize sz = [ch sizeWithAttributes:attrs];
            [ch drawAtPoint:CGPointMake((56 - sz.width) / 2, (56 - sz.height) / 2) withAttributes:attrs];
        }
    }];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    ProcessedCell *cell = [tableView dequeueReusableCellWithIdentifier:@"pcell"];
    if (!cell) cell = [[ProcessedCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"pcell"];
    NSDictionary *item = _items[indexPath.section];
    cell.iconView.image = [self iconForItem:item];
    cell.nameLabel.text = [item[@"appName"] length] ? item[@"appName"] : [item[@"fileName"] stringByDeletingPathExtension];
    BOOL isSigned = item[@"signed"] ? [item[@"signed"] boolValue] : YES; // 老记录没这字段，都是已签名
    // 已签名/未签名药丸（圆角、文字居中）
    UIColor *signColor = isSigned ? [UIColor systemGreenColor] : [UIColor systemOrangeColor];
    cell.signedPill.backgroundColor = [signColor colorWithAlphaComponent:0.15];
    cell.signedPillLabel.textColor = signColor;
    cell.signedPillLabel.text = isSigned ? CL(@"已签名", @"Signed") : CL(@"未签名", @"Unsigned");
    // 证书名药丸紧跟在已签名后面（未签名没有证书，不显示）
    NSString *certName = [item[@"certNote"] length] ? item[@"certNote"] : (item[@"team"] ?: @"");
    cell.certPill.hidden = !(isSigned && certName.length > 0);
    cell.certPill.backgroundColor = [[UIColor systemBlueColor] colorWithAlphaComponent:0.12];
    cell.certPillLabel.textColor = [UIColor systemBlueColor];
    cell.certPillLabel.text = certName;
    // 范围药丸：企业=通用（紫）；个人且描述文件含本机 UDID=本机（绿）；个人给别的设备=其他设备（灰）；判断不了不显示
    NSDictionary *cert = [item[@"certId"] length] ? [CertStore certWithId:item[@"certId"]] : nil;
    NSString *scope = cert ? [CertStore scopeForCert:cert] : @"unknown";
    NSString *scopeText = nil;
    UIColor *scopeColor = nil;
    if ([scope isEqualToString:@"any"]) { scopeText = CL(@"通用", @"Universal"); scopeColor = [UIColor systemPurpleColor]; }
    else if ([scope isEqualToString:@"local"]) { scopeText = CL(@"本机", @"This Device"); scopeColor = [UIColor systemGreenColor]; }
    else if ([scope isEqualToString:@"other"]) { scopeText = CL(@"其他设备", @"Other Device"); scopeColor = [UIColor systemGrayColor]; }
    cell.scopePill.hidden = scopeText == nil;
    if (scopeText) {
        cell.scopePill.backgroundColor = [scopeColor colorWithAlphaComponent:0.15];
        cell.scopePillLabel.textColor = scopeColor;
        cell.scopePillLabel.text = scopeText;
    }
    // 应用 ID 显示包内真实 ID（装到设备上生效、决定覆盖关系的就是它）；
    // 与原始 ID 不同时（被证书改写过）把原始 ID 附在后面，两个都看得见
    NSString *realId = item[@"bundleId"] ?: @"";
    NSString *origId = item[@"origBundleId"];
    if (origId.length && ![origId isEqualToString:realId]) {
        cell.idLabel.text = [NSString stringWithFormat:@"%@（原始 %@）", realId, origId];
    } else {
        cell.idLabel.text = realId;
    }
    NSMutableString *line2 = [NSMutableString string];
    if ([item[@"version"] length]) [line2 appendFormat:@"v%@", item[@"version"]];
    [line2 appendFormat:@"%@%@ %@", line2.length ? @" · " : @"", CL(@"插件", @"Plugins"), item[@"pluginCount"] ?: @0];
    cell.infoLabel.text = line2;
    cell.dateLabel.text = [NSString stringWithFormat:@"%@ · %.1f MB", FmtDateTime([item[@"signedAt"] doubleValue]),
                           [item[@"size"] unsignedLongLongValue] / 1000000.0];
    __weak typeof(self) ws = self;
    cell.onEdit = ^{ [ws loadItemIntoEditor:item]; };
    cell.editButton.hidden = tableView.isEditing; // 选择模式下不显示扳手按钮
    cell.selectionStyle = tableView.isEditing ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    // 全选时屏外行后来才创建，系统偶发不把已选状态画上，手动对齐
    [cell setSelected:[tableView.indexPathsForSelectedRows containsObject:indexPath] animated:NO];
    return cell;
}

- (void)tableView:(UITableView *)tableView didDeselectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView.isEditing) [self updateSelectionToolbar];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView.isEditing) { // 选择模式下点行只是勾选，不弹安装菜单
        [self updateSelectionToolbar];
        return;
    }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *item = _items[indexPath.section];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    // 点列表本身只弹安装选项（编辑已移到卡片右下角的按钮上），不带应用名标题
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:nil
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    // 安装方向按签名证书的范围置灰：未签名两个都不可点；本机证书只能装本机；其他设备证书只能给其他设备；企业/判断不了不限制
    BOOL itemSigned = item[@"signed"] ? [item[@"signed"] boolValue] : YES;
    NSDictionary *cert2 = [item[@"certId"] length] ? [CertStore certWithId:item[@"certId"]] : nil;
    NSString *scope2 = cert2 ? [CertStore scopeForCert:cert2] : @"unknown";
    BOOL canLocal = itemSigned && ![scope2 isEqualToString:@"other"];
    BOOL canOther = itemSigned && ![scope2 isEqualToString:@"local"];
    UIAlertAction *actLocal = [UIAlertAction actionWithTitle:CL(@"为本机安装", @"Install on This Device") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [InstallFlow installLocalFrom:self item:item];
    }];
    actLocal.enabled = canLocal;
    [ac addAction:actLocal];
    UIAlertAction *actOther = [UIAlertAction actionWithTitle:CL(@"其他设备安装", @"Install on Another Device") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [InstallFlow distributeFrom:self item:item];
    }];
    actOther.enabled = canOther;
    [ac addAction:actOther];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = cell ?: self.view;
    ac.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:ac animated:YES completion:nil];
}

// 继续编辑：把存着的这个 IPA 导入第一页（修改页）继续操作
- (void)loadItemIntoEditor:(NSDictionary *)item {
    NSString *path = [SignedStore filePathForSigned:item];
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    UITabBarController *tab = self.tabBarController;
    UINavigationController *nav0 = [tab.viewControllers firstObject];
    UIViewController *root = [nav0.viewControllers firstObject];
    if ([root isKindOfClass:[ViewController class]]) {
        // 把条目记着的原始 ID 一起带过去：存着的包是成品，包内 ID 已被证书改写，
        // 不带原始值的话再签一次 ID 就错了（通配证书签名时能恢复，登记显示也用它）
        [(ViewController *)root loadIPAFromURL:[NSURL fileURLWithPath:path] origBundleId:item[@"origBundleId"]];
    }
    tab.selectedIndex = 0;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView.isEditing) return nil; // 选择模式下不给左滑，免得和勾选手势打架卡住某行
    NSDictionary *item = _items[indexPath.section];
    NSString *sid = item[@"id"];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:CL(@"删除", @"Delete")
        handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
            completion(YES);
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"删除这个包？", @"Delete this package?")
                                                                          message:item[@"fileName"]
                                                                   preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"删除", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                [SignedStore deleteSigned:sid];
                self->_items = [SignedStore allSigned];
                self->_emptyLabel.hidden = self->_items.count > 0;
                [self->_table reloadData];
            }]];
            [self presentViewController:ac animated:YES completion:nil];
        }];
    UIContextualAction *share = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:CL(@"分享", @"Share")
        handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
            completion(YES);
            [self shareItem:item fromCell:[tableView cellForRowAtIndexPath:indexPath]];
        }];
    share.backgroundColor = [UIColor systemBlueColor];
    UISwipeActionsConfiguration *cfg = [UISwipeActionsConfiguration configurationWithActions:@[del, share]];
    cfg.performsFirstActionWithFullSwipe = NO;
    return cfg;
}

- (void)shareItem:(NSDictionary *)item fromCell:(UITableViewCell *)cell {
    NSString *path = [SignedStore filePathForSigned:item];
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    avc.popoverPresentationController.sourceView = cell ?: self.view;
    avc.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:avc animated:YES completion:nil];
}

#pragma mark 批量导入 IPA（只存进本页列表，点列表项再继续操作）

- (void)onAdd {
    // 4.9.45：同修改页，旧 UTI 过滤在 iOS 27 上让 .ipa 全灰；改现代 API
    // + public.data 兜底，选错由导入汇总的失败计数明说。
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    UTType *ipaType = [UTType typeWithFilenameExtension:@"ipa"];
    if (ipaType) [types addObject:ipaType];
    UTType *zipType = [UTType typeWithIdentifier:@"public.zip-archive"];
    if (zipType) [types addObject:zipType];
    [types addObject:UTTypeData];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (!urls.count) return;
    // 大文件复制可能要一会儿：后台逐个导入，前台显示进度，完后汇总
    UIAlertController *progress = [UIAlertController alertControllerWithTitle:CL(@"正在导入", @"Importing")
        message:[NSString stringWithFormat:@"0 / %ld", (long)urls.count]
        preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];

    // 已有条目的「源文件名+大小」集合：同一个 IPA 重复导入自动跳过
    NSMutableSet *existing = [NSMutableSet set];
    for (NSDictionary *m in [SignedStore allSigned]) {
        [existing addObject:[NSString stringWithFormat:@"%@|%@", m[@"sourceName"] ?: @"", m[@"size"] ?: @0]];
    }

    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSInteger added = 0, skipped = 0, failed = 0, done = 0;
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSURL *url in urls) {
            NSString *path = url.path;
            NSString *name = url.lastPathComponent;
            unsigned long long size = [[fm attributesOfItemAtPath:path error:nil] fileSize];
            NSString *key = [NSString stringWithFormat:@"%@|%llu", name, size];
            if ([existing containsObject:key]) {
                skipped++;
            } else if (![SignedStore inspectIPA:path][@"bundleId"]) {
                failed++; // 不是有效的 IPA，不进列表
            } else if ([SignedStore addProcessedFromPath:path sourceName:name]) {
                [existing addObject:key];
                added++;
            } else {
                failed++;
            }
            // 导入模式给的是 Inbox 副本，处理完删掉，免得堆积
            if ([path containsString:@"/Documents/Inbox/"]) [fm removeItemAtPath:path error:nil];
            done++;
            NSInteger d = done;
            dispatch_async(dispatch_get_main_queue(), ^{
                progress.message = [NSString stringWithFormat:@"%ld / %ld", (long)d, (long)urls.count];
            });
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [progress dismissViewControllerAnimated:YES completion:^{
                __strong typeof(self) strongSelf = ws;
                if (!strongSelf) return;
                strongSelf->_items = [SignedStore allSigned];
                [strongSelf->_table reloadData];
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"导入完成", @"Import done")
                    message:[NSString stringWithFormat:CL(@"新增 %ld 个，跳过 %ld 个已存在的，失败 %ld 个。点列表中的应用即可继续处理。", @"Added %ld, skipped %ld already present, %ld failed. Tap an app in the list to continue."), (long)added, (long)skipped, (long)failed]
                    preferredStyle:UIAlertControllerStyleAlert];
                [ac addAction:[UIAlertAction actionWithTitle:CL(@"好", @"OK") style:UIAlertActionStyleDefault handler:nil]];
                [ws presentViewController:ac animated:YES completion:nil];
            }];
        });
    });
}

@end
