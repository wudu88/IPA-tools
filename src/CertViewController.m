#import "CertViewController.h"
#import "CertStore.h"
#import "LogStore.h"
#import "zs_bridge.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "zip.h"

static BOOL CertUseEnglish(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"];
}
static NSString *CL(NSString *zh, NSString *en) { return CertUseEnglish() ? en : zh; }
static NSString *FmtDate(NSTimeInterval epoch) {
    static NSDateFormatter *fmt;
    if (!fmt) { fmt = [[NSDateFormatter alloc] init]; fmt.dateFormat = @"yyyy-MM-dd"; }
    return [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:epoch]];
}
static UIColor *StatusColor(NSInteger days) {
    if (days < 0) return [UIColor systemRedColor];
    if (days <= 30) return [UIColor systemOrangeColor];
    return [UIColor systemGreenColor];
}
static NSString *StatusText(NSInteger days) {
    if (days < 0) return CL(@"已过期", @"Expired");
    return [NSString stringWithFormat:CL(@"剩 %ld 天", @"%ld days left"), (long)days];
}

// 证书示例图标：和应用 logo 一样的圆角方块（渐变底 + 白色印章），个人蓝、企业靛紫
static UIImage *CertIconImage(BOOL enterprise, UITraitCollection *traits) {
    // 邮票样式：票面暖灰（深浅模式各一套），只靠左上角花型印章颜色区分（个人蓝 / 企业紫），印章在票内
    BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
    static UIImage *cache[2][2];
    UIImage * __strong *slot = &cache[enterprise ? 1 : 0][dark ? 1 : 0];
    if (*slot) return *slot;
    UIColor *sealColor = [(enterprise ? [UIColor systemPurpleColor] : [UIColor systemBlueColor])
        resolvedColorWithTraitCollection:traits];
    UIColor *paper = dark ? [UIColor colorWithRed:0.173 green:0.165 blue:0.149 alpha:1]
                          : [UIColor colorWithRed:0.98 green:0.96 blue:0.92 alpha:1];
    UIColor *inner = dark ? [UIColor colorWithRed:0.208 green:0.196 blue:0.173 alpha:1]
                          : [UIColor colorWithRed:0.953 green:0.941 blue:0.914 alpha:1];
    UIColor *frameC = dark ? [UIColor colorWithRed:0.431 green:0.404 blue:0.353 alpha:1]
                           : [UIColor colorWithRed:0.69 green:0.659 blue:0.588 alpha:1];
    UIColor *lineC = dark ? [UIColor colorWithRed:0.341 green:0.325 blue:0.29 alpha:1]
                          : [UIColor colorWithRed:0.745 green:0.714 blue:0.647 alpha:1];
    CGFloat W = 72, H = 54;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(W, H), NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGRect stamp = CGRectMake(2, 2, W - 4, H - 4);
    [paper setFill];
    UIRectFill(stamp);
    [inner setFill];
    UIRectFill(CGRectInset(stamp, 5, 5));
    [frameC setStroke];
    UIBezierPath *frame = [UIBezierPath bezierPathWithRect:CGRectInset(stamp, 5, 5)];
    frame.lineWidth = 1.2;
    [frame stroke];
    [lineC setFill];
    CGFloat lx = stamp.origin.x + 30, lw = stamp.size.width - 38;
    for (int i = 0; i < 3; i++) {
        CGFloat w = (i == 2) ? lw * 0.6 : lw;
        UIRectFill(CGRectMake(lx, stamp.origin.y + 13 + i * 8, w, 3));
    }
    // 齿孔
    CGContextSetBlendMode(ctx, kCGBlendModeClear);
    CGFloat r = 2.1, step = 6.2;
    for (CGFloat x = stamp.origin.x; x <= stamp.origin.x + stamp.size.width + 0.1; x += step) {
        CGContextFillEllipseInRect(ctx, CGRectMake(x - r, stamp.origin.y - r, r * 2, r * 2));
        CGContextFillEllipseInRect(ctx, CGRectMake(x - r, stamp.origin.y + stamp.size.height - r, r * 2, r * 2));
    }
    for (CGFloat y = stamp.origin.y; y <= stamp.origin.y + stamp.size.height + 0.1; y += step) {
        CGContextFillEllipseInRect(ctx, CGRectMake(stamp.origin.x - r, y - r, r * 2, r * 2));
        CGContextFillEllipseInRect(ctx, CGRectMake(stamp.origin.x + stamp.size.width - r, y - r, r * 2, r * 2));
    }
    CGContextSetBlendMode(ctx, kCGBlendModeNormal);
    // 左上角花型印章（票内）：类型色 seal，勾镂空透出票面
    CGPoint c = CGPointMake(stamp.origin.x + 16, stamp.origin.y + 16);
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:23 weight:UIImageSymbolWeightSemibold];
    UIImage *glyph = [[UIImage systemImageNamed:@"checkmark.seal.fill"] imageWithConfiguration:cfg];
    glyph = [glyph imageWithTintColor:sealColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    CGSize gs = glyph.size;
    [glyph drawInRect:CGRectMake(c.x - gs.width / 2, c.y - gs.height / 2, gs.width, gs.height)];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    *slot = img;
    return img;
}

// 圆角药丸（和应用库同款）：浅色底 + 居中文字
static UIView *MakeCertPill(UILabel * __strong *outLabel) {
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
    if (outLabel) *outLabel = l;
    return pill;
}

// 证书列表行（和应用库卡片同排布）：左上角证书图标 + 备注名/类型/范围药丸 + ID·剩余天数 + UDID
@interface CertCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UIView *typePill;
@property (nonatomic, strong) UILabel *typePillLabel;
@property (nonatomic, strong) UIView *scopePill;
@property (nonatomic, strong) UILabel *scopePillLabel;
@property (nonatomic, strong) UILabel *idLabel;
@property (nonatomic, strong) UILabel *udidLabel;
@end

