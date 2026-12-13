#import "CertPickViewController.h"
#import "CertStore.h"
#import "CertViewController.h"

static BOOL UseEn(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"]; }
static NSString *CL(NSString *zh, NSString *en) { return UseEn() ? en : zh; }
static NSString *const kSelKey = @"signCertIds";

@interface CertPickViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation CertPickViewController {
    NSArray<NSDictionary *> *_certs;
    UITableView *_table;
    UILabel *_emptyLabel;
    UIView *_headerView;
    UILabel *_hintLabel;
}

+ (NSArray<NSString *> *)selectedCertIds {
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kSelKey];
    NSMutableSet *existing = [NSMutableSet set];
    for (NSDictionary *c in [CertStore allCerts]) [existing addObject:c[@"id"]];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *cid in saved) if ([existing containsObject:cid]) [out addObject:cid];
    return out;
}

+ (void)setSelectedCertIds:(NSArray<NSString *> *)ids {
    [[NSUserDefaults standardUserDefaults] setObject:ids forKey:kSelKey];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = CL(@"选择证书", @"Certificates");
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    _certs = [CertStore allCerts];
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 60;
    _table.sectionHeaderTopPadding = 0; // 系统默认会在分区头上再叠一层内边距，不清零改 header 高度也没用
    [self.view addSubview:_table];
    _emptyLabel = [[UILabel alloc] init];
    _emptyLabel.text = CL(@"还没有导入证书，先到「证书」页导入", @"No certificates yet. Import one on the Certificates tab first.");
    _emptyLabel.textColor = [UIColor secondaryLabelColor];
    _emptyLabel.font = [UIFont systemFontOfSize:15];
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.numberOfLines = 0;
    _emptyLabel.hidden = _certs.count > 0;
    [self.view addSubview:_emptyLabel];
    // 标题下方提示：可多选，每本证书出一个独立 IPA
    _headerView = [[UIView alloc] init];
    _hintLabel = [[UILabel alloc] init];
    _hintLabel.text = CL(@"可选择多本证书签名，每本证书生成一个独立的 IPA 文件。",
                         @"You can select multiple certificates. Each one produces its own IPA file.");
    _hintLabel.font = [UIFont systemFontOfSize:13];
    _hintLabel.textColor = [UIColor secondaryLabelColor];
    _hintLabel.numberOfLines = 0;
    [_headerView addSubview:_hintLabel];
    // 布局和选插件弹窗一致：右上角「完成」+「导入」
    UIBarButtonItem *importItem = [[UIBarButtonItem alloc] initWithTitle:CL(@"导入", @"Import")
                                                                   style:UIBarButtonItemStylePlain
                                                                  target:self
                                                                  action:@selector(onImport)];
    if (self.navigationController.presentingViewController) {
        UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:CL(@"完成", @"Done")
                                                                 style:UIBarButtonItemStyleDone
                                                                target:self
                                                                action:@selector(onDone)];
        self.navigationItem.rightBarButtonItems = @[done, importItem];
    } else {
        self.navigationItem.rightBarButtonItem = importItem;
    }
}

- (void)onImport {
    CertViewController *c = [[CertViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:c];
    c.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:CL(@"完成", @"Done")
                                                                          style:UIBarButtonItemStyleDone
                                                                         target:self
                                                                         action:@selector(onImportDone)];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)onImportDone {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _certs = [CertStore allCerts]; // 导入回来刷新
    _emptyLabel.hidden = _certs.count > 0;
    [_table reloadData];
}

- (void)onDone {
    if (self.onDoneBlock) self.onDoneBlock();
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _table.frame = self.view.bounds;
    _emptyLabel.frame = CGRectInset(self.view.bounds, 32, 160);
    CGFloat tw = _table.bounds.size.width;
    if (tw > 0) {
        CGSize sz = [_hintLabel sizeThatFits:CGSizeMake(tw - 40, CGFLOAT_MAX)];
        _hintLabel.frame = CGRectMake(20, 6, tw - 40, sz.height);
        _headerView.frame = CGRectMake(0, 0, tw, sz.height + 12);
        _table.tableHeaderView = _headerView; // 重新赋值让新高度生效
    }
}