@implementation CertCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *cv = self.contentView;
    _iconView = [[UIImageView alloc] init];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    [cv addSubview:_iconView];
    _nameLabel = [[UILabel alloc] init];
    _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _nameLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_nameLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _typePill = MakeCertPill(&_typePillLabel);
    _scopePill = MakeCertPill(&_scopePillLabel);
    UIStackView *titleStack = [[UIStackView alloc] initWithArrangedSubviews:@[_nameLabel, _typePill, _scopePill]];
    titleStack.translatesAutoresizingMaskIntoConstraints = NO;
    titleStack.axis = UILayoutConstraintAxisHorizontal;
    titleStack.spacing = 6;
    titleStack.alignment = UIStackViewAlignmentCenter;
    [cv addSubview:titleStack];
    _idLabel = [[UILabel alloc] init];
    _udidLabel = [[UILabel alloc] init];
    for (UILabel *l in @[_idLabel, _udidLabel]) {
        l.translatesAutoresizingMaskIntoConstraints = NO;
        l.font = [UIFont systemFontOfSize:15];
        l.textColor = [UIColor secondaryLabelColor];
        l.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [cv addSubview:l];
    }
    [NSLayoutConstraint activateConstraints:@[
        [_iconView.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:14],
        [_iconView.topAnchor constraintEqualToAnchor:cv.topAnchor constant:13],
        [_iconView.widthAnchor constraintEqualToConstant:72],
        [_iconView.heightAnchor constraintEqualToConstant:54],
        [titleStack.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:12],
        [titleStack.topAnchor constraintEqualToAnchor:_iconView.topAnchor constant:2],
        [titleStack.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-16],
        [_idLabel.leadingAnchor constraintEqualToAnchor:titleStack.leadingAnchor],
        [_idLabel.topAnchor constraintEqualToAnchor:titleStack.bottomAnchor constant:4],
        [_idLabel.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-16],
        // UDID 独占整行宽度（图标只占上面两行高度）
        [_udidLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:16],
        [_udidLabel.topAnchor constraintEqualToAnchor:_iconView.bottomAnchor constant:6],
        [_udidLabel.topAnchor constraintGreaterThanOrEqualToAnchor:_idLabel.bottomAnchor constant:3],
        [_udidLabel.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-16],
        [_udidLabel.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-14],
    ]];
    return self;
}

@end

#pragma mark - 详情页

// 详情行：标题在上、值在下整行宽多行换行。系统 Value1 的右侧 detail 多行时
// 行高不自适应，长 ID/多值会溢出与 section header、相邻行重叠（4.9.38 修）
@interface CertDetailCell : UITableViewCell
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *valueLabel;
- (void)setValueText:(NSString *)text;
@end

@implementation CertDetailCell {
    NSLayoutConstraint *_valueBottom;
    NSLayoutConstraint *_titleBottom;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    UIView *cv = self.contentView;
    _titleLabel = [[UILabel alloc] init];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.font = [UIFont systemFontOfSize:17];
    _titleLabel.numberOfLines = 0;
    _titleLabel.lineBreakMode = NSLineBreakByWordWrapping;
    [cv addSubview:_titleLabel];
    _valueLabel = [[UILabel alloc] init];
    _valueLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _valueLabel.font = [UIFont systemFontOfSize:15];
    _valueLabel.textColor = [UIColor secondaryLabelColor];
    _valueLabel.numberOfLines = 0;
    _valueLabel.lineBreakMode = NSLineBreakByCharWrapping; // 长 ID 无空格也要断行不截断
    [cv addSubview:_valueLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_titleLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:16],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-16],
        [_titleLabel.topAnchor constraintEqualToAnchor:cv.topAnchor constant:10],
        [_valueLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_valueLabel.trailingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor],
        [_valueLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:3],
    ]];
    _valueBottom = [_valueLabel.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-10];
    _titleBottom = [_titleLabel.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-12];
    _valueBottom.active = YES;
    return self;
}
- (void)setValueText:(NSString *)text {
    BOOL empty = text.length == 0;
    _valueLabel.text = text;
    _valueLabel.hidden = empty;
    _valueBottom.active = !empty;
    _titleBottom.active = empty;
}
@end

@interface CertDetailViewController : UITableViewController
@property (nonatomic, copy) NSString *certId;
@end

@implementation CertDetailViewController {
    NSDictionary *_cert;
    NSArray<NSArray<NSDictionary *> *> *_sections;
    NSArray<NSString *> *_sectionTitles;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 58;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _cert = [CertStore certWithId:self.certId];
    self.title = [_cert[@"note"] length] ? _cert[@"note"] : _cert[@"cn"];
    [self rebuild];
    [self.tableView reloadData];
}

- (void)rebuild {
    NSInteger days = [CertStore daysLeftForCert:_cert];
    NSMutableArray *rows = [NSMutableArray array];
    NSString *note = _cert[@"note"];
    [rows addObject:@{@"k": CL(@"备注", @"Note"), @"v": [note length] ? note : CL(@"（点此填写）", @"(tap to add)"), @"act": @"note"}];
    NSString *appId = _cert[@"profAppId"] ?: @"";
    NSString *bundleId = appId;
    NSRange dot = [appId rangeOfString:@"."];
    if (dot.location != NSNotFound) bundleId = [appId substringFromIndex:dot.location + 1];
    NSMutableArray *profRows = [NSMutableArray arrayWithArray:@[
        @{@"k": CL(@"描述文件", @"Profile"), @"v": _cert[@"profName"] ?: @""},
        @{@"k": @"App ID", @"v": appId},
        @{@"k": @"Bundle ID", @"v": bundleId, @"copy": bundleId},
        @{@"k": CL(@"描述到期", @"Profile Expires"), @"v": FmtDate([_cert[@"profExpire"] doubleValue])},
        @{@"k": CL(@"包含设备", @"Devices"), @"v": [_cert[@"profAllDevices"] boolValue] ? CL(@"全部设备", @"All devices") : [NSString stringWithFormat:@"%@", _cert[@"profDevices"]]},
    ]];
    NSArray *udids = _cert[@"profUDIDs"];
    if (udids.count == 1) {
        [profRows addObject:@{@"k": @"设备 UDID", @"v": udids.firstObject, @"fit": @YES}];
    } else if (udids.count > 1) {
        for (NSUInteger i = 0; i < udids.count; i++) {
            [profRows addObject:@{@"k": [NSString stringWithFormat:CL(@"设备 %lu", @"Device %lu"), (unsigned long)(i + 1)],
                                  @"v": udids[i], @"fit": @YES}];
        }
    }
    NSMutableArray *sections = [NSMutableArray arrayWithArray:@[
        @[@{@"k": CL(@"证书名称", @"Certificate"), @"v": _cert[@"cn"] ?: @""},
          @{@"k": CL(@"类型", @"Type"), @"v": [_cert[@"certType"] isEqualToString:@"enterprise"] ? CL(@"企业", @"Enterprise") : CL(@"个人", @"Personal")},
          @{@"k": CL(@"团队 ID", @"Team ID"), @"v": _cert[@"team"] ?: @""},
          @{@"k": CL(@"证书到期", @"Cert Expires"), @"v": FmtDate([_cert[@"certExpire"] doubleValue])},
          @{@"k": CL(@"状态", @"Status"), @"v": StatusText(days)}],
        profRows,
    ]];
    NSMutableArray *titles = [NSMutableArray arrayWithArray:@[CL(@"证书", @"Certificate"), CL(@"描述文件", @"Provisioning Profile")]];
    // 本机标识（仅个人证书）：自动读不到本机 UDID 时（本应用由企业证书签名），可在这里手动指定
    if (![_cert[@"certType"] isEqualToString:@"enterprise"]) {
        NSString *scope = [CertStore scopeForCert:_cert];
        NSMutableArray *scopeRows = [NSMutableArray array];
        if ([scope isEqualToString:@"local"]) {
            [scopeRows addObject:@{@"k": CL(@"本机", @"This Device"),
                                   @"v": [CertStore thisDeviceUDIDIsManual] ? CL(@"手动指定", @"Set manually") : CL(@"自动识别", @"Detected")}];
            if ([CertStore thisDeviceUDIDIsManual]) {
                [scopeRows addObject:@{@"k": CL(@"取消本机标记", @"Remove This-Device Mark"), @"v": @"", @"act": @"unmarkLocal"}];
            }
        } else if (udids.count == 1) {
            [scopeRows addObject:@{@"k": CL(@"设为本机证书", @"Set as This Device's Certificate"), @"v": @"", @"act": @"markLocal"}];
        } else {
            [scopeRows addObject:@{@"k": CL(@"本机", @"This Device"), @"v": CL(@"多设备证书无法指定", @"Multi-device certs can't be marked")}];
        }
        [sections addObject:scopeRows];
        [titles addObject:CL(@"本机标识", @"This Device")];
    }
    // 权限（Entitlements）：只在详情里展示常用需要关注的，解析描述文件现读（老证书也适用）
    NSDictionary *prof = [CertStore parseProfileAtPath:[CertStore profilePathForCert:self.certId]];
    NSDictionary *ent = prof[@"entitlements"] ?: @{};
    if (ent.count) {
        NSArray *known = @[
            @[@"com.apple.security.application-groups", CL(@"App Group 共享容器", @"App Groups")],
            @[@"keychain-access-groups", CL(@"Keychain 访问组", @"Keychain Groups")],
            @[@"aps-environment", CL(@"推送通知", @"Push Notifications")],
            @[@"com.apple.developer.associated-domains", CL(@"关联域名", @"Associated Domains")],
            @[@"com.apple.developer.icloud-container-identifiers", CL(@"iCloud 容器", @"iCloud Containers")],
            @[@"com.apple.developer.ubiquity-container-identifiers", CL(@"iCloud 文档", @"iCloud Documents")],
            @[@"com.apple.developer.healthkit", @"HealthKit"],
            @[@"com.apple.developer.homekit", @"HomeKit"],
            @[@"com.apple.developer.carplay-maps", @"CarPlay"],
            @[@"com.apple.developer.nfc.readersession.formats", @"NFC"],
            @[@"com.apple.developer.networking.networkextension", CL(@"网络扩展/VPN", @"Network Extension / VPN")],
            @[@"com.apple.developer.networking.vpn.api", @"VPN"],
            @[@"com.apple.developer.applesignin", CL(@"Apple 登录", @"Sign in with Apple")],
            @[@"com.apple.developer.siri", @"Siri"],
            @[@"com.apple.developer.maps", CL(@"地图", @"Maps")],
            @[@"com.apple.developer.in-app-payments", @"Apple Pay"],
            @[@"com.apple.developer.default-data-protection", CL(@"数据保护", @"Data Protection")],
            @[@"get-task-allow", CL(@"可调试 (get-task-allow)", @"Debuggable (get-task-allow)")],
            @[@"beta-reports-active", @"TestFlight"],
        ];
        NSMutableArray *entRows = [NSMutableArray array];
        [entRows addObject:@{@"k": CL(@"权限数量", @"Entitlements"), @"v": [NSString stringWithFormat:@"%lu", (unsigned long)ent.count]}];
        for (NSArray *pair in known) {
            id val = ent[pair[0]];
            if (!val) continue;
            NSString *text;
            if ([val isKindOfClass:[NSArray class]]) text = [val componentsJoinedByString:@"\n"];
            else if ([val isKindOfClass:[NSNumber class]]) text = [val boolValue] ? CL(@"有", @"Yes") : CL(@"无", @"No");
            else text = [NSString stringWithFormat:@"%@", val];
            [entRows addObject:@{@"k": pair[1], @"v": text, @"fit": @YES, @"wrap": @YES}];
        }
        [sections addObject:entRows];
        [titles addObject:CL(@"权限", @"Entitlements")];
    }
    [sections addObject:rows];
    [titles addObject:CL(@"我的备注", @"My Note")];
    [sections addObject:@[@{@"k": CL(@"删除这套证书", @"Delete This Certificate"), @"v": @"", @"act": @"delete", @"red": @YES}]];
    [titles addObject:@""];
    _sections = sections;
    _sectionTitles = titles;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return _sections.count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return _sectionTitles[section]; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _sections[section].count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    CertDetailCell *cell = [tableView dequeueReusableCellWithIdentifier:@"d"];
    if (!cell) cell = [[CertDetailCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"d"];
    NSDictionary *row = _sections[indexPath.section][indexPath.row];
    cell.titleLabel.text = row[@"k"];
    [cell setValueText:row[@"v"] ?: @""];
    cell.titleLabel.textColor = [row[@"red"] boolValue] ? [UIColor systemRedColor] : [UIColor labelColor];
    cell.accessoryType = row[@"act"] ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.selectionStyle = row[@"act"] ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    return cell;
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point {
    NSDictionary *row = _sections[indexPath.section][indexPath.row];
    NSString *copy = row[@"copy"];
    if (!copy.length) return nil;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        UIAction *act = [UIAction actionWithTitle:CL(@"复制 Bundle ID", @"Copy Bundle ID")
                                            image:[UIImage systemImageNamed:@"doc.on.doc"]
                                       identifier:nil
                                          handler:^(__kindof UIAction *a) {
            [UIPasteboard generalPasteboard].string = copy;
        }];
        return [UIMenu menuWithTitle:@"" children:@[act]];
    }];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = _sections[indexPath.section][indexPath.row];
    NSString *act = row[@"act"];
    if ([act isEqualToString:@"note"]) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"编辑备注", @"Edit Note")
                                                                      message:CL(@"签名后的文件名会带上这个备注，方便区分是哪台设备的证书。", @"Signed files will carry this note in their names, so you can tell which device each certificate belongs to.")
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = self->_cert[@"note"]; }];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"保存", @"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [CertStore updateNote:ac.textFields.firstObject.text ?: @"" forCert:self.certId];
            [self viewWillAppear:NO];
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    } else if ([act isEqualToString:@"markLocal"]) {
        NSArray *udids = _cert[@"profUDIDs"];
        if (udids.count == 1) {
            [CertStore setThisDeviceUDID:udids.firstObject manual:YES];
            [self viewWillAppear:NO];
        }
    } else if ([act isEqualToString:@"unmarkLocal"]) {
        [CertStore clearThisDeviceUDID];
        [self viewWillAppear:NO];
    } else if ([act isEqualToString:@"delete"]) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"删除这套证书？", @"Delete this certificate?")
                                                                      message:CL(@"证书文件、描述文件和保存的密码都会删掉。", @"The certificate, profile and saved password will all be removed.")
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"删除", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [CertStore deleteCert:self.certId];
            [self.navigationController popViewControllerAnimated:YES];
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    }
}