// 一个分区多行：整表是一张卡片、行间只有分隔线，间距完全由行高决定
// （一证一分区的卡片间距在 iOS 27 上被系统默认分区间距支配，改 header/footer 高度和清零内边距都不生效）
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _certs.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cp"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"cp"];
    for (UIView *v in [cell.contentView.subviews copy]) [v removeFromSuperview];
    NSDictionary *cert = _certs[indexPath.row];
    CGFloat w = tableView.bounds.size.width - 40 - 32; // 卡片两侧留白 + 勾选位
    if (w < 200) w = 200;
    NSString *typeText = [cert[@"certType"] isEqualToString:@"enterprise"] ? CL(@"企业", @"Enterprise") : CL(@"个人", @"Personal");
    // 第一行：备注名 · 类型（和首页已选证书行一致）
    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(16, 7, w, 20)];
    name.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSMutableAttributedString *nameAttr =
        [[NSMutableAttributedString alloc] initWithString:([cert[@"note"] length] ? cert[@"note"] : (cert[@"cn"] ?: @""))
                                               attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightMedium]}];
    [nameAttr appendAttributedString:[[NSAttributedString alloc] initWithString:[@" · " stringByAppendingString:typeText]
                                                                     attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12],
                                                                                  NSForegroundColorAttributeName: [UIColor secondaryLabelColor]}]];
    name.attributedText = nameAttr;
    [cell.contentView addSubview:name];
    // 第二行：ID · 剩 N 天 · 范围（单行不换行）
    NSInteger days = [CertStore daysLeftForCert:cert];
    NSString *daysText = days < 0 ? CL(@"已过期", @"Expired") : [NSString stringWithFormat:CL(@"剩 %ld 天", @"%ld days left"), (long)days];
    UIColor *daysColor = days < 0 ? [UIColor systemRedColor]
                                  : (days <= 30 ? [UIColor systemOrangeColor] : [UIColor systemGreenColor]);
    NSMutableAttributedString *attr =
        [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"ID:%@ · ", cert[@"team"] ?: @""]
                                               attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12],
                                                            NSForegroundColorAttributeName: [UIColor secondaryLabelColor]}];
    [attr appendAttributedString:[[NSAttributedString alloc] initWithString:daysText attributes:@{
        NSForegroundColorAttributeName: daysColor,
        NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightBold]}]];
    NSString *scope = [CertStore scopeForCert:cert];
    NSString *scopeText = nil;
    UIColor *scopeColor = nil;
    if ([scope isEqualToString:@"any"]) { scopeText = CL(@"通用", @"Universal"); scopeColor = [UIColor systemPurpleColor]; }
    else if ([scope isEqualToString:@"local"]) { scopeText = CL(@"本机", @"This Device"); scopeColor = [UIColor systemGreenColor]; }
    else if ([scope isEqualToString:@"other"]) { scopeText = CL(@"其他设备", @"Other Device"); scopeColor = [UIColor systemGrayColor]; }
    if (scopeText) {
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:@" · "
                                                                     attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12],
                                                                                  NSForegroundColorAttributeName: [UIColor secondaryLabelColor]}]];
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:scopeText attributes:@{
            NSForegroundColorAttributeName: scopeColor,
            NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightBold]}]];
    }
    UILabel *info = [[UILabel alloc] initWithFrame:CGRectMake(16, 30, w, 17)];
    info.font = [UIFont systemFontOfSize:12];
    info.textColor = [UIColor secondaryLabelColor];
    info.lineBreakMode = NSLineBreakByTruncatingTail;
    info.attributedText = attr; // 必须最后赋值
    [cell.contentView addSubview:info];
    // 勾选位固定预留：未选时也占位，选中加勾不挤压文字
    BOOL on = [[CertPickViewController selectedCertIds] containsObject:cert[@"id"]];
    UIImageView *check = [[UIImageView alloc] initWithImage:
        [[UIImage systemImageNamed:@"checkmark"] imageWithConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIFontWeightSemibold]]];
    check.tintColor = [UIColor systemBlueColor];
    check.frame = CGRectMake(0, 0, 24, 24);
    check.contentMode = UIViewContentModeCenter;
    check.hidden = !on;
    cell.accessoryView = check;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 54;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *cid = _certs[indexPath.row][@"id"];
    NSMutableArray *sel = [[CertPickViewController selectedCertIds] mutableCopy];
    if ([sel containsObject:cid]) [sel removeObject:cid]; else [sel addObject:cid];
    [CertPickViewController setSelectedCertIds:sel];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end