@end

#pragma mark - 列表页

@interface CertViewController () <UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate>
@end

@implementation CertViewController {
    UITableView *_table;
    UILabel *_emptyLabel;
    NSArray<NSDictionary *> *_certs;
    int _importStep; // 0 空闲 1 等 p12 2 等描述文件
    NSString *_pendingP12;
    NSString *_pendingProfile;
    UIBarButtonItem *_btnAdd;
    UIBarButtonItem *_btnSelect;
    UIBarButtonItem *_selectAllItem;
    UIBarButtonItem *_deleteItem;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.estimatedRowHeight = 96;
    _table.sectionHeaderTopPadding = 0; // 系统默认会在分区头上再叠一层内边距，不清零改 header 高度也没用
    _table.allowsMultipleSelectionDuringEditing = YES; // 原生多选（和应用库一致）
    _table.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_table];
    _emptyLabel = [[UILabel alloc] init];
    _emptyLabel.textColor = [UIColor secondaryLabelColor];
    _emptyLabel.font = [UIFont systemFontOfSize:16];
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.numberOfLines = 0;
    _emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_emptyLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_table.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_table.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_table.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_table.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_emptyLabel.centerXAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerXAnchor],
        [_emptyLabel.centerYAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerYAnchor],
        [_emptyLabel.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:32],
        [_emptyLabel.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-32],
    ]];
    _btnAdd = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                            target:self
                                                            action:@selector(startImport)];
    // 「选择」放右侧（同系统文件页），标题位置和各页统一；外屏竖排栏里选择在上、+ 在下
    _btnSelect = [[UIBarButtonItem alloc] initWithTitle:CL(@"选择", @"Select")
                                                  style:UIBarButtonItemStylePlain
                                                 target:self action:@selector(onToggleSelect)];
    UIBarButtonItem *gap = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace
                                                                         target:nil action:nil];
    gap.width = 8;
    self.navigationItem.rightBarButtonItems = @[_btnAdd, gap, _btnSelect];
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
    if (self.isEditing) [self setEditing:NO animated:NO];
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
    // selectionStyle=None 时系统不填充多选勾（应用库踩过），选择模式下切回 Default
    for (UITableViewCell *c in _table.visibleCells) {
        c.selectionStyle = editing ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    }
    [_table reloadData]; // 同应用库：防复用 cell 选中状态脱节
    if (editing) [self updateSelectionToolbar];
}

- (void)updateSelectionToolbar {
    NSInteger selected = (NSInteger)_table.indexPathsForSelectedRows.count;
    _deleteItem.enabled = selected > 0;
    _deleteItem.title = selected > 0
        ? [NSString stringWithFormat:CL(@"删除（%ld）", @"Delete (%ld)"), (long)selected]
        : CL(@"删除", @"Delete");
    BOOL allSelected = _certs.count > 0 && selected == (NSInteger)_certs.count;
    _selectAllItem.title = allSelected ? CL(@"取消全选", @"Deselect All") : CL(@"全选", @"Select All");
}

- (void)onSelectAll {
    NSInteger selected = (NSInteger)_table.indexPathsForSelectedRows.count;
    BOOL allSelected = _certs.count > 0 && selected == (NSInteger)_certs.count;
    for (NSInteger s = 0; s < (NSInteger)_certs.count; s++) {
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
        if (ip.section < (NSInteger)_certs.count && _certs[ip.section][@"id"]) [ids addObject:_certs[ip.section][@"id"]];
    }
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:
        [NSString stringWithFormat:CL(@"删除选中的 %ld 套证书？", @"Delete %ld selected certificates?"), (long)ids.count]
        message:CL(@"证书文件、描述文件和保存的密码都会删掉，无法恢复。", @"The certificate files, profiles and saved passwords will all be removed. This cannot be undone.")
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"删除", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        for (NSString *cid in ids) [CertStore deleteCert:cid];
        __strong typeof(self) strongSelf = ws;
        if (!strongSelf) return;
        strongSelf->_certs = [CertStore allCerts];
        strongSelf->_emptyLabel.hidden = strongSelf->_certs.count > 0;
        [strongSelf->_table reloadData];
        [strongSelf setEditing:NO animated:YES];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if (previous.userInterfaceStyle != self.traitCollection.userInterfaceStyle) [_table reloadData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.title = CL(@"证书", @"Certificates");
    _emptyLabel.text = CL(@"还没有导入证书。\n点击右上侧+号，一次选齐 p12 和描述文件，也可以选包含两者的 zip 压缩包。", @"No certificates yet.\nTap + at the top right: select the p12 and the profile together, or a zip containing both.");
    _certs = [CertStore allCerts];
    _emptyLabel.hidden = _certs.count > 0;
    // 读不到本机 UDID 时（多半因为本应用是企业证书签的）在列表顶部给一行提示
    BOOL hasPersonal = NO;
    for (NSDictionary *c in _certs) if (![c[@"certType"] isEqualToString:@"enterprise"]) hasPersonal = YES;
    if (![CertStore thisDeviceUDID] && hasPersonal) {
        UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(22, 6, MAX(self.view.bounds.size.width - 44, 100), 0)];
        hint.text = CL(@"当前读不到本机 UDID（本应用可能由企业证书签名，描述文件里没有设备列表）。点开任意一本个人证书，在详情里点「设为本机证书」即可。", @"This device's UDID can't be read right now (this app may be enterprise-signed, and enterprise profiles carry no device list). Open any personal certificate and tap Set as This Device's Certificate in its details.");
        hint.font = [UIFont systemFontOfSize:13];
        hint.textColor = [UIColor secondaryLabelColor];
        hint.numberOfLines = 0;
        [hint sizeToFit];
        CGRect f = hint.frame;
        f.size.height += 10;
        hint.frame = f;
        _table.tableHeaderView = hint;
    } else {
        _table.tableHeaderView = nil;
    }
    [_table reloadData];
}

#pragma mark 列表

// 每套证书独占一个分区，视觉上就是一张张分开的卡片；卡片间距收紧
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return 4; }
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return 4; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return _certs.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    CertCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cert"];
    if (!cell) cell = [[CertCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"cert"];
    NSDictionary *cert = _certs[indexPath.section];
    BOOL enterprise = [cert[@"certType"] isEqualToString:@"enterprise"];
    cell.iconView.image = CertIconImage(enterprise, self.traitCollection);
    NSString *note = cert[@"note"];
    cell.nameLabel.text = [note length] ? note : cert[@"cn"];
    // 类型药丸紧跟备注名（个人蓝、企业靛色），范围药丸随后（通用紫/本机绿/其他设备灰）
    UIColor *typeColor = enterprise ? [UIColor systemIndigoColor] : [UIColor systemBlueColor];
    cell.typePill.backgroundColor = [typeColor colorWithAlphaComponent:0.15];
    cell.typePillLabel.textColor = typeColor;
    cell.typePillLabel.text = enterprise ? CL(@"企业", @"Enterprise") : CL(@"个人", @"Personal");
    NSString *scope = [CertStore scopeForCert:cert];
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
    NSInteger days = [CertStore daysLeftForCert:cert];
    NSString *daysText = StatusText(days);
    // 剩余天数用状态色加粗重点显示（绿=充足 黄=30 天内 红=已过期）；基础段也带字体/次要色
    NSMutableAttributedString *attr =
        [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"ID:%@ · ", cert[@"team"] ?: @""]
                                               attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:15],
                                                            NSForegroundColorAttributeName: [UIColor secondaryLabelColor]}];
    [attr appendAttributedString:[[NSAttributedString alloc] initWithString:daysText attributes:@{
        NSForegroundColorAttributeName: StatusColor(days),
        NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]}]];
    cell.idLabel.attributedText = attr; // 必须最后赋值，之后改 font/textColor 会冲平颜色
    NSArray *udids = cert[@"profUDIDs"];
    if ([cert[@"profAllDevices"] boolValue]) {
        cell.udidLabel.text = CL(@"全部设备", @"All devices");
    } else if (udids.count == 1) {
        cell.udidLabel.text = [NSString stringWithFormat:@"UDID:%@", udids.firstObject];
    } else if (udids.count > 1) {
        cell.udidLabel.text = [NSString stringWithFormat:CL(@"UDID:%@（共 %lu 台）", @"UDID:%@ (%lu devices)"),
                               udids.firstObject, (unsigned long)udids.count];
    } else {
        cell.udidLabel.text = @"";
    }
    cell.selectionStyle = tableView.isEditing ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    [cell setSelected:[tableView.indexPathsForSelectedRows containsObject:indexPath] animated:NO]; // 全选后屏外行创建时手动对齐选中态
    return cell;
}

- (void)tableView:(UITableView *)tableView didDeselectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView.isEditing) [self updateSelectionToolbar];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView.isEditing) { // 选择模式下点行只是勾选，不进详情
        [self updateSelectionToolbar];
        return;
    }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    CertDetailViewController *d = [[CertDetailViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    d.certId = _certs[indexPath.section][@"id"];
    [self.navigationController pushViewController:d animated:YES];
}

// 左滑操作：导出（蓝）+ 删除（红，点后还要确认）
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView.isEditing) return nil;
    NSDictionary *cert = _certs[indexPath.section];
    NSString *certId = cert[@"id"];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:CL(@"删除", @"Delete")
        handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
            completion(YES);
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"删除这套证书？", @"Delete this certificate?")
                                                                          message:CL(@"证书文件、描述文件和保存的密码都会删掉。", @"The certificate, profile and saved password will all be removed.")
                                                                   preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
            [ac addAction:[UIAlertAction actionWithTitle:CL(@"删除", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                [CertStore deleteCert:certId];
                self->_certs = [CertStore allCerts];
                self->_emptyLabel.hidden = self->_certs.count > 0;
                [self->_table reloadData];
            }]];
            [self presentViewController:ac animated:YES completion:nil];
        }];
    UIContextualAction *exp = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:CL(@"导出", @"Export")
        handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
            completion(YES);
            [self exportCert:cert fromCell:[tableView cellForRowAtIndexPath:indexPath]];
        }];
    exp.backgroundColor = [UIColor systemBlueColor];
    UISwipeActionsConfiguration *cfg = [UISwipeActionsConfiguration configurationWithActions:@[del, exp]];
    cfg.performsFirstActionWithFullSwipe = NO;
    return cfg;
}

// 把 p12 + 描述文件打成一个 zip 再走系统分享（格式和导入的 zip 一致，能直接导回去）
- (void)exportCert:(NSDictionary *)cert fromCell:(UITableViewCell *)cell {
    NSString *certId = cert[@"id"];
    NSString *name = [cert[@"note"] length] ? cert[@"note"] : (cert[@"team"] ?: @"cert");
    name = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:"]] componentsJoinedByString:@"_"];
    NSString *zipPath = [NSTemporaryDirectory() stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"zip"]];
    [[NSFileManager defaultManager] removeItemAtPath:zipPath error:nil];
    struct zip_t *zip = zip_open(zipPath.UTF8String, 0, 'w');
    if (!zip) return;
    zip_entry_open(zip, "cert.p12");
    zip_entry_fwrite(zip, [CertStore p12PathForCert:certId].UTF8String);
    zip_entry_close(zip);
    zip_entry_open(zip, "profile.mobileprovision");
    zip_entry_fwrite(zip, [CertStore profilePathForCert:certId].UTF8String);
    zip_entry_close(zip);
    zip_close(zip);
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:zipPath]] applicationActivities:nil];
    avc.popoverPresentationController.sourceView = cell ?: self.view;
    avc.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:avc animated:YES completion:nil];
}

#pragma mark 导入

- (void)startImport {
    _importStep = 0;
    _pendingP12 = nil;
    _pendingProfile = nil;
    [self presentPickerMultiple:YES];
}

// 分享页传入：只传一个 p12 或描述文件时，现有流程会提示补选另一个
- (void)importFilesAtURLs:(NSArray<NSURL *> *)urls {
    if (!urls.count) return;
    _importStep = 0;
    _pendingP12 = nil;
    _pendingProfile = nil;
    [self loadViewIfNeeded];
    [self documentPicker:nil didPickDocumentsAtURLs:urls];
}

- (void)presentPickerMultiple:(BOOL)multiple {
    // 4.9.45：旧 UTI 过滤在 iOS 27 上可能让证书文件全灰；改现代 API，
    // 扩展名类型 + zip + public.data 兜底，选错由 classifyFile 弹窗明说。
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    for (NSString *ext in @[@"p12", @"pfx", @"mobileprovision"]) {
        UTType *ty = [UTType typeWithFilenameExtension:ext];
        if (ty) [types addObject:ty];
    }
    UTType *zipType = [UTType typeWithIdentifier:@"public.zip-archive"];
    if (zipType) [types addObject:zipType];
    [types addObject:UTTypeData];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = multiple;
    picker.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    _importStep = 0;
}

// 文件分类：1=p12 2=描述文件 3=zip 0=认不出（先看扩展名，再看内容特征）
- (int)classifyFile:(NSString *)path {
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *head = [fh readDataOfLength:4];
    [fh closeFile];
    const unsigned char *b = (const unsigned char *)head.bytes;
    if (head.length >= 4 && b[0] == 'P' && b[1] == 'K' && b[2] == 3 && b[3] == 4) return 3;
    NSString *ext = path.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"zip"]) return 3;
    if ([ext isEqualToString:@"mobileprovision"]) return 2;
    if ([ext isEqualToString:@"p12"] || [ext isEqualToString:@"pfx"]) return 1;
    unsigned long long size = [[[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil] fileSize];
    if (size > 0 && size < 5 * 1024 * 1024 && [CertStore parseProfileAtPath:path]) return 2;
    if (head.length >= 1 && b[0] == 0x30) return 1;
    return 0;
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    if (url) [self documentPicker:controller didPickDocumentsAtURLs:@[url]];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.count == 0) { _importStep = 0; return; }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    int idx = 0;
    for (NSURL *url in urls) {
        NSString *dest = [NSTemporaryDirectory() stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"certimp_%d_%@", idx, url.lastPathComponent ?: @"file"]];
        idx++;
        [fm removeItemAtPath:dest error:nil];
        BOOL scoped = [url startAccessingSecurityScopedResource];
        BOOL ok = [fm copyItemAtURL:url toURL:[NSURL fileURLWithPath:dest] error:nil];
        if (scoped) [url stopAccessingSecurityScopedResource];
        if (ok) [paths addObject:dest];
    }
    if (paths.count == 0) {
        _importStep = 0;
        [self showError:CL(@"文件复制失败，再试一次。", @"Failed to copy the file. Try again.")];
        return;
    }
    if (_importStep == 1 || _importStep == 2) {
        // 补选环节：按内容归位，选错类型就自动放到另一个位置
        NSString *p = paths.firstObject;
        int kind = [self classifyFile:p];
        if (kind == 3) { _importStep = 0; [self handleZipAtPath:p]; return; }
        if (_importStep == 1) {
            if (kind == 2 && !_pendingProfile) _pendingProfile = p; else _pendingP12 = p;
        } else {
            if (kind == 1 && !_pendingP12) _pendingP12 = p; else _pendingProfile = p;
        }
        if (_pendingP12 && _pendingProfile) {
            _importStep = 0;
            [self askPasswordSoon];
        } else {
            _importStep = _pendingP12 ? 2 : 1;
            [self promptForOtherFileSoon];
        }
        return;
    }
    [self handlePickedPaths:paths];
}

- (void)handlePickedPaths:(NSArray<NSString *> *)paths {
    NSString *zipPath = nil, *p12 = nil, *prof = nil;
    for (NSString *p in paths) {
        int kind = [self classifyFile:p];
        if (kind == 3 && !zipPath) zipPath = p;
        else if (kind == 1 && !p12) p12 = p;
        else if (kind == 2 && !prof) prof = p;
    }
    if (zipPath) { [self handleZipAtPath:zipPath]; return; }
    if (p12) _pendingP12 = p12;
    if (prof) _pendingProfile = prof;
    if (_pendingP12 && _pendingProfile) { [self askPasswordSoon]; return; }
    if (!_pendingP12 && !_pendingProfile) {
        [self showError:CL(@"没认出证书文件：请选择 .p12 和 .mobileprovision，或包含这两者的 zip 压缩包。", @"Unrecognized files. Pick a .p12 and a .mobileprovision, or a zip containing both.")];
        return;
    }
    // 只选了一个：先弹提示说明已选了哪个、还要选哪个，确认后再打开选择器
    _importStep = _pendingP12 ? 2 : 1;
    [self promptForOtherFileSoon];
}

- (void)handleZipAtPath:(NSString *)zipPath {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"certimp_zip"];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:dir error:nil];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    if (zip_extract(zipPath.UTF8String, dir.UTF8String, NULL, NULL) != 0) {
        [self showError:CL(@"压缩包格式不对：打不开这个压缩包。", @"Invalid archive: cannot open this zip file.")];
        return;
    }
    NSString *p12 = nil, *prof = nil;
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:dir];
    NSString *rel;
    while ((rel = [en nextObject])) {
        if ([rel hasPrefix:@"__MACOSX"]) continue;
        NSString *full = [dir stringByAppendingPathComponent:rel];
        BOOL isDir = NO;
        [fm fileExistsAtPath:full isDirectory:&isDir];
        if (isDir) continue;
        int kind = [self classifyFile:full];
        if (kind == 1 && !p12) p12 = full;
        else if (kind == 2 && !prof) prof = full;
    }
    if (!p12) {
        [self showError:CL(@"压缩包格式不对：里面没有 .p12 证书文件。", @"Invalid archive: no .p12 certificate file inside.")];
        return;
    }
    if (!prof) {
        [self showError:CL(@"压缩包格式不对：里面没有 .mobileprovision 描述文件。", @"Invalid archive: no .mobileprovision profile inside.")];
        return;
    }
    _pendingP12 = p12;
    _pendingProfile = prof;
    [self askPasswordSoon];
}

- (void)promptForOtherFileSoon {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self->_importStep == 0) return;
        BOOL needProfile = (self->_importStep == 2);
        UIAlertController *ac = [UIAlertController
            alertControllerWithTitle:needProfile ? CL(@"已选择证书文件", @"Certificate Selected")
                                                 : CL(@"已选择描述文件", @"Profile Selected")
                             message:needProfile ? CL(@"接下来请选择这张证书配套的描述文件（.mobileprovision）。", @"Next, pick the provisioning profile (.mobileprovision) that goes with this certificate.")
                                                 : CL(@"接下来请选择配套的 p12 证书文件。", @"Next, pick the matching p12 certificate file.")
                      preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            self->_importStep = 0;
            self->_pendingP12 = nil;
            self->_pendingProfile = nil;
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:needProfile ? CL(@"选择描述文件", @"Pick Profile") : CL(@"选择证书文件", @"Pick Certificate")
                                               style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (self->_importStep != 0) [self presentPickerMultiple:NO];
            });
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    });
}

- (void)askPasswordSoon {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self trySilentImportThenAsk];
    });
}

// 先静默试通用密码（卖家证书和本 app 导出的证书多半是这几个），中了直接导入不弹窗；
// 都不对才弹密码框手动输入
- (void)trySilentImportThenAsk {
    NSString *p12 = _pendingP12;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (NSString *pw in @[@"", @"1", @"1234", @"123456", @"0000"]) {
            char jsonBuf[4096], errBuf[64];
            int rc = zs_parse_p12(p12.UTF8String, pw.UTF8String, jsonBuf, sizeof(jsonBuf), errBuf, sizeof(errBuf));
            if (rc == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self doImportWithPassword:pw note:@"" silentPassword:pw];
                });
                return;
            }
            if (![[NSString stringWithUTF8String:errBuf] isEqualToString:@"badpass"]) break;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [self askPasswordAndNote]; });
    });
}

- (void)askPasswordAndNote {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"证书密码", @"Certificate Password")
                                                                  message:CL(@"输入这张 p12 的密码（备注可不填，之后也能改）。密码只存本机钥匙串。", @"Enter the p12 password (the note is optional and can be changed later). The password is stored only in this device's Keychain.")
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = CL(@"p12 密码", @"p12 password");
        tf.secureTextEntry = YES;
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = CL(@"备注，如：大号手机", @"Note, e.g. Main phone");
    }];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"取消", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"导入", @"Import") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *password = ac.textFields[0].text ?: @"";
        NSString *note = ac.textFields[1].text ?: @"";
        [self doImportWithPassword:password note:note silentPassword:nil];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)doImportWithPassword:(NSString *)password note:(NSString *)note silentPassword:(NSString *)silentPassword {
    NSString *p12 = _pendingP12, *prof = _pendingProfile;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        char jsonBuf[4096], errBuf[64];
        int rc = zs_parse_p12(p12.UTF8String, password.UTF8String, jsonBuf, sizeof(jsonBuf), errBuf, sizeof(errBuf));
        if (rc != 0) {
            NSString *code = [NSString stringWithUTF8String:errBuf];
            NSString *msg = [code isEqualToString:@"badpass"] ? CL(@"证书密码不正确。", @"Incorrect certificate password.")
                          : [code isEqualToString:@"nopkey"] ? CL(@"这个 p12 里没有私钥，不能用来签名。", @"This p12 has no private key and cannot sign.")
                          : CL(@"p12 文件读不出来，不是有效的证书文件。", @"Cannot read the p12 file. It is not a valid certificate file.");
            dispatch_async(dispatch_get_main_queue(), ^{ [self showError:msg]; });
            return;
        }
        NSDictionary *p12Info = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:jsonBuf length:strlen(jsonBuf)] options:0 error:nil];
        NSDictionary *profInfo = [CertStore parseProfileAtPath:prof];
        if (!profInfo) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self showError:CL(@"描述文件解析失败，确认选的是 .mobileprovision 文件。", @"Failed to parse the profile. Make sure you picked the .mobileprovision file.")];
            });
            return;
        }
        NSDictionary *existing = [CertStore existingCertForP12Info:p12Info profileInfo:profInfo];
        if (existing) {
            NSString *name = [existing[@"note"] length] ? existing[@"note"] : existing[@"cn"];
            dispatch_async(dispatch_get_main_queue(), ^{
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"证书已存在", @"Certificate Already Imported")
                                                                              message:[NSString stringWithFormat:CL(@"这张证书已经在列表里了（%@），重复的没有保存。", @"This certificate is already in your list (%@). The duplicate was not saved."), name]
                                                                       preferredStyle:UIAlertControllerStyleAlert];
                [ac addAction:[UIAlertAction actionWithTitle:CL(@"好", @"OK") style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:ac animated:YES completion:nil];
            });
            return;
        }
        NSDictionary *meta = [CertStore addCertWithP12Path:p12 profilePath:prof password:password note:note p12Info:p12Info profileInfo:profInfo];
        [LogStore append:[NSString stringWithFormat:@"证书导入%@：%@%@",
                          meta ? @"成功" : @"失败",
                          [meta[@"note"] length] ? meta[@"note"] : (meta[@"cn"] ?: @""),
                          silentPassword ? @"（通用密码静默导入）" : @""]];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (meta) {
                self->_certs = [CertStore allCerts];
                self->_emptyLabel.hidden = self->_certs.count > 0;
                [self->_table reloadData];
                if (silentPassword) {
                    NSString *name = [meta[@"note"] length] ? meta[@"note"] : meta[@"cn"];
                    NSString *pwText = silentPassword.length ? silentPassword : CL(@"（无密码）", @"(none)");
                    UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"导入成功", @"Imported")
                        message:[NSString stringWithFormat:CL(@"「%@」已导入，密码：%@（已存入钥匙串）。", @"%@ imported. Password: %@ (saved to Keychain)."), name, pwText]
                        preferredStyle:UIAlertControllerStyleAlert];
                    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                        tf.placeholder = CL(@"备注名称（可不填）", @"Note name (optional)");
                        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
                        tf.autocorrectionType = UITextAutocorrectionTypeNo;
                    }];
                    NSString *certId = meta[@"id"];
                    __weak typeof(self) ws2 = self;
                    [ac addAction:[UIAlertAction actionWithTitle:CL(@"确认", @"Confirm") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                        NSString *noteText = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                        if (noteText.length && certId) {
                            [CertStore updateNote:noteText forCert:certId];
                            CertViewController *ss = ws2;
                            if (ss) { ss->_certs = [CertStore allCerts]; [ss->_table reloadData]; }
                        }
                    }]];
                    [self presentViewController:ac animated:YES completion:nil];
                }
            } else {
                [self showError:CL(@"保存证书失败，再试一次。", @"Failed to save the certificate. Try again.")];
            }
        });
    });
}

- (void)showError:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:CL(@"导入失败", @"Import Failed") message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:CL(@"好", @"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
