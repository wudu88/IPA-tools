#import "ViewController.h"
#import "SignRunner.h"
#import "CertStore.h"
#import "SignedStore.h"
#import "PluginPickViewController.h"
#import "CertPickViewController.h"
#import "InstallFlow.h"
#import "ShareDomainConfigViewController.h"
#import "LogStore.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#include "patcher.h"
#include "zip.h"

static UIButtonConfiguration *GlassButtonConfiguration(BOOL prominent);

@interface ViewController () <UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, UITableViewDataSource, UITableViewDelegate, UITableViewDragDelegate, UITableViewDropDelegate, UIAdaptivePresentationControllerDelegate>
@property (nonatomic, strong) UIScrollView *pageScroll;
@property (nonatomic, strong) UILabel *versionLabel;
@property (nonatomic, strong) UIView *githubCard;
@property (nonatomic, strong) UILabel *githubTitleLabel;
@property (nonatomic, strong) UILabel *githubDetailLabel;
@property (nonatomic, strong) UIImageView *githubChevronView;
@property (nonatomic, strong) UIButton *githubButton;
@property (nonatomic, strong) UIView *ipaCard;
@property (nonatomic, strong) UIImageView *ipaCardIcon;
@property (nonatomic, strong) UILabel *ipaCardTitle;
@property (nonatomic, strong) UILabel *ipaCardDetail;
@property (nonatomic, strong) UILabel *ipaCardChange;
@property (nonatomic, strong) UIButton *ipaCardTap;
@property (nonatomic, strong) UIImage *ipaIconImage;
@property (nonatomic, strong) UIButton *iconEditButton;
@property (nonatomic, strong) UIButton *iconTapButton;    // 图标本身的点击区（和编辑按钮一样弹选项）   // IPA 卡片图标右下角的编辑按钮
@property (nonatomic, strong) UIImage *customIconImage;   // 用户选的替换图标（nil = 用原图标）
@property (nonatomic, assign) BOOL pickingIconFile;       // 文件选择器当前是在选图标
@property (nonatomic, strong) UILabel *langLabel;
@property (nonatomic, strong) UISegmentedControl *langSeg;
@property (nonatomic, assign) BOOL english;
@property (nonatomic, copy) NSString *infoAppName;
@property (nonatomic, copy) NSString *infoVer;
@property (nonatomic, copy) NSString *infoBID;
@property (nonatomic, copy) NSString *infoSdk;
@property (nonatomic, copy) NSString *infoMinos;
@property (nonatomic, copy) NSString *infoDT;
@property (nonatomic, strong) UILabel *sdkLabel;
@property (nonatomic, strong) UITextField *versionField;
@property (nonatomic, strong) UISwitch *swSDK;
@property (nonatomic, strong) UILabel *ipadLabel;
@property (nonatomic, strong) UISwitch *swIpad;
@property (nonatomic, strong) UILabel *shareLabel;
@property (nonatomic, strong) UILabel *accessLabel;
@property (nonatomic, strong) UILabel *hzLabel;
@property (nonatomic, strong) UILabel *gameLabel;
@property (nonatomic, strong) UILabel *watchLabel;
@property (nonatomic, strong) UILabel *schemeLabel;
@property (nonatomic, strong) UISwitch *swShare;
@property (nonatomic, strong) UISwitch *swAccess;
@property (nonatomic, strong) UISwitch *swHz;
@property (nonatomic, strong) UISwitch *swGame;
@property (nonatomic, strong) UISwitch *swWatch;
@property (nonatomic, strong) UISwitch *swScheme;
@property (nonatomic, strong) UILabel *minosLabel;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *verLabel;
@property (nonatomic, strong) UILabel *bidLabel;
@property (nonatomic, strong) UILabel *certBidLabel;
@property (nonatomic, strong) UITextField *minosField;
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, strong) UITextField *verField;
@property (nonatomic, strong) UITextField *bidField;
@property (nonatomic, strong) UISwitch *swMinos;
@property (nonatomic, strong) UISwitch *swName;
@property (nonatomic, strong) UISwitch *swVer;
@property (nonatomic, strong) UISwitch *swBid;
@property (nonatomic, strong) UISwitch *swCertBid; // 使用证书 Bundle ID：跟随当前选中证书
@property (nonatomic, strong) UILabel *appearLabel;
@property (nonatomic, strong) UISegmentedControl *appearSeg;
@property (nonatomic, strong) UISwitch *swAppear;
@property (nonatomic, strong) UIButton *patchButton;
@property (nonatomic, strong) UILabel *pluginLabel;
@property (nonatomic, strong) UIView *pluginChipsView;
@property (nonatomic, strong) UIButton *pluginPickButton;
@property (nonatomic, strong) UIButton *pluginClearButton;
@property (nonatomic, strong) UIButton *pluginSelectAllButton;
@property (nonatomic, strong) UIButton *pluginExportButton;
@property (nonatomic, strong) UITableView *pluginTable; // 当前 IPA 的插件列表（可拖拽排序）
@property (nonatomic, strong) UILabel *certLabel;
@property (nonatomic, strong) UIView *certChipsView;
@property (nonatomic, strong) UIButton *certPickButton;
@property (nonatomic, copy) NSString *chipsSignature; // 已选插件/证书+宽度+语言，变了才重建已选列表
@property (nonatomic, assign) CGFloat pluginChipsH;
@property (nonatomic, assign) CGFloat certChipsH;
@property (nonatomic, strong) UIButton *signRunButton;
@property (nonatomic, copy) NSString *inputCopyPath; // 选中的原 IPA 在临时目录的副本（会话内有效）
@property (nonatomic, copy) NSString *sourceOrigBundleId; // 继续编辑带过来的原始 Bundle ID（普通选文件为 nil）
@property (nonatomic, copy) NSString *lastSignFingerprint; // 上次全部签名成功时的参数指纹（防误触重复签名）
@property (nonatomic, assign) BOOL skipDupeCheckOnce;      // 弹窗里选了「仍要重新签名」时放行一次
@property (nonatomic, assign) BOOL signAfterRun;     // 修改成功后自动接着签名
@property (nonatomic, assign) BOOL saveAfterRun;     // 修改成功后走「保存设置」收尾（登记应用库 + 弹选项）
@property (nonatomic, copy) NSString *pendingSignPath;  // 等选完证书再签的 IPA 路径（选证书浮层回来后自动续上）
@property (nonatomic, copy) NSString *pendingSignName;
@property (nonatomic, strong) NSArray<NSDictionary *> *lastSignedMetas; // 最近一次签名生成的包（安装入口用）
@property (nonatomic, assign) BOOL lastSignLocalOK;  // 最近一次签名里有没有能装本机的包（决定安装弹窗置灰）
@property (nonatomic, assign) BOOL lastSignOtherOK;  // 最近一次签名里有没有能给其他设备的包
@property (nonatomic, strong) NSMutableArray *pluginEntries; // 当前插件列表（即签名后的最终集合）：{name, method(main/lc), origin(ipa/lib)}
@property (nonatomic, strong) NSArray *origPlugins;          // 载入时扫描到的原始插件：{name, loc(root/fw), loads[精确加载名]}
@property (nonatomic, strong) UITextView *logView;
@property (nonatomic, strong) UILabel *modLabel;
@property (nonatomic, strong) UILabel *logLabel;
@property (nonatomic, strong) UIButton *logClearButton;
@property (nonatomic, strong) UIButton *logExportButton;
@property (nonatomic, strong) UIView *modCard;      // 修改选项分组卡（和另外几页的 InsetGrouped 卡片同款）
@property (nonatomic, strong) UIView *pluginCard;   // 注入插件分组卡
@property (nonatomic, strong) UIView *certCard;     // 签名证书分组卡
@property (nonatomic, assign) BOOL pluginSelecting; // 插件多选模式（全选进入，取消退出）
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedPluginNames;
@property (nonatomic, strong) NSArray<UIView *> *modSeparators; // 修改行之间的发丝分隔线
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, assign) BOOL infoIpad;
@property (nonatomic, assign) BOOL infoHasSB;
@property (nonatomic, strong) NSMutableDictionary *infoDict;
@property (nonatomic, assign) long plistFormat;

@property (nonatomic, copy) NSString *workDir;     // 解包目录
@property (nonatomic, copy) NSString *appDir;      // .app 目录
@property (nonatomic, copy) NSString *exePath;     // 主程序完整路径
@property (nonatomic, copy) NSString *exeRelPath;  // 主程序在 zip 内的相对路径
@property (nonatomic, copy) NSString *plistPath;   // Info.plist 完整路径
@property (nonatomic, copy) NSString *origBase;    // 原文件名（不含扩展名）
@property (nonatomic, copy) NSString *outputPath;  // 改好的 IPA 路径
@property (nonatomic, assign) BOOL busy;
@end

@implementation ViewController

static BOOL gShareImportActive = NO;
+ (void)setShareImportActive:(BOOL)active { gShareImportActive = active; }
+ (BOOL)shareImportActive { return gShareImportActive; }

// 专用缓存区（Library/Caches/IPACache）：选中的原包、解压目录、未确认的输出都只放这里，
// 绝不进文稿。只有点了「保存设置」登记进应用库、或签名成品登记进应用库，文件才进文稿。
// 清理时机：app 启动时整区清空；选中新 IPA 时清掉上一个的暂存。
+ (NSString *)cacheAreaPath {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [base stringByAppendingPathComponent:@"IPACache"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (void)purgeCacheArea {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [base stringByAppendingPathComponent:@"IPACache"];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:dir error:nil];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.english = [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"];
    self.title = [self L:@"IPA工具" en:@"IPA Tools"];
    // 用系统导航栏（外屏时自动变右侧竖排悬浮栏，和其他页一致）：右上 + 号选 IPA
    UIBarButtonItem *plusBtn = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"plus"]
                style:UIBarButtonItemStylePlain
               target:self
               action:@selector(onPick)];
    UIBarButtonItem *shareCfgBtn = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"gearshape"]
                style:UIBarButtonItemStylePlain
               target:self
               action:@selector(onShareConfig)];
    self.navigationItem.rightBarButtonItems = @[plusBtn, shareCfgBtn];
    // 导航栏不做任何外观定制，和证书/应用库/发现页完全一致（默认外观）；
    // 此前透明外观/置空背景图/关大标题都去不掉顶部背景带（4.7.2–4.8.0 真机验证）
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;

    // 启动时清空临时区和专用缓存区：清掉历次处理残留（解压目录、未确认的输出等），文稿里的成品不动；
    // 顺带清掉旧版本写在文稿根目录的散装输出 IPA（新版本只写缓存区，成品都登记在应用库里）
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
        // 冷启动从分享打开：导入与清理竞态，清理会删掉刚复制的分享文件和
        // IPACache 里的原包/解包目录（能选、跳转过来却不导入的根因）。
        // 本次启动跳过清理，下次普通启动再清。
        if ([ViewController shareImportActive]) return;
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *tmp = NSTemporaryDirectory();
        for (NSString *item in [fm contentsOfDirectoryAtPath:tmp error:nil]) {
            if ([ViewController shareImportActive]) return; // 导入中途开始，立刻停手
            [fm removeItemAtPath:[tmp stringByAppendingPathComponent:item] error:nil];
        }
        if ([ViewController shareImportActive]) return;
        [ViewController purgeCacheArea];
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        for (NSString *item in [fm contentsOfDirectoryAtPath:docs error:nil]) {
            if ([item.pathExtension.lowercaseString isEqualToString:@"ipa"]) {
                [fm removeItemAtPath:[docs stringByAppendingPathComponent:item] error:nil];
            }
        }
    });

    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];

    // 整页滚动
    self.pageScroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    // 顶部/底部间距全部由布局手动控制，关掉滚动视图的安全区自动叠加，
    // 否则内屏竖屏会把顶部安全区算两遍、标题上方空白翻倍
    self.pageScroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAutomatic; // 和其他页表格一致，系统管顶部内边距和贴边状态
    self.pageScroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.pageScroll.showsVerticalScrollIndicator = YES;
    [self.view addSubview:self.pageScroll];

    // 分组卡垫在所有内容下面（先加，z 序最底）：修改选项、注入插件、签名证书各一张，
    // 样式和证书/应用库/发现页的 InsetGrouped 卡片一致
    for (int i = 0; i < 3; i++) {
        UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
        card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        card.layer.cornerRadius = 22;
        [self.pageScroll addSubview:card];
        if (i == 0) self.modCard = card;
        else if (i == 1) self.pluginCard = card;
        else self.certCard = card;
    }
    NSMutableArray *seps = [NSMutableArray array];
    for (int i = 0; i < 13; i++) {
        UIView *sep = [[UIView alloc] initWithFrame:CGRectZero];
        sep.backgroundColor = [UIColor separatorColor];
        [self.pageScroll addSubview:sep];
        [seps addObject:sep];
    }
    self.modSeparators = seps;

    // 本应用版本号小字（放在语言行右侧，方便对照版本）
    self.versionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    NSString *appVer = [[NSBundle mainBundle] infoDictionary][@"CFBundleShortVersionString"];
    self.versionLabel.text = appVer ? [@"v" stringByAppendingString:appVer] : @"";
    self.versionLabel.font = [UIFont systemFontOfSize:12];
    self.versionLabel.textColor = [UIColor secondaryLabelColor];
    self.versionLabel.textAlignment = NSTextAlignmentRight;
    [self.pageScroll addSubview:self.versionLabel];

    // 关于区 GitHub 入口：沿用本页 InsetGrouped 分组卡与 52pt 行高，
    // 左侧标题、右侧仓库地址和系统 chevron，点击交给系统浏览器打开。
    self.githubCard = [[UIView alloc] initWithFrame:CGRectZero];
    self.githubCard.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.githubCard.layer.cornerRadius = 22;
    [self.pageScroll addSubview:self.githubCard];
    self.githubTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.githubTitleLabel.text = @"GitHub";
    self.githubTitleLabel.font = [UIFont systemFontOfSize:16];
    [self.githubCard addSubview:self.githubTitleLabel];
    self.githubDetailLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.githubDetailLabel.text = @"github.com/wudu88/IPA-tools";
    self.githubDetailLabel.font = [UIFont systemFontOfSize:14];
    self.githubDetailLabel.textColor = [UIColor secondaryLabelColor];
    self.githubDetailLabel.textAlignment = NSTextAlignmentRight;
    self.githubDetailLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.githubCard addSubview:self.githubDetailLabel];
    self.githubChevronView = [[UIImageView alloc] initWithImage:
        [UIImage systemImageNamed:@"chevron.right"
                withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13
                                                                                  weight:UIImageSymbolWeightSemibold]]];
    self.githubChevronView.tintColor = [UIColor tertiaryLabelColor];
    self.githubChevronView.contentMode = UIViewContentModeCenter;
    [self.githubCard addSubview:self.githubChevronView];
    self.githubButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.githubButton.accessibilityLabel = [self L:@"在浏览器打开 GitHub 仓库" en:@"Open the GitHub repository in browser"];
    [self.githubButton addTarget:self action:@selector(onOpenGitHub) forControlEvents:UIControlEventTouchUpInside];
    [self.githubCard addSubview:self.githubButton];

    self.langLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.langLabel.text = @"";
    self.langLabel.font = [UIFont systemFontOfSize:14];
    self.langLabel.textColor = [UIColor secondaryLabelColor];
    self.langLabel.textAlignment = NSTextAlignmentRight;
    [self.pageScroll addSubview:self.langLabel];

    self.langSeg = [[UISegmentedControl alloc] initWithItems:@[@"中文", @"English"]];
    self.langSeg.selectedSegmentIndex = self.english ? 1 : 0;
    [self.langSeg addTarget:self action:@selector(onLangChange) forControlEvents:UIControlEventValueChanged];
    [self.pageScroll addSubview:self.langSeg];

    // 顶部 IPA 卡片：仿「应用库」列表的行样式（图标 + 名称 + 信息）。未选 IPA 时是选择入口，
    // 显示原选择按钮的文件夹图标和「选择 IPA 文件」；选了之后显示应用图标、名称、ID、SDK、iPad 支持等
    self.ipaCard = [[UIView alloc] initWithFrame:CGRectZero];
    self.ipaCard.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.ipaCard.layer.cornerRadius = 22;
    [self.pageScroll addSubview:self.ipaCard];
    self.ipaCardIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.ipaCardIcon.layer.cornerRadius = 13;
    self.ipaCardIcon.layer.masksToBounds = YES;
    self.ipaCardIcon.contentMode = UIViewContentModeScaleAspectFill;
    [self.ipaCard addSubview:self.ipaCardIcon];
    self.ipaCardTitle = [[UILabel alloc] initWithFrame:CGRectZero];
    self.ipaCardTitle.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    self.ipaCardTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.ipaCard addSubview:self.ipaCardTitle];
    self.ipaCardDetail = [[UILabel alloc] initWithFrame:CGRectZero];
    self.ipaCardDetail.font = [UIFont systemFontOfSize:14];
    self.ipaCardDetail.textColor = [UIColor secondaryLabelColor];
    self.ipaCardDetail.numberOfLines = 0;
    [self.ipaCard addSubview:self.ipaCardDetail];
    self.ipaCardChange = [[UILabel alloc] initWithFrame:CGRectZero];
    self.ipaCardChange.font = [UIFont systemFontOfSize:13];
    self.ipaCardChange.textColor = [UIColor secondaryLabelColor];
    self.ipaCardChange.textAlignment = NSTextAlignmentRight;
    [self.ipaCard addSubview:self.ipaCardChange];
    self.ipaCardTap = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.ipaCardTap addTarget:self action:@selector(onPick) forControlEvents:UIControlEventTouchUpInside];
    [self.ipaCard addSubview:self.ipaCardTap];
    self.iconTapButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.iconTapButton addTarget:self action:@selector(onEditIcon) forControlEvents:UIControlEventTouchUpInside];
    [self.ipaCard addSubview:self.iconTapButton];
    self.iconEditButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.iconEditButton setImage:[UIImage systemImageNamed:@"pencil.circle.fill"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular]]
                         forState:UIControlStateNormal];
    self.iconEditButton.tintColor = [UIColor systemBlueColor];
    self.iconEditButton.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.iconEditButton.layer.cornerRadius = 11;
    [self.iconEditButton addTarget:self action:@selector(onEditIcon) forControlEvents:UIControlEventTouchUpInside];
    [self.ipaCard addSubview:self.iconEditButton];
    [self updateIPACard];

    // 修改项：一行一项，行尾原生开关
    self.sdkLabel = [self makeRowLabel:[self L:@"SDK版本" en:@"SDK Version"]];
    self.ipadLabel = [self makeRowLabel:[self L:@"iPad全屏" en:@"iPad Full Screen"]];
    self.shareLabel = [self makeRowLabel:[self L:@"文件共享" en:@"File Sharing"]];
    self.accessLabel = [self makeRowLabel:[self L:@"开启文件访问" en:@"File Access"]];
    self.hzLabel = [self makeRowLabel:@"ProMotion 120Hz"];
    self.gameLabel = [self makeRowLabel:[self L:@"游戏模式" en:@"Game Mode"]];
    self.watchLabel = [self makeRowLabel:[self L:@"移除 Watch App" en:@"Remove Watch App"]];
    self.schemeLabel = [self makeRowLabel:[self L:@"移除应用跳转" en:@"Remove URL Schemes"]];
    self.minosLabel = [self makeRowLabel:[self L:@"最低系统版本" en:@"Minimum OS"]];
    self.nameLabel = [self makeRowLabel:[self L:@"显示名称" en:@"Display Name"]];
    self.verLabel = [self makeRowLabel:[self L:@"版本号" en:@"Version"]];
    self.bidLabel = [self makeRowLabel:@"Bundle ID"];
    self.certBidLabel = [self makeRowLabel:[self L:@"使用证书 Bundle ID" en:@"Use Certificate Bundle ID"]];
    self.appearLabel = [self makeRowLabel:[self L:@"应用外观" en:@"Appearance"]];
    for (UILabel *l in @[self.sdkLabel, self.ipadLabel, self.shareLabel, self.accessLabel, self.hzLabel,
                         self.gameLabel, self.watchLabel, self.schemeLabel, self.minosLabel, self.nameLabel,
                         self.verLabel, self.bidLabel, self.certBidLabel, self.appearLabel]) {
        [self.pageScroll addSubview:l];
    }

    self.versionField = [[UITextField alloc] initWithFrame:CGRectZero];
    NSOperatingSystemVersion osv = [[NSProcessInfo processInfo] operatingSystemVersion];
    self.versionField.text = [NSString stringWithFormat:@"%ld.%ld.%ld",
        (long)osv.majorVersion, (long)osv.minorVersion, (long)osv.patchVersion];
    [self styleField:self.versionField];
    self.versionField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    self.versionField.font = [UIFont systemFontOfSize:16];
    [self.pageScroll addSubview:self.versionField];

    self.minosField = [self makeField];
    self.minosField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    self.nameField = [self makeField];
    self.nameField.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    self.verField = [self makeField];
    self.verField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    self.bidField = [self makeField];
    self.bidField.font = [UIFont systemFontOfSize:14];
    for (UITextField *f in @[self.minosField, self.nameField, self.verField, self.bidField]) {
        [f addTarget:self action:@selector(onFieldEdit:) forControlEvents:UIControlEventEditingChanged];
        [self.pageScroll addSubview:f];
    }

    self.appearSeg = [[UISegmentedControl alloc] initWithItems:@[
        [self L:@"浅色" en:@"Light"], [self L:@"深色" en:@"Dark"]]];
    self.appearSeg.selectedSegmentIndex = 0;
    [self.appearSeg addTarget:self action:@selector(onAppear) forControlEvents:UIControlEventValueChanged];
    [self.pageScroll addSubview:self.appearSeg];

    self.swSDK = [self makeSwitch:1];
    self.swIpad = [self makeSwitch:2];
    self.swShare = [self makeSwitch:10];
    self.swAccess = [self makeSwitch:11];
    self.swHz = [self makeSwitch:12];
    self.swGame = [self makeSwitch:13];
    self.swWatch = [self makeSwitch:14];
    self.swScheme = [self makeSwitch:15];
    self.swMinos = [self makeSwitch:20];
    self.swName = [self makeSwitch:21];
    self.swVer = [self makeSwitch:22];
    self.swBid = [self makeSwitch:23];
    self.swCertBid = [self makeSwitch:25];
    self.swAppear = [self makeSwitch:24];
    [self.swSDK setOn:YES animated:NO];
    [self.swIpad setOn:YES animated:NO];

    self.patchButton = [self makeButton:@"保存设置"
                                   icon:@"square.and.pencil"
                                  style:3
                                 action:@selector(onSaveSettings)];
    self.patchButton.enabled = NO;
    self.patchButton.hidden = YES; // 没选 IPA 前不显示（refreshModeUI 统一控制显隐）
    [self.view addSubview:self.patchButton]; // 悬浮在页面底部，不随内容滚动

    // 注入插件 / 签名证书：两个独立分组，各自一个灰字副标题 + 一张卡
    self.pluginLabel = [[UILabel alloc] init];
    self.pluginLabel.font = [UIFont systemFontOfSize:16]; // 分区头样式，和其他页的灰字信息行一致
    self.pluginLabel.textColor = [UIColor secondaryLabelColor];
    [self.pageScroll addSubview:self.pluginLabel];
    self.pluginChipsView = [[UIView alloc] init];
    [self.pageScroll addSubview:self.pluginChipsView];
    self.pluginPickButton = [self makePickButton:@selector(onPickPlugins)];
    [self.pageScroll addSubview:self.pluginPickButton];
    self.pluginClearButton = [self makePickButton:@selector(onClearPlugins)];
    [self.pageScroll addSubview:self.pluginClearButton];
    self.pluginSelectAllButton = [self makePickButton:@selector(onSelectAllPlugins)];
    [self.pageScroll addSubview:self.pluginSelectAllButton];
    self.pluginExportButton = [self makePickButton:@selector(onExportPlugins)];
    [self.pageScroll addSubview:self.pluginExportButton];

    self.certLabel = [[UILabel alloc] init];
    self.certLabel.font = [UIFont systemFontOfSize:16];
    self.certLabel.textColor = [UIColor secondaryLabelColor];
    [self.pageScroll addSubview:self.certLabel];
    self.certChipsView = [[UIView alloc] init];
    [self.pageScroll addSubview:self.certChipsView];
    self.certPickButton = [self makePickButton:@selector(onPickCerts)];
    [self.pageScroll addSubview:self.certPickButton];

    self.signRunButton = [self makeButton:@"开始签名"
                                     icon:@"signature"
                                    style:0
                                   action:@selector(onSignRun)];
    self.signRunButton.enabled = NO;
    self.signRunButton.hidden = YES;
    [self.view addSubview:self.signRunButton]; // 悬浮在页面底部，不随内容滚动

    self.modLabel = [[UILabel alloc] init];
    self.modLabel.font = [UIFont systemFontOfSize:16];
    self.modLabel.textColor = [UIColor secondaryLabelColor];
    [self.pageScroll addSubview:self.modLabel];
    self.logLabel = [[UILabel alloc] init];
    self.logLabel.font = [UIFont systemFontOfSize:16];
    self.logLabel.textColor = [UIColor secondaryLabelColor];
    [self.pageScroll addSubview:self.logLabel];
    // 日志框：固定高度，内容超出时框内滚动
    self.logView = [[UITextView alloc] initWithFrame:CGRectZero];
    self.logView.editable = NO;
    self.logView.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    self.logView.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.logView.layer.cornerRadius = 22;
    self.logView.textContainerInset = UIEdgeInsetsMake(12, 12, 12, 12);
    [self.pageScroll addSubview:self.logView];
    self.logClearButton = [self makeLogButton:@selector(onClearLog)];
    [self.pageScroll addSubview:self.logClearButton];
    self.logExportButton = [self makeLogButton:@selector(onExportLog)];
    [self.pageScroll addSubview:self.logExportButton];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(renderLog)
                                                 name:LogStoreDidChangeNotification object:nil];
    [self renderLog];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    self.spinner.hidesWhenStopped = YES;
    [self.view addSubview:self.spinner];
    [self applyPlaceholders];
    [self refreshModeUI];
}

- (UISwitch *)makeSwitch:(NSInteger)tag {
    UISwitch *s = [[UISwitch alloc] initWithFrame:CGRectZero];
    s.tag = tag;
    [s addTarget:self action:@selector(onSwitch:) forControlEvents:UIControlEventValueChanged];
    [self.pageScroll addSubview:s];
    return s;
}

- (UILabel *)makeRowLabel:(NSString *)text {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.text = text;
    l.font = [UIFont systemFontOfSize:16];
    return l;
}

- (void)styleField:(UITextField *)f {
    // 白卡上的输入框：tertiary 填充无描边，和系统分组样式一致
    f.borderStyle = UITextBorderStyleNone;
    f.backgroundColor = [UIColor tertiarySystemGroupedBackgroundColor];
    f.layer.cornerRadius = 10;
    f.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 1)];
    f.leftViewMode = UITextFieldViewModeAlways;
    f.rightView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 1)];
    f.rightViewMode = UITextFieldViewModeAlways;
}

- (UITextField *)makeField {
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectZero];
    [self styleField:f];
    f.font = [UIFont systemFontOfSize:15];
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.returnKeyType = UIReturnKeyDone;
    return f;
}

- (void)applyPlaceholders {
    NSString *ph = [self L:@"不修改" en:@"No change"];
    self.minosField.placeholder = ph;
    self.nameField.placeholder = ph;
    self.verField.placeholder = ph;
    self.bidField.placeholder = ph;
}

// style: 0 = filled 主按钮（蓝）, 1 = tinted 次按钮（浅蓝）, 2 = filled 绿色
- (UIButton *)makeButton:(NSString *)title icon:(NSString *)icon style:(int)style action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    [self styleButton:btn title:title icon:icon style:style];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIButton *)makePickButton:(SEL)action {
    // 系统液态玻璃胶囊钮（iOS 26+），老系统退回实底胶囊
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *cfg = GlassButtonConfiguration(NO);
    if (cfg) {
        cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        cfg.contentInsets = NSDirectionalEdgeInsetsMake(7, 8, 7, 8);
        b.configuration = cfg;
    } else {
        b.titleLabel.font = [UIFont systemFontOfSize:15];
        [b setTitleColor:[UIColor tertiaryLabelColor] forState:UIControlStateDisabled];
        b.backgroundColor = [UIColor tertiarySystemGroupedBackgroundColor];
        b.layer.cornerRadius = 17;
        b.layer.masksToBounds = YES;
    }
    b.titleLabel.numberOfLines = 1;
    b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.65;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

// 玻璃钮的标题走 configuration（setTitle 不可靠），统一在这里设并带上字号
- (void)setGlassTitle:(NSString *)title forButton:(UIButton *)b fontSize:(CGFloat)fs {
    if (b.configuration) {
        UIButtonConfiguration *cfg = [b.configuration copy];
        cfg.attributedTitle = [[NSAttributedString alloc] initWithString:title
            attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:fs]}];
        b.configuration = cfg;
    } else {
        [b setTitle:title forState:UIControlStateNormal];
    }
}


// 当前选中证书的 Bundle ID：描述文件 App ID 去掉团队 ID 前缀（和证书详情同一口径）。
// 多选证书时以第一张为准（修改页只有一个 Bundle ID 输入框）；通配（*）或读不到返回 nil。
- (NSString *)currentCertBundleId {
    NSArray *ids = [CertPickViewController selectedCertIds];
    if (ids.count == 0) return nil;
    NSDictionary *cert = [CertStore certWithId:ids.firstObject];
    NSString *appId = cert[@"profAppId"] ?: @"";
    NSRange dot = [appId rangeOfString:@"."];
    NSString *bid = (dot.location != NSNotFound) ? [appId substringFromIndex:dot.location + 1] : appId;
    if (bid.length == 0 || [bid containsString:@"*"]) return nil;
    return bid;
}

// 「使用证书 Bundle ID」开着时跟随当前选中证书同步输入框；
// 证书被换成通配/取消选择后选项不可用，自动关掉并恢复原包 ID（不留假状态）
- (void)syncCertBundleId {
    if (!self.swCertBid) return;
    NSString *bid = [self currentCertBundleId];
    BOOL usable = bid.length > 0;
    self.swCertBid.enabled = usable && !self.busy;
    self.certBidLabel.alpha = usable ? 1.0 : 0.4;
    if (!self.swCertBid.on) return;
    if (!usable) {
        [self.swCertBid setOn:NO animated:YES];
        self.bidField.text = self.infoBID ?: @"";
        [self.swBid setOn:NO animated:YES];
        [self log:[self L:@"当前证书是通配或未选择证书，「使用证书 Bundle ID」已关闭，Bundle ID 恢复原包值。"
                       en:@"Current certificate is wildcard or none selected; Use Certificate Bundle ID turned off and the original Bundle ID restored."]];
        return;
    }
    if (![[self trimmed:self.bidField] isEqualToString:bid]) {
        self.bidField.text = bid;
        [self log:[NSString stringWithFormat:[self L:@"Bundle ID 已跟随当前证书更新为 %@。" en:@"Bundle ID updated to current certificate's %@."], bid]];
    }
    [self.swBid setOn:[self fieldEdited:self.bidField] animated:YES];
}

// 刷新签名分区的文案与可选状态（已选列表在布局时按签名重建）
- (void)refreshSignSection {
    if (!self.pluginLabel) return;
    self.pluginLabel.text = [self L:@"注入插件" en:@"Plugins"];
    self.certLabel.text = [self L:@"签名证书" en:@"Certificates"];
    self.logLabel.text = [self L:@"日志" en:@"Log"];
    self.modLabel.text = [self L:@"参数修改" en:@"Modifications"];
    [self setGlassTitle:[self L:@"添加" en:@"Add"] forButton:self.pluginPickButton fontSize:15];
    [self setGlassTitle:[self L:@"删除" en:@"Delete"] forButton:self.pluginClearButton fontSize:15];
    [self setGlassTitle:self.pluginSelecting ? [self L:@"取消" en:@"Cancel"] : [self L:@"全选" en:@"All"]
              forButton:self.pluginSelectAllButton fontSize:15];
    [self setGlassTitle:[self L:@"导出" en:@"Export"] forButton:self.pluginExportButton fontSize:15];
    [self setGlassTitle:[self L:@"选择" en:@"Select"] forButton:self.certPickButton fontSize:15];
    [self styleButton:self.signRunButton title:[self L:@"开始签名" en:@"Start Signing"] icon:@"signature" style:0];
    // 选了 IPA 就能点：没选证书时点了会先弹选证书，选完自动续签（不再灰着）
    self.signRunButton.enabled = !self.busy && self.infoDict != nil;
    self.pluginPickButton.enabled = !self.busy && self.infoDict != nil && !self.pluginSelecting;
    self.pluginSelectAllButton.enabled = !self.busy && self.pluginEntries.count > 0;
    self.pluginClearButton.enabled = !self.busy && self.pluginSelecting && self.selectedPluginNames.count > 0;
    self.pluginExportButton.enabled = !self.busy && self.pluginEntries.count > 0;
    self.certPickButton.enabled = !self.busy;
    self.chipsSignature = nil; // 强制布局时重建已选列表
    [self syncCertBundleId]; // 证书选择变了就同步 Bundle ID / 置灰状态
    [self.view setNeedsLayout];
}

// 首页已选证书：一行一张小卡 —— 名称 + 基本信息行（类型 · 团队 ID · 剩余天数 · 本机/通用/其他设备标识），
// 右侧 × 可直接移除；信息口径和证书页、证书选择页保持一致。返回总高度
- (CGFloat)fillCertChips:(UIView *)container width:(CGFloat)w certs:(NSArray<NSDictionary *> *)certs
              emptyText:(NSString *)emptyText action:(SEL)action {
    for (UIView *v in [container.subviews copy]) [v removeFromSuperview];
    if (certs.count == 0) {
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 16, w, 22)];
        l.text = emptyText;
        l.textColor = [UIColor secondaryLabelColor];
        l.font = [UIFont systemFontOfSize:14];
        [container addSubview:l];
        return 54;
    }
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold];
    UIImage *xImg = [[UIImage systemImageNamed:@"xmark"] imageWithConfiguration:cfg];
    CGFloat y = 0;
    for (NSInteger i = 0; i < (NSInteger)certs.count; i++) {
        NSDictionary *c = certs[i];
        UIView *chip = [[UIView alloc] initWithFrame:CGRectMake(0, y, w, 54)];
        // 第一行：备注名 + 类型（类型跟在名字后面小字显示，给第二行腾地方，英文才不会超宽）
        NSString *typeText = [c[@"certType"] isEqualToString:@"enterprise"] ? [self L:@"企业" en:@"Enterprise"] : [self L:@"个人" en:@"Personal"];
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(0, 7, w - 46, 20)];
        name.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        name.lineBreakMode = NSLineBreakByTruncatingMiddle;
        NSMutableAttributedString *nameAttr =
            [[NSMutableAttributedString alloc] initWithString:([c[@"note"] length] ? c[@"note"] : (c[@"cn"] ?: @""))
                                                   attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightMedium]}];
        [nameAttr appendAttributedString:[[NSAttributedString alloc] initWithString:[@" · " stringByAppendingString:typeText]
                                                                         attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12],
                                                                                      NSForegroundColorAttributeName: [UIColor secondaryLabelColor]}]];
        name.attributedText = nameAttr;
        [chip addSubview:name];
        NSInteger days = [CertStore daysLeftForCert:c];
        NSString *daysText = days < 0 ? [self L:@"已过期" en:@"Expired"]
                                      : [NSString stringWithFormat:[self L:@"剩 %ld 天" en:@"%ld days left"], (long)days];
        UIColor *daysColor = days < 0 ? [UIColor systemRedColor]
                                      : (days <= 30 ? [UIColor systemOrangeColor] : [UIColor systemGreenColor]);
        // 基础段也显式带上字体和次要色，不能只靠 label 的 font/textColor 兜底
        NSMutableAttributedString *attr =
            [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"ID:%@ · ", c[@"team"] ?: @""]
                                                   attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12],
                                                                NSForegroundColorAttributeName: [UIColor secondaryLabelColor]}];
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:daysText attributes:@{
            NSForegroundColorAttributeName: daysColor,
            NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightBold]}]];
        NSString *scope = [CertStore scopeForCert:c];
        NSString *scopeText = nil;
        UIColor *scopeColor = nil;
        if ([scope isEqualToString:@"any"]) { scopeText = [self L:@"通用" en:@"Universal"]; scopeColor = [UIColor systemPurpleColor]; }
        else if ([scope isEqualToString:@"local"]) { scopeText = [self L:@"本机" en:@"This Device"]; scopeColor = [UIColor systemGreenColor]; }
        else if ([scope isEqualToString:@"other"]) { scopeText = [self L:@"其他设备" en:@"Other Device"]; scopeColor = [UIColor systemGrayColor]; }
        if (scopeText) {
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:@" · "]];
            [attr appendAttributedString:[[NSAttributedString alloc] initWithString:scopeText attributes:@{
                NSForegroundColorAttributeName: scopeColor,
                NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightBold]}]];
        }
        UILabel *info = [[UILabel alloc] initWithFrame:CGRectMake(0, 30, w - 46, 17)];
        info.font = [UIFont systemFontOfSize:12];
        info.textColor = [UIColor secondaryLabelColor];
        info.attributedText = attr; // 必须最后赋值：之后再改 font/textColor 会把整串颜色冲平
        [chip addSubview:info];
        UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
        x.frame = CGRectMake(w - 44, 0, 44, 54);
        [x setImage:xImg forState:UIControlStateNormal];
        x.tintColor = [UIColor secondaryLabelColor];
        x.tag = i;
        [x addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        [chip addSubview:x];
        if (i < (NSInteger)certs.count - 1) {
            UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(0, 53.5, w, 0.5)];
            sep.backgroundColor = [UIColor separatorColor];
            [chip addSubview:sep];
        }
        [container addSubview:chip];
        y += 54;
    }
    return y;
}

// 插件列表/已选证书变了（或宽度、语言变了）才重建，并算好高度给布局用
- (void)rebuildChipsIfNeeded:(CGFloat)w {
    NSMutableString *sig = [NSMutableString string];
    for (NSDictionary *e in self.pluginEntries) {
        [sig appendFormat:@"%@=%@%@;", e[@"name"], e[@"method"],
         (self.pluginSelecting && [self.selectedPluginNames containsObject:e[@"name"]]) ? @"*" : @""];
    }
    [sig appendFormat:@"sel:%d;", (int)self.pluginSelecting];
    NSArray *certIds = [CertPickViewController selectedCertIds];
    // 本机 UDID 变了（手动指定本机证书）范围标识会变，也要触发重建
    [sig appendFormat:@"|%@|%.0f|%d|%@|%@", [certIds componentsJoinedByString:@","], w,
     (int)self.english, self.infoDict ? @"1" : @"0", [CertStore thisDeviceUDID] ?: @""];
    if ([sig isEqualToString:self.chipsSignature]) return;
    self.chipsSignature = sig;
    self.pluginChipsH = [self fillPluginRows:self.pluginChipsView width:w];
    NSMutableArray *cCerts = [NSMutableArray array];
    NSArray *all = [CertStore allCerts];
    for (NSString *cid in certIds) {
        for (NSDictionary *c in all) {
            if ([c[@"id"] isEqualToString:cid]) {
                [cCerts addObject:c];
                break;
            }
        }
    }
    self.certChipsH = [self fillCertChips:self.certChipsView width:w certs:cCerts
                               emptyText:[self L:@"未选择证书" en:@"No certificates selected"]
                                  action:@selector(onRemoveCert:)];
}

// 当前 IPA 的插件列表：一行一个插件（全名 + 加载方式菜单 + 删除/恢复），长按可自由拖拽排序，返回总高度
- (CGFloat)fillPluginRows:(UIView *)container width:(CGFloat)w {
    for (UIView *v in [container.subviews copy]) [v removeFromSuperview];
    self.pluginTable = nil;
    if (self.pluginEntries.count == 0) {
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 16, w, 22)];
        l.text = [self L:@"未插入插件" en:@"No plugins"];
        l.textColor = [UIColor secondaryLabelColor];
        l.font = [UIFont systemFontOfSize:14];
        l.numberOfLines = 0;
        [container addSubview:l];
        return 54;
    }
    CGFloat tableH = self.pluginEntries.count * 54;
    UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, w, tableH) style:UITableViewStylePlain];
    t.dataSource = self;
    t.delegate = self;
    t.dragDelegate = self;
    t.dropDelegate = self;
    t.dragInteractionEnabled = !self.pluginSelecting;
    t.scrollEnabled = NO;
    t.backgroundColor = [UIColor clearColor];
    t.separatorStyle = UITableViewCellSeparatorStyleNone;
    t.rowHeight = 54;
    t.allowsSelection = self.pluginSelecting;
    self.pluginTable = t;
    [container addSubview:t];
    CGFloat h = tableH;
    // 待处理变更提示（删除/添加在签名时才真正生效）
    NSInteger delCount = 0, addCount = 0;
    NSMutableSet *keptIpaNames = [NSMutableSet set];
    for (NSDictionary *e in self.pluginEntries) {
        if ([e[@"origin"] isEqualToString:@"lib"]) addCount++;
        else [keptIpaNames addObject:e[@"name"]];
    }
    for (NSDictionary *o in self.origPlugins) {
        if (![keptIpaNames containsObject:o[@"name"]]) delCount++;
    }
    if (delCount + addCount > 0) {
        NSMutableArray *parts = [NSMutableArray array];
        if (delCount) [parts addObject:[NSString stringWithFormat:[self L:@"删除 %ld" en:@"remove %ld"], (long)delCount]];
        if (addCount) [parts addObject:[NSString stringWithFormat:[self L:@"添加 %ld" en:@"add %ld"], (long)addCount]];
        UILabel *pend = [[UILabel alloc] initWithFrame:CGRectMake(2, h + 6, w - 4, 18)];
        pend.text = [NSString stringWithFormat:[self L:@"待处理变更：%@，点「开始签名」生效。" en:@"Pending: %@. Applied when you tap Start Signing."],
                     [parts componentsJoinedByString:[self L:@"、" en:@", "]]];
        pend.textColor = [UIColor systemOrangeColor];
        pend.font = [UIFont systemFontOfSize:12.5];
        [container addSubview:pend];
        h += 28;
    }
    return h;
}

#pragma mark 插件列表（表格数据源 + 拖拽排序）

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.pluginEntries.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"pluginRow"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"pluginRow"];
    for (UIView *v in [cell.contentView.subviews copy]) [v removeFromSuperview];
    cell.backgroundColor = [UIColor clearColor];
    cell.contentView.backgroundColor = [UIColor clearColor];
    NSDictionary *e = self.pluginEntries[indexPath.row];
    BOOL isMain = [e[@"method"] isEqualToString:@"main"];
    BOOL isHost = [e[@"name"] caseInsensitiveCompare:@"LoadControl.dylib"] == NSOrderedSame;
    // 显示真实注入方式：默认通过主程序，只有选了通过 LoadControl（或原包自带本体
    // 且插件在 Frameworks）才显示通过 LoadControl
    BOOL selecting = self.pluginSelecting;
    BOOL picked = selecting && [self.selectedPluginNames containsObject:e[@"name"]];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:card];
    UILabel *name = [[UILabel alloc] init];
    name.translatesAutoresizingMaskIntoConstraints = NO;
    name.text = e[@"name"];
    name.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    name.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [card addSubview:name];
    // 加载方式：点开菜单二选一（LoadControl 本体固定走主程序）
    UIButton *m = [UIButton buttonWithType:UIButtonTypeSystem];
    m.translatesAutoresizingMaskIntoConstraints = NO;
    m.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    m.titleLabel.font = [UIFont systemFontOfSize:12];
    NSString *mt = isHost ? [self L:@"LoadControl 本体 · 通过主程序" en:@"LoadControl host · via main executable"]
                          : (isMain ? [self L:@"通过主程序" en:@"Via main executable"]
                                    : [self L:@"通过 LoadControl" en:@"Via LoadControl"]);
    [m setTitle:(isHost ? mt : [mt stringByAppendingString:@"  ▾"]) forState:UIControlStateNormal];
    // 颜色区分：通过主程序=黄色，通过 LoadControl=蓝色
    [m setTitleColor:((isMain || isHost) ? [UIColor systemOrangeColor] : [UIColor systemBlueColor])
            forState:UIControlStateNormal];
    if (isHost || selecting) {
        m.enabled = NO;
    } else {
        NSInteger rowIdx = indexPath.row;
        UIAction *aMain = [UIAction actionWithTitle:[self L:@"通过主程序" en:@"Via main executable"]
                                              image:nil identifier:nil
                                            handler:^(__kindof UIAction *a) { [self setPluginMethod:@"main" atIndex:rowIdx]; }];
        aMain.state = isMain ? UIMenuElementStateOn : UIMenuElementStateOff;
        UIAction *aLc = [UIAction actionWithTitle:[self L:@"通过 LoadControl" en:@"Via LoadControl"]
                                            image:nil identifier:nil
                                          handler:^(__kindof UIAction *a) { [self setPluginMethod:@"lc" atIndex:rowIdx]; }];
        aLc.state = isMain ? UIMenuElementStateOff : UIMenuElementStateOn;
        m.menu = [UIMenu menuWithTitle:@"" children:@[aMain, aLc]];
        m.showsMenuAsPrimaryAction = YES;
    }
    [card addSubview:m];
    if (!selecting) {
        UIImageSymbolConfiguration *gripCfg = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightRegular];
        UIImageView *grip = [[UIImageView alloc] initWithImage:
            [[UIImage systemImageNamed:@"line.3.horizontal"] imageWithConfiguration:gripCfg]];
        grip.translatesAutoresizingMaskIntoConstraints = NO;
        grip.tintColor = [UIColor tertiaryLabelColor];
        [card addSubview:grip];
        [NSLayoutConstraint activateConstraints:@[
            [grip.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
            [grip.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
            [grip.widthAnchor constraintEqualToConstant:22],
            [grip.heightAnchor constraintEqualToConstant:22],
        ]];
    }
    if (indexPath.row < (NSInteger)self.pluginEntries.count - 1) {
        UIView *sep = [[UIView alloc] init];
        sep.translatesAutoresizingMaskIntoConstraints = NO;
        sep.backgroundColor = [UIColor separatorColor];
        [card addSubview:sep];
        [NSLayoutConstraint activateConstraints:@[
            [sep.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
            [sep.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
            [sep.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-0.5],
            [sep.heightAnchor constraintEqualToConstant:0.5],
        ]];
    }
    // 多选模式：左侧原生选择圈，点整行切换选中
    UIImageView *check = nil;
    if (selecting) {
        UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightRegular];
        check = [[UIImageView alloc] initWithImage:
            [[UIImage systemImageNamed:(picked ? @"checkmark.circle.fill" : @"circle")] imageWithConfiguration:symCfg]];
        check.translatesAutoresizingMaskIntoConstraints = NO;
        check.tintColor = picked ? [UIColor systemBlueColor] : [UIColor tertiaryLabelColor];
        [card addSubview:check];
    }
    CGFloat textX = selecting ? 36 : 0;
    NSMutableArray *cons = [NSMutableArray arrayWithArray:@[
        [card.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor],
        [card.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor],
        [card.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
        [card.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor],
        [name.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:textX],
        [name.topAnchor constraintEqualToAnchor:card.topAnchor constant:7],
        [name.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-30],
        [m.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:textX],
        [m.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-7],
        [m.heightAnchor constraintEqualToConstant:17],
    ]];
    if (check) {
        [cons addObjectsFromArray:@[
            [check.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:0],
            [check.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
            [check.widthAnchor constraintEqualToConstant:26],
            [check.heightAnchor constraintEqualToConstant:26],
        ]];
    }
    [NSLayoutConstraint activateConstraints:cons];
    return cell;
}

// 多选模式点行切换选中
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (!self.pluginSelecting || self.busy) return;
    NSString *name = self.pluginEntries[indexPath.row][@"name"];
    if ([self.selectedPluginNames containsObject:name]) [self.selectedPluginNames removeObject:name];
    else [self.selectedPluginNames addObject:name];
    [self refreshSignSection];
}

// 左滑：删除 / 分享单个插件（多选模式下不出现）
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.pluginSelecting || self.busy) return nil;
    __weak typeof(self) ws = self;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:[self L:@"删除" en:@"Delete"]
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [ws deletePluginAtIndex:indexPath.row];
            done(YES);
        }];
    UIContextualAction *share = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:[self L:@"分享" en:@"Share"]
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [ws sharePluginAtIndex:indexPath.row fromView:v];
            done(YES);
        }];
    share.backgroundColor = [UIColor systemBlueColor];
    UISwipeActionsConfiguration *cfg = [UISwipeActionsConfiguration configurationWithActions:@[del, share]];
    cfg.performsFirstActionWithFullSwipe = NO;
    return cfg;
}

- (void)deletePluginAtIndex:(NSInteger)i {
    if (self.busy || i < 0 || i >= (NSInteger)self.pluginEntries.count) return;
    [self.pluginEntries removeObjectAtIndex:i];
    [self refreshSignSection];
}

// 分享单个插件文件本身
- (void)sharePluginAtIndex:(NSInteger)i fromView:(UIView *)srcView {
    if (i < 0 || i >= (NSInteger)self.pluginEntries.count) return;
    NSDictionary *e = self.pluginEntries[i];
    NSData *d = [self pluginDataForEntry:e];
    if (!d) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:[self L:@"分享失败" en:@"Share Failed"]
            message:[NSString stringWithFormat:[self L:@"找不到 %@ 的文件，重新选择 IPA 后再试。" en:@"Cannot find the file for %@. Select the IPA again, then retry."], e[@"name"]]
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:[self L:@"好" en:@"OK"] style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:e[@"name"]];
    [d writeToFile:path atomically:YES];
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    avc.popoverPresentationController.sourceView = srcView ?: self.view;
    avc.popoverPresentationController.sourceRect = srcView ? srcView.bounds : self.view.bounds;
    [self presentViewController:avc animated:YES completion:nil];
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath { return YES; }

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)fromIndexPath toIndexPath:(NSIndexPath *)toIndexPath {
    if (fromIndexPath.row == toIndexPath.row) return;
    NSMutableDictionary *e = self.pluginEntries[fromIndexPath.row];
    [self.pluginEntries removeObjectAtIndex:fromIndexPath.row];
    [self.pluginEntries insertObject:e atIndex:toIndexPath.row];
    self.chipsSignature = nil; // 顺序变了，拖拽结束后 refreshSignSection 触发重建
}

- (NSArray<UIDragItem *> *)tableView:(UITableView *)tableView itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)indexPath {
    NSString *name = self.pluginEntries[indexPath.row][@"name"];
    UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:[[NSItemProvider alloc] initWithObject:name]];
    item.localObject = name;
    return @[item];
}

- (void)tableView:(UITableView *)tableView dragSessionDidEnd:(id<UIDragSession>)session {
    [self refreshSignSection];
}

- (BOOL)tableView:(UITableView *)tableView canHandleDropSession:(id<UIDropSession>)session {
    return session.localDragSession != nil;
}

- (UITableViewDropProposal *)tableView:(UITableView *)tableView dropSessionDidUpdate:(id<UIDropSession>)session withDestinationIndexPath:(NSIndexPath *)destinationIndexPath {
    return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationMove
                                                           intent:UITableViewDropIntentInsertAtDestinationIndexPath];
}

- (void)tableView:(UITableView *)tableView performDropWithCoordinator:(id<UITableViewDropCoordinator>)coordinator {
    NSIndexPath *dest = coordinator.destinationIndexPath;
    if (!dest) dest = [NSIndexPath indexPathForRow:(NSInteger)self.pluginEntries.count - 1 inSection:0];
    for (id<UITableViewDropItem> item in coordinator.items) {
        [coordinator dropItem:item.dragItem toRowAtIndexPath:dest];
    }
}

- (void)setPluginMethod:(NSString *)method atIndex:(NSInteger)i {
    if (self.busy || i < 0 || i >= (NSInteger)self.pluginEntries.count) return;
    NSMutableDictionary *e = [self.pluginEntries[i] mutableCopy];
    if ([e[@"name"] caseInsensitiveCompare:@"LoadControl.dylib"] == NSOrderedSame) method = @"main";
    e[@"explicit"] = @YES; // 用户手动选过加载方式，签名时才按它挪位置/补本体
    e[@"method"] = method;
    self.pluginEntries[i] = e;
    [self refreshSignSection];
}


// 删除：多选模式下删掉选中的插件，删完退出多选（IPA 自带的删掉后签名时从包里移除）
- (void)onClearPlugins {
    if (self.busy || !self.pluginSelecting) return;
    NSMutableArray *keep = [NSMutableArray array];
    for (NSDictionary *e in self.pluginEntries) {
        if (![self.selectedPluginNames containsObject:e[@"name"]]) [keep addObject:e];
    }
    self.pluginEntries = keep;
    self.pluginSelecting = NO;
    self.selectedPluginNames = [NSMutableSet set];
    [self refreshSignSection];
}

// 添加页「清空」：当前列表全部移除
- (void)clearAllPlugins {
    if (self.busy) return;
    self.pluginEntries = [NSMutableArray array];
    self.pluginSelecting = NO;
    self.selectedPluginNames = [NSMutableSet set];
    [self refreshSignSection];
}

// 全选：进入多选并选中全部（下方列表点行可取消单个选择）；按钮变「取消」，点了退出多选并清空选择
- (void)onSelectAllPlugins {
    if (self.busy) return;
    if (self.pluginSelecting) {
        self.pluginSelecting = NO;
        self.selectedPluginNames = [NSMutableSet set];
    } else {
        self.pluginSelecting = YES;
        self.selectedPluginNames = [NSMutableSet set];
        for (NSDictionary *e in self.pluginEntries) [self.selectedPluginNames addObject:e[@"name"]];
    }
    [self refreshSignSection];
}

// 取一个插件的文件数据：库里的读插件库，IPA 自带的读解包目录，解包目录没了就从原 IPA 里抽
- (NSData *)pluginDataForEntry:(NSDictionary *)e {
    NSString *name = e[@"name"];
    NSString *libDir = [PluginPickViewController pluginsDir];
    NSData *d = nil;
    if ([e[@"origin"] isEqualToString:@"lib"]) {
        d = [NSData dataWithContentsOfFile:[libDir stringByAppendingPathComponent:name]];
    }
    if (!d && self.appDir) {
        d = [NSData dataWithContentsOfFile:[self.appDir stringByAppendingPathComponent:name]];
        if (!d) d = [NSData dataWithContentsOfFile:[[self.appDir stringByAppendingPathComponent:@"Frameworks"] stringByAppendingPathComponent:name]];
    }
    if (!d && self.inputCopyPath && self.exeRelPath) {
        NSString *appRel = [self.exeRelPath stringByDeletingLastPathComponent];
        struct zip_t *z = zip_open(self.inputCopyPath.UTF8String, 0, 'r');
        if (z) {
            for (NSString *rel in @[[appRel stringByAppendingPathComponent:name],
                                    [[appRel stringByAppendingPathComponent:@"Frameworks"] stringByAppendingPathComponent:name]]) {
                if (zip_entry_open(z, rel.UTF8String) == 0) {
                    void *buf = NULL;
                    ssize_t n = zip_entry_read(z, &buf, NULL);
                    if (n > 0 && buf) d = [NSData dataWithBytes:buf length:(NSUInteger)n];
                    if (buf) free(buf);
                    zip_entry_close(z);
                    if (d) break;
                }
            }
            zip_close(z);
        }
    }
    if (!d) d = [NSData dataWithContentsOfFile:[libDir stringByAppendingPathComponent:name]];
    return d;
}

// 导出：多选模式导选中的，否则导全部；打成 zip + meta.json（LCSign 导出格式，导入时能还原顺序和方法）
- (void)onExportPlugins {
    if (self.busy) return;
    NSMutableArray<NSDictionary *> *active = [NSMutableArray array];
    for (NSDictionary *e in self.pluginEntries) {
        if (self.pluginSelecting && self.selectedPluginNames.count > 0 &&
            ![self.selectedPluginNames containsObject:e[@"name"]]) continue;
        [active addObject:e];
    }
    if (active.count == 0) return;
    NSMutableDictionary<NSString *, NSData *> *datas = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    for (NSDictionary *e in active) {
        NSData *d = [self pluginDataForEntry:e];
        if (d) datas[e[@"name"]] = d; else [missing addObject:e[@"name"]];
    }
    if (missing.count > 0) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:[self L:@"导出失败" en:@"Export Failed"]
            message:[NSString stringWithFormat:[self L:@"找不到这些插件的文件：%@。重新选择 IPA 后再导出。" en:@"Cannot find the files for: %@. Select the IPA again, then export."],
                     [missing componentsJoinedByString:@"、"]]
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:[self L:@"好" en:@"OK"] style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    NSMutableArray *specs = [NSMutableArray array];
    NSInteger order = 0;
    for (NSDictionary *e in active) {
        BOOL lc = [e[@"method"] isEqualToString:@"lc"];
        [specs addObject:@{@"file": e[@"name"],
                           @"target": lc ? @"loadControl" : [NSNull null],
                           @"weak": @YES,
                           @"order": @(order++)}];
    }
    NSMutableDictionary *meta = [@{@"format": @"lcsign-plugin-export-v3", @"plugins": specs} mutableCopy];
    if (self.infoAppName) meta[@"app"] = @{@"name": self.infoAppName,
                                           @"bundleId": self.infoBID ?: @"",
                                           @"version": self.infoVer ?: @""};
    NSData *metaData = [NSJSONSerialization dataWithJSONObject:meta options:NSJSONWritingPrettyPrinted error:nil];
    NSString *base = self.infoAppName.length ? self.infoAppName : [self L:@"插件" en:@"Plugins"];
    base = [[base componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:"]] componentsJoinedByString:@"_"];
    NSString *zipPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"%@_%@.zip", base, [self L:@"插件" en:@"plugins"]]];
    [[NSFileManager defaultManager] removeItemAtPath:zipPath error:nil];
    struct zip_t *zip = zip_open(zipPath.UTF8String, 0, 'w');
    if (!zip) return;
    for (NSDictionary *e in active) {
        NSData *d = datas[e[@"name"]];
        zip_entry_open(zip, [e[@"name"] UTF8String]);
        zip_entry_write(zip, d.bytes, d.length);
        zip_entry_close(zip);
    }
    zip_entry_open(zip, "meta.json");
    zip_entry_write(zip, metaData.bytes, metaData.length);
    zip_entry_close(zip);
    zip_close(zip);
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:zipPath]] applicationActivities:nil];
    avc.popoverPresentationController.sourceView = self.pluginExportButton;
    avc.popoverPresentationController.sourceRect = self.pluginExportButton.bounds;
    [self presentViewController:avc animated:YES completion:nil];
}

// 添加页「全选」：把库里的插件全部加入当前列表（已在列表的不动）
- (void)selectAllPluginsNamed:(NSArray<NSString *> *)names {
    for (NSString *name in names) {
        BOOL found = NO;
        for (NSDictionary *e in self.pluginEntries) {
            if ([e[@"name"] isEqualToString:name]) { found = YES; break; }
        }
        if (!found) {
            [self.pluginEntries addObject:[@{@"name": name,
                                             @"method": [PluginPickViewController defaultMethodForName:name],
                                             @"origin": @"lib"} mutableCopy]];
        }
    }
    [self refreshSignSection];
}

// 添加页里点一行：已在列表 → 移出列表；不在 → 加入
- (void)togglePluginNamed:(NSString *)name {
    for (NSInteger i = 0; i < (NSInteger)self.pluginEntries.count; i++) {
        if (![self.pluginEntries[i][@"name"] isEqualToString:name]) continue;
        [self.pluginEntries removeObjectAtIndex:i];
        [self refreshSignSection];
        return;
    }
    [self.pluginEntries addObject:[@{@"name": name,
                                     @"method": [PluginPickViewController defaultMethodForName:name],
                                     @"origin": @"lib"} mutableCopy]];
    [self refreshSignSection];
}

// 导入带配置的压缩包后：按包内配置批量加入/更新（顺序按包内 order）
- (void)addPluginSpecs:(NSArray<NSDictionary *> *)specs {
    for (NSDictionary *spec in specs) {
        NSString *name = spec[@"name"];
        NSString *method = spec[@"method"] ?: [PluginPickViewController defaultMethodForName:name];
        if ([name caseInsensitiveCompare:@"LoadControl.dylib"] == NSOrderedSame) method = @"main";
        BOOL found = NO;
        for (NSInteger i = 0; i < (NSInteger)self.pluginEntries.count; i++) {
            if (![self.pluginEntries[i][@"name"] isEqualToString:name]) continue;
            NSMutableDictionary *m = [self.pluginEntries[i] mutableCopy];
            m[@"method"] = method;
            self.pluginEntries[i] = m;
            found = YES;
            break;
        }
        if (!found) {
            [self.pluginEntries addObject:[@{@"name": name, @"method": method,
                                             @"origin": @"lib"} mutableCopy]];
        }
    }
    [self refreshSignSection];
}

- (void)onRemoveCert:(UIButton *)sender {
    if (self.busy) return;
    NSMutableArray *sel = [[CertPickViewController selectedCertIds] mutableCopy];
    if (sender.tag >= 0 && sender.tag < (NSInteger)sel.count) [sel removeObjectAtIndex:sender.tag];
    [CertPickViewController setSelectedCertIds:sel];
    [self refreshSignSection];
}

- (void)styleButton:(UIButton *)btn title:(NSString *)title icon:(NSString *)icon style:(int)style {
    [self styleButton:btn title:title icon:icon style:style fontSize:17];
}

// 原生液态玻璃按钮配置（iOS 26+）：普通玻璃 / 突出玻璃。旧系统返回 nil，走下面的系统按钮样式
static UIButtonConfiguration *GlassButtonConfiguration(BOOL prominent) {
    SEL sel = NSSelectorFromString(prominent ? @"prominentGlassButtonConfiguration" : @"glassButtonConfiguration");
    if (![UIButtonConfiguration respondsToSelector:sel]) return nil;
    return ((UIButtonConfiguration *(*)(id, SEL))objc_msgSend)([UIButtonConfiguration class], sel);
}

- (void)styleButton:(UIButton *)btn title:(NSString *)title icon:(NSString *)icon style:(int)style fontSize:(CGFloat)fontSize {
    UIButtonConfiguration *cfg;
    if (style == 0) {
        // 开始签名：突出液态玻璃（蓝色调），探不到退回蓝色填充
        cfg = GlassButtonConfiguration(YES);
        if (cfg) {
            cfg.baseBackgroundColor = [UIColor systemBlueColor];
        } else {
            cfg = [UIButtonConfiguration filledButtonConfiguration];
            cfg.baseBackgroundColor = [UIColor systemBlueColor];
            cfg.baseForegroundColor = [UIColor whiteColor];
        }
    } else if (style == 2) {
        cfg = [UIButtonConfiguration filledButtonConfiguration];
        cfg.baseBackgroundColor = [UIColor systemGreenColor];
        cfg.baseForegroundColor = [UIColor whiteColor];
    } else if (style == 3) {
        // 保存设置：普通液态玻璃，和开始签名的突出玻璃同一材质；探不到退回系统灰色按钮
        cfg = GlassButtonConfiguration(NO) ?: [UIButtonConfiguration grayButtonConfiguration];
    } else {
        cfg = [UIButtonConfiguration tintedButtonConfiguration];
        cfg.baseBackgroundColor = [UIColor systemBlueColor];
        cfg.baseForegroundColor = [UIColor systemBlueColor];
    }
    cfg.title = title;
    cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule; // 胶囊形，和系统悬浮按钮一致
    if (icon) {
        cfg.image = [UIImage systemImageNamed:icon];
        cfg.imagePadding = 8;
    }
    cfg.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *attrs) {
        NSMutableDictionary *d = [attrs mutableCopy];
        d[NSFontAttributeName] = [UIFont boldSystemFontOfSize:fontSize];
        return d;
    };
    btn.configuration = cfg;
}

- (NSString *)L:(NSString *)zh en:(NSString *)en {
    return self.english ? en : zh;
}

// 顶部 IPA 卡片内容：未选 = 选择入口（文件夹图标 + 选择文字）；已选 = 图标/名称/ID/SDK/iPad 支持
- (void)updateIPACard {
    if (!self.infoDict) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:30 weight:UIImageSymbolWeightRegular];
        self.ipaCardIcon.image = [[UIImage systemImageNamed:@"folder"] imageWithConfiguration:cfg];
        self.ipaCardIcon.tintColor = [UIColor systemBlueColor];
        self.ipaCardTitle.text = [self L:@"选择 IPA 文件" en:@"Choose IPA File"];
        self.ipaCardDetail.text = [self L:@"选择IPA后开始处理/签名安装" en:@"Pick an IPA to modify, sign & install"];
        self.ipaCardChange.hidden = YES;
        self.iconEditButton.hidden = YES;
        self.iconTapButton.hidden = YES;
    } else {
        self.ipaCardIcon.image = self.customIconImage ?: self.ipaIconImage ?: [self placeholderIconWithName:self.infoAppName];
        self.iconEditButton.hidden = NO;
        self.iconTapButton.hidden = NO;
        self.ipaCardIcon.tintColor = nil;
        self.ipaCardTitle.text = self.infoAppName ?: @"";
        NSString *ipad = self.infoIpad ? [self L:@"iPhone + iPad" en:@"iPhone + iPad"] : [self L:@"仅 iPhone" en:@"iPhone only"];
        // 继续编辑带了原始 ID 时卡片显示原始 ID：包内 ID 是被证书改写过的，不是这个应用真正的 ID
        NSString *showBID = self.infoBID;
        if (self.sourceOrigBundleId.length && ![self.sourceOrigBundleId isEqualToString:self.infoBID]) showBID = self.sourceOrigBundleId;
        self.ipaCardDetail.text = [NSString stringWithFormat:@"%@\nv%@ · SDK %@ · %@ %@\n%@：%@",
            showBID ?: @"-",
            self.infoVer ?: @"-", self.infoSdk ?: @"-",
            [self L:@"最低 iOS" en:@"Min iOS"], self.infoMinos ?: @"-",
            [self L:@"iPad 支持" en:@"iPad support"], ipad];
        self.ipaCardChange.hidden = NO;
        self.ipaCardChange.text = [self L:@"更换 ›" en:@"Change ›"];
    }
    [self.view setNeedsLayout];
}

// 没有可用图标时的占位图：圆角底 + 应用名首字（与「应用库」列表一致）
- (UIImage *)placeholderIconWithName:(NSString *)name {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(56, 56)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *clip = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 56, 56) cornerRadius:13];
        [clip addClip];
        [[UIColor secondarySystemFillColor] setFill];
        UIRectFill(CGRectMake(0, 0, 56, 56));
        NSString *ch = name.length ? [name substringToIndex:1] : @"?";
        NSDictionary *attrs = @{NSFontAttributeName: [UIFont boldSystemFontOfSize:24],
                                NSForegroundColorAttributeName: [UIColor secondaryLabelColor]};
        CGSize sz = [ch sizeWithAttributes:attrs];
        [ch drawAtPoint:CGPointMake((56 - sz.width) / 2, (56 - sz.height) / 2) withAttributes:attrs];
    }];
}

- (void)applyLanguage {
    self.title = [self L:@"IPA工具" en:@"IPA Tools"];
    self.title = [self L:@"IPA工具" en:@"IPA Tools"];
    self.sdkLabel.text = [self L:@"SDK版本" en:@"SDK Version"];
    self.ipadLabel.text = [self L:@"iPad全屏" en:@"iPad Full Screen"];
    self.shareLabel.text = [self L:@"文件共享" en:@"File Sharing"];
    self.accessLabel.text = [self L:@"开启文件访问" en:@"File Access"];
    self.gameLabel.text = [self L:@"游戏模式" en:@"Game Mode"];
    self.watchLabel.text = [self L:@"移除 Watch App" en:@"Remove Watch App"];
    self.schemeLabel.text = [self L:@"移除应用跳转" en:@"Remove URL Schemes"];
    self.minosLabel.text = [self L:@"最低系统版本" en:@"Minimum OS"];
    self.nameLabel.text = [self L:@"显示名称" en:@"Display Name"];
    self.verLabel.text = [self L:@"版本号" en:@"Version"];
    self.certBidLabel.text = [self L:@"使用证书 Bundle ID" en:@"Use Certificate Bundle ID"];
    self.appearLabel.text = [self L:@"应用外观" en:@"Appearance"];
    self.githubButton.accessibilityLabel = [self L:@"在浏览器打开 GitHub 仓库" en:@"Open the GitHub repository in browser"];
    [self.appearSeg setTitle:[self L:@"浅色" en:@"Light"] forSegmentAtIndex:0];
    [self.appearSeg setTitle:[self L:@"深色" en:@"Dark"] forSegmentAtIndex:1];
    [self applyPlaceholders];
    NSArray<NSString *> *tabTitles = @[[self L:@"修改" en:@"Modify"], [self L:@"证书" en:@"Certificates"], [self L:@"应用库" en:@"Library"]];
    NSArray *vcs = self.tabBarController.viewControllers;
    for (NSUInteger i = 0; i < vcs.count && i < tabTitles.count; i++) {
        ((UIViewController *)vcs[i]).tabBarItem.title = tabTitles[i];
    }
    [self refreshModeUI];
    [self updateIPACard];
}

- (NSString *)trimmed:(UITextField *)f {
    return [f.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

// 这四个文本项在选入 IPA 后预填原包的现值（在原值上改，不用从零输入）；
// 内容和原值一样就不算改动 —— 开关、管线、成品后缀都按这个口径判断
- (NSString *)originalForField:(UITextField *)f {
    if (f == self.minosField) return self.infoMinos;
    if (f == self.nameField) return self.infoAppName;
    if (f == self.verField) return self.infoVer;
    if (f == self.bidField) return self.infoBID;
    return nil;
}

- (BOOL)fieldEdited:(UITextField *)f {
    NSString *t = [self trimmed:f];
    NSString *o = [self originalForField:f];
    return t.length > 0 && !(o.length > 0 && [t isEqualToString:o]);
}

- (BOOL)fieldsActive {
    return (self.swMinos.on && [self fieldEdited:self.minosField]) ||
           (self.swName.on && [self fieldEdited:self.nameField]) ||
           (self.swVer.on && [self fieldEdited:self.verField]) ||
           (self.swBid.on && [self fieldEdited:self.bidField]) ||
           self.swAppear.on;
}

- (BOOL)extraSelected {
    return self.swShare.on || self.swAccess.on || self.swHz.on || self.swGame.on ||
           self.swWatch.on || self.swScheme.on || [self fieldsActive] || self.customIconImage != nil;
}

- (BOOL)nonSDKSelected {
    return self.swIpad.on || [self extraSelected];
}

- (BOOL)anyOptionSelected {
    return self.swSDK.on || [self nonSDKSelected];
}

- (NSArray<UISwitch *> *)allSwitches {
    return @[self.swSDK, self.swIpad, self.swShare, self.swAccess, self.swHz, self.swGame,
             self.swWatch, self.swScheme, self.swMinos, self.swName, self.swVer, self.swBid, self.swCertBid, self.swAppear];
}

- (void)refreshModeUI {
    self.versionField.enabled = self.swSDK.on && !self.busy;
    self.versionField.alpha = self.swSDK.on ? 1.0 : 0.35;
    self.minosField.alpha = self.swMinos.on ? 1.0 : 0.4;
    self.nameField.alpha = self.swName.on ? 1.0 : 0.4;
    self.verField.alpha = self.swVer.on ? 1.0 : 0.4;
    self.bidField.alpha = (self.swBid.on || self.swCertBid.on) ? 1.0 : 0.4;
    self.appearSeg.enabled = self.swAppear.on && !self.busy;
    self.appearSeg.alpha = self.swAppear.on ? 1.0 : 0.4;
    for (UISwitch *s in [self allSwitches]) s.enabled = !self.busy;
    for (UITextField *f in @[self.minosField, self.nameField, self.verField, self.bidField]) f.enabled = !self.busy;
    [self styleButton:self.patchButton title:[self L:@"保存设置" en:@"Save Settings"] icon:@"square.and.pencil" style:3];
    [self refreshSignSection];
    // 选了 IPA 就能点：没开修改项时「保存设置」就是把原包登记进应用库，条件不满足时日志会说明
    self.patchButton.enabled = !self.busy && self.infoDict != nil;
    // 没选 IPA 时两个悬浮按钮直接不显示，选了才出现（原生玻璃样式的禁用灰态不够明显，干脆隐藏）
    self.patchButton.hidden = self.infoDict == nil;
    self.signRunButton.hidden = self.infoDict == nil;
    [self.view setNeedsLayout]; // 底部占位随悬浮按钮显隐调整
    [self.view setNeedsLayout];
}

- (void)onAppear { if (!self.busy) [self refreshModeUI]; }

// 悬浮按钮的实底：iOS 27 上配置按钮的填充是半透明玻璃质感，内容会透出来；
// 在按钮图层下垫一层同色不透明底，按钮就成实心的了（可用=蓝，不可用=灰，随启用状态同步）

// 「保存设置」：按当前设置处理 IPA，成品登记进「应用库」（未签名），然后弹选项（导出 / 签名安装）
- (void)onSaveSettings {
    if (self.busy) return;
    if (!self.infoDict) {
        [self log:[self L:@"先选择一个 IPA 文件。" en:@"Pick an IPA file first."]];
        return;
    }
    self.signAfterRun = NO;
    if (![self anyOptionSelected]) {
        // 没开任何修改项：处理结果就是原包本身，照样登记并弹选项
        [self finishSaveSettingsWithOutput:self.inputCopyPath
                                      name:[NSString stringWithFormat:@"%@.ipa", self.origBase ?: @"App"]];
        return;
    }
    self.saveAfterRun = YES;
    [self onRun];
}

// 保存设置收尾：登记成品（未签名）+ 日志 + 弹选项
- (void)finishSaveSettingsWithOutput:(NSString *)path name:(NSString *)name {
    if (!path) return;
    NSString *origHint = self.sourceOrigBundleId;
    if (self.swBid.on && [self fieldEdited:self.bidField]) origHint = nil;
    NSDictionary *meta = [SignedStore addProcessedFromPath:path sourceName:name origBundleId:origHint];
    if (meta) {
        [self log:[NSString stringWithFormat:[self L:@"已写入「应用库」：%@（未签名）" en:@"Saved to Library: %@ (unsigned)"], meta[@"fileName"]]];
    }
    [self showSaveSettingsOptionsForPath:path name:name];
}

- (void)showSaveSettingsOptionsForPath:(NSString *)path name:(NSString *)name {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:[self L:@"写入成功" en:@"Saved"]
                                                                      message:[self L:@"接下来怎么做？" en:@"What next?"]
                                                               preferredStyle:UIAlertControllerStyleActionSheet];
        [ac addAction:[UIAlertAction actionWithTitle:[self L:@"导出" en:@"Export"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self shareFileAtPath:path];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:[self L:@"签名安装" en:@"Sign & Install"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self signFlowWithPath:path name:name];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:[self L:@"取消" en:@"Cancel"] style:UIAlertActionStyleCancel handler:nil]];
        ac.popoverPresentationController.sourceView = self.patchButton;
        ac.popoverPresentationController.sourceRect = self.patchButton.bounds;
        [self presentViewController:ac animated:YES completion:nil];
    });
}

// 签名入口（开始签名 / 保存设置的「签名安装」共用）：没选证书就先弹选证书，选完自动续签
- (void)signFlowWithPath:(NSString *)path name:(NSString *)name {
    if (!path) return;
    if ([CertPickViewController selectedCertIds].count == 0) {
        self.pendingSignPath = path;
        self.pendingSignName = name;
        [self log:[self L:@"还没选证书：先选证书，选好后会自动继续签名。" en:@"No certificate selected yet. Pick one and signing will continue automatically."]];
        [self onPickCerts];
        return;
    }
    [self startSigningWithPath:path sourceName:name];
}

// 选证书浮层关掉后：有待签的就续上
- (void)continuePendingSignIfNeeded {
    if (!self.pendingSignPath) return;
    NSString *p = self.pendingSignPath;
    NSString *n = self.pendingSignName;
    self.pendingSignPath = nil;
    self.pendingSignName = nil;
    if ([CertPickViewController selectedCertIds].count == 0) {
        [self log:[self L:@"没有选证书，已取消签名。" en:@"No certificate selected; signing cancelled."]];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self startSigningWithPath:p sourceName:n];
    });
}

- (void)onSwitch:(UISwitch *)sender {
    if (self.busy) return;
    if (sender == self.swCertBid) {
        if (sender.on) {
            NSString *bid = [self currentCertBundleId];
            if (!bid) { // 通配/未选时本应置灰，兜底不留假开状态
                [sender setOn:NO animated:YES];
                [self refreshModeUI];
                return;
            }
            self.bidField.text = bid;
            [self.swBid setOn:[self fieldEdited:self.bidField] animated:YES];
            NSArray *ids = [CertPickViewController selectedCertIds];
            [self log:[NSString stringWithFormat:[self L:@"Bundle ID 已设为当前证书的 %@%@" en:@"Bundle ID set to current certificate's %@%@"],
                        bid, ids.count > 1 ? [self L:@"（已选多张证书，以第一张为准；切换证书会自动同步）"
                                                       en:@" (multiple certificates selected; following the first; switching certificates updates it)"] : @""]];
        } else {
            self.bidField.text = self.infoBID ?: @"";
            [self.swBid setOn:NO animated:YES];
        }
        [self refreshModeUI];
        return;
    }
    if (sender == self.swBid && !sender.on && self.swCertBid.on) {
        [self.swCertBid setOn:NO animated:YES]; // 手动关掉改 ID，证书跟随一并关，不留假状态
    }
    UITextField *f = nil;
    switch (sender.tag) {
        case 20: f = self.minosField; break;
        case 21: f = self.nameField; break;
        case 22: f = self.verField; break;
        case 23: f = self.bidField; break;
        default: break;
    }
    if (f && sender.on && [self trimmed:f].length == 0) {
        [f becomeFirstResponder];
    }
    [self refreshModeUI];
}

- (void)onFieldEdit:(UITextField *)sender {
    UISwitch *s = nil;
    if (sender == self.minosField) s = self.swMinos;
    else if (sender == self.nameField) s = self.swName;
    else if (sender == self.verField) s = self.swVer;
    else if (sender == self.bidField) s = self.swBid;
    if (sender == self.bidField && self.swCertBid.on &&
        ![[self trimmed:sender] isEqualToString:[self currentCertBundleId] ?: @""]) {
        [self.swCertBid setOn:NO animated:YES]; // 手改成别的值就不再跟随证书
    }
    if (s) {
        BOOL on = [self fieldEdited:sender]; // 有内容且和原值不同才自动开；改回原值自动关
        if (s.on != on) [s setOn:on animated:YES];
    }
    if (!self.busy) [self refreshModeUI];
}

- (void)onLangChange {
    self.english = (self.langSeg.selectedSegmentIndex == 1);
    [[NSUserDefaults standardUserDefaults] setBool:self.english forKey:@"useEnglish"];
    [self applyLanguage];
    [self log:[self L:@"已切换到中文。" en:@"Switched to English."]];
}

- (void)onOpenGitHub {
    NSURL *url = [NSURL URLWithString:@"https://github.com/wudu88/IPA-tools"];
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

- (void)layoutRowLabel:(UILabel *)label switch:(UISwitch *)sw y:(CGFloat)y width:(CGFloat)cw {
    label.frame = CGRectMake(0, y + 14, cw - 63, 24);
    [self placeSwitch:sw rightEdge:cw y:y rowH:52];
}

// 开关按系统给的实际尺寸右对齐：新系统开关比老的 51pt 宽，
// 写死宽度会让它从原点往右溢出、和卡片右边缘对不齐
- (void)placeSwitch:(UISwitch *)sw rightEdge:(CGFloat)right y:(CGFloat)y rowH:(CGFloat)rowH {
    [sw sizeToFit];
    CGFloat swW = sw.bounds.size.width, swH = sw.bounds.size.height;
    sw.frame = CGRectMake(right - swW, y + (rowH - swH) / 2, swW, swH);
}

- (void)layoutFieldRowLabel:(UILabel *)label field:(UITextField *)field switch:(UISwitch *)sw y:(CGFloat)y width:(CGFloat)cw {
    label.frame = CGRectMake(0, y + 14, 100, 24);
    [sw sizeToFit];
    field.frame = CGRectMake(106, y + 6, cw - 106 - (sw.bounds.size.width + 12), 40);
    [self placeSwitch:sw rightEdge:cw y:y rowH:52];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat margin = 20; // 和系统 InsetGrouped 卡片的两侧留白一致（对照设置页截图量过）
    CGFloat w = self.view.bounds.size.width;
    self.pageScroll.frame = self.view.bounds;

    // 右侧让位：外屏的竖排状态栏/竖排 TabBar 占右侧一条。
    // 取安全区右距与竖排 TabBar 实际占宽两者中的大者，普通形态下都为 0、不影响原布局。
    UIEdgeInsets sa = self.view.safeAreaInsets;
    CGFloat rightReserve = sa.right;
    UITabBar *tb = self.tabBarController.tabBar;
    if (tb && !tb.hidden && tb.frame.size.height > tb.frame.size.width && tb.frame.size.width > 0) {
        CGFloat r = w - CGRectGetMinX(tb.frame) + 8;
        if (r > rightReserve) rightReserve = r;
    }
    // 视觉微调：让位收回 20pt。对照系统设置页截图量过：系统卡片右边缘比我们原来再靠右约 12pt，
    // 收回后卡片两侧留白和系统一致，仍与竖排栏保持距离（内屏无竖排栏时 rightReserve 本就是 0，不受影响）
    rightReserve = MAX(0, rightReserve - 20);
    CGFloat usable = w - sa.left - rightReserve;
    CGFloat contentW = usable - 2 * margin; // 不设宽度上限，和其他页表格同宽（内屏宽屏时不再居中收窄）
    CGFloat x = sa.left + (usable - contentW) / 2;

    CGFloat y = 12;
    self.langLabel.frame = CGRectMake(x, y + 2, contentW - 168, 28); // 文字贴靠开关左侧
    self.langSeg.frame = CGRectMake(x + contentW - 160, y, 160, 32);
    y += 32 + 14;
    // IPA 卡片：未选时矮一些（图标+两行），选了之后三行信息
    CGFloat cardH = self.infoDict ? 112 : 84;
    self.ipaCard.frame = CGRectMake(x, y, contentW, cardH);
    self.ipaCardIcon.frame = CGRectMake(14, (cardH - 56) / 2, 56, 56);
    self.ipaCardTitle.frame = CGRectMake(84, 13, contentW - 84 - 64, 22);
    self.ipaCardDetail.frame = CGRectMake(84, 37, contentW - 84 - 14, cardH - 37 - 8);
    self.ipaCardChange.frame = CGRectMake(contentW - 70, 13, 56, 20);
    self.ipaCardTap.frame = self.ipaCard.bounds;
    self.iconEditButton.frame = CGRectMake(14 + 56 - 20, (cardH - 56) / 2 + 56 - 20, 22, 22);
    self.iconTapButton.frame = self.ipaCardIcon.frame;
    y += cardH + 20;
    self.modLabel.frame = CGRectMake(x + 4, y + 5, 160, 24);
    y += 34 + 8;

    // 修改选项整组垫一张分组卡（和其他页的 InsetGrouped 卡片同款），行内容左右各内缩 16
    CGFloat modY0 = y;
    self.modCard.frame = CGRectMake(x, modY0, contentW, 14 * 52);
    CGFloat hair = 1.0 / [UIScreen mainScreen].scale;
    for (NSUInteger i = 0; i < self.modSeparators.count; i++) {
        self.modSeparators[i].frame = CGRectMake(x + 16, modY0 + (i + 1) * 52 - hair, contentW - 32, hair);
    }
    // 以下控件在滚动内容里，横坐标以内容区左边缘为 0
    CGFloat cx = x + 16;
    CGFloat cw = contentW - 32;
    // 字段行放最上面：显示名称 / Bundle ID / 版本号 / 最低系统版本
    NSArray<UILabel *> *fLabels = @[self.nameLabel, self.bidLabel, self.verLabel, self.minosLabel];
    NSArray<UITextField *> *fields = @[self.nameField, self.bidField, self.verField, self.minosField];
    NSArray<UISwitch *> *fSwitches = @[self.swName, self.swBid, self.swVer, self.swMinos];
    for (NSUInteger i = 0; i < fLabels.count; i++) {
        [self layoutFieldRowLabel:fLabels[i] field:fields[i] switch:fSwitches[i] y:y width:cw];
        fLabels[i].frame = CGRectOffset(fLabels[i].frame, cx, 0);
        fields[i].frame = CGRectOffset(fields[i].frame, cx, 0);
        fSwitches[i].frame = CGRectOffset(fSwitches[i].frame, cx, 0);
        y += 52;
        if (i == 1) { // Bundle ID 行下面：「使用证书 Bundle ID」选项行
            [self layoutRowLabel:self.certBidLabel switch:self.swCertBid y:y width:cw];
            self.certBidLabel.frame = CGRectOffset(self.certBidLabel.frame, cx, 0);
            self.swCertBid.frame = CGRectOffset(self.swCertBid.frame, cx, 0);
            y += 52;
        }
    }
    // SDK 行：标签 + 版本输入框 + 开关
    self.sdkLabel.frame = CGRectMake(cx, y + 14, 100, 24);
    [self.swSDK sizeToFit];
    self.versionField.frame = CGRectMake(cx + 106, y + 6, cw - 106 - (self.swSDK.bounds.size.width + 12), 40);
    [self placeSwitch:self.swSDK rightEdge:cx + cw y:y rowH:52];
    y += 52;
    [self layoutRowLabel:self.ipadLabel switch:self.swIpad y:y width:cw];
    self.ipadLabel.frame = CGRectOffset(self.ipadLabel.frame, cx, 0);
    self.swIpad.frame = CGRectOffset(self.swIpad.frame, cx, 0);
    y += 52;
    NSArray<UILabel *> *tLabels = @[self.shareLabel, self.accessLabel, self.hzLabel, self.gameLabel, self.watchLabel, self.schemeLabel];
    NSArray<UISwitch *> *tSwitches = @[self.swShare, self.swAccess, self.swHz, self.swGame, self.swWatch, self.swScheme];
    for (NSUInteger i = 0; i < tLabels.count; i++) {
        [self layoutRowLabel:tLabels[i] switch:tSwitches[i] y:y width:cw];
        tLabels[i].frame = CGRectOffset(tLabels[i].frame, cx, 0);
        tSwitches[i].frame = CGRectOffset(tSwitches[i].frame, cx, 0);
        y += 52;
    }
    // 外观行：标签 + 浅色/深色分段 + 开关
    self.appearLabel.frame = CGRectMake(cx, y + 14, 100, 24);
    [self.swAppear sizeToFit];
    self.appearSeg.frame = CGRectMake(cx + 106, y + 10, cw - 106 - (self.swAppear.bounds.size.width + 12), 32);
    [self placeSwitch:self.swAppear rightEdge:cx + cw y:y rowH:52];
    y += 52 + 20;

    // 注入插件 / 签名证书：各自独立副标题行（标题左、操作按钮右）+ 一张分组卡
    [self rebuildChipsIfNeeded:contentW - 32];
    self.pluginLabel.frame = CGRectMake(x + 4, y + 5, 90, 24);
    CGFloat pbW = 58, pbGap = 6;
    CGFloat pbX = x + contentW - pbW;
    self.pluginPickButton.frame = CGRectMake(pbX, y, pbW, 34);
    self.pluginClearButton.frame = CGRectMake(pbX - (pbW + pbGap), y, pbW, 34);
    self.pluginExportButton.frame = CGRectMake(pbX - 2 * (pbW + pbGap), y, pbW, 34);
    self.pluginSelectAllButton.frame = CGRectMake(pbX - 3 * (pbW + pbGap), y, pbW, 34);
    y += 34 + 8;
    CGFloat pluginY0 = y;
    self.pluginChipsView.frame = CGRectMake(x + 16, y, contentW - 32, self.pluginChipsH);
    y += self.pluginChipsH;
    self.pluginCard.frame = CGRectMake(x, pluginY0, contentW, y - pluginY0);
    y += 20;
    self.certLabel.frame = CGRectMake(x + 4, y + 5, 120, 24);
    self.certPickButton.frame = CGRectMake(x + contentW - 64, y, 64, 34);
    y += 34 + 8;
    CGFloat certY0 = y;
    self.certChipsView.frame = CGRectMake(x + 16, y, contentW - 32, self.certChipsH);
    y += self.certChipsH;
    self.certCard.frame = CGRectMake(x, certY0, contentW, y - certY0);
    y += 18;
    self.logLabel.frame = CGRectMake(x + 4, y + 5, 120, 24);
    self.logExportButton.frame = CGRectMake(x + contentW - 64, y, 64, 34);
    self.logClearButton.frame = CGRectMake(x + contentW - 64 - 8 - 64, y, 64, 34);
    y += 34 + 8;
    self.logView.frame = CGRectMake(x, y, contentW, 240);
    // 内容底部留出悬浮按钮的高度，让日志滚到底时不被按钮挡住
    y += 240 + 8;
    self.versionLabel.frame = CGRectMake(x, y, contentW, 18);
    y += 18 + 8;
    self.githubCard.frame = CGRectMake(x, y, contentW, 52);
    self.githubTitleLabel.frame = CGRectMake(16, 14, 72, 24);
    self.githubDetailLabel.frame = CGRectMake(96, 15, MAX(0, contentW - 96 - 36), 22);
    self.githubChevronView.frame = CGRectMake(contentW - 32, 16, 20, 20);
    self.githubButton.frame = self.githubCard.bounds;
    y += 52 + (self.infoDict ? 52 + 12 + sa.bottom : 16); // 悬浮按钮在时才留它的高度，没选 IPA 不占位
    self.pageScroll.contentSize = CGSizeMake(w, y);
    // 悬浮在屏幕底部的两个操作按钮：左「保存设置」右「开始签名」，独立悬浮、不随内容滚动，
    // 内容从按钮间隙和两侧滚过去，一眼能看出页面下面还有东西。
    // 两侧各内缩 26，比下面的卡片窄一圈，边缘不对齐才有悬浮感
    CGFloat btnGap = 12;
    CGFloat btnInset = 26;
    CGFloat btnAreaW = contentW - btnInset * 2;
    CGFloat leftW = (btnAreaW - btnGap) * 0.5;
    CGFloat barY = self.view.bounds.size.height - sa.bottom - 52 - 10;
    self.patchButton.frame = CGRectMake(x + btnInset, barY, leftW, 52);
    self.signRunButton.frame = CGRectMake(x + btnInset + leftW + btnGap, barY, btnAreaW - leftW - btnGap, 52);
    self.spinner.center = self.view.center;
}

- (void)log:(NSString *)msg {
    [LogStore append:msg];
}

// 导入失败统一弹窗（4.9.44）：失败原因只写日志时看起来像分享/选择没反应，
// 必须弹窗说清真实原因，日志照旧保留。msg 由调用方按当前语言拼好。
- (void)showImportFailure:(NSString *)msg {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *ac = [UIAlertController
            alertControllerWithTitle:[self L:@"导入失败" en:@"Import Failed"]
            message:msg preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:[self L:@"好" en:@"OK"]
            style:UIAlertActionStyleDefault handler:nil]];
        UIViewController *host = self;
        while (host.presentedViewController) host = host.presentedViewController;
        [host presentViewController:ac animated:YES completion:nil];
    });
}

- (UIButton *)makeLogButton:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *cfg = GlassButtonConfiguration(NO);
    if (cfg) {
        cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        cfg.contentInsets = NSDirectionalEdgeInsetsMake(5, 10, 5, 10);
        b.configuration = cfg;
    } else {
        b.titleLabel.font = [UIFont systemFontOfSize:13];
        [b setTitleColor:[UIColor tertiaryLabelColor] forState:UIControlStateDisabled];
        b.backgroundColor = [[UIColor tertiarySystemGroupedBackgroundColor] colorWithAlphaComponent:0.75];
        b.layer.cornerRadius = 14;
        b.layer.masksToBounds = YES;
    }
    b.titleLabel.numberOfLines = 1;
    b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.65;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)renderLog {
    if (!self.logView) return;
    [self setGlassTitle:[self L:@"清屏" en:@"Clear"] forButton:self.logClearButton fontSize:13];
    [self setGlassTitle:[self L:@"导出" en:@"Export"] forButton:self.logExportButton fontSize:13];
    BOOL has = [LogStore lineCount] > 0;
    self.logClearButton.enabled = has;
    self.logExportButton.enabled = has;
    self.logView.text = [LogStore fullText];
    NSRange bottom = NSMakeRange(self.logView.text.length, 0);
    [self.logView scrollRangeToVisible:bottom];
}

- (void)onClearLog {
    [LogStore clear];
}

// 导出日志文件（带版本/系统信息头），走系统分享，发给 Muse 分析用
- (void)onExportLog {
    if ([LogStore lineCount] == 0) return;
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    NSString *header = [NSString stringWithFormat:@"IPA工具 %@ (%@) · iOS %@ · %@\n\n",
                        info[@"CFBundleShortVersionString"], info[@"CFBundleVersion"],
                        [UIDevice currentDevice].systemVersion, [fmt stringFromDate:[NSDate date]]];
    NSString *text = [header stringByAppendingString:[LogStore fullText]];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [self L:@"IPA工具日志.txt" en:@"IPA-Tools-log.txt"]];
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    avc.popoverPresentationController.sourceView = self.logExportButton;
    avc.popoverPresentationController.sourceRect = self.logExportButton.bounds;
    [self presentViewController:avc animated:YES completion:nil];
}

- (void)setBusy:(BOOL)busy {
    _busy = busy;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (busy) [self.spinner startAnimating]; else [self.spinner stopAnimating];
        self.ipaCardTap.enabled = !busy;
        [self refreshModeUI];
    });
}


#pragma mark 图标编辑

- (NSString *)iconLibraryDir {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [docs stringByAppendingPathComponent:@"IconLibrary"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (void)setCustomIcon:(UIImage *)img saveToLibrary:(BOOL)save {
    // 裁成正方形，避免拉伸
    if (img) {
        CGFloat side = MIN(img.size.width, img.size.height);
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
        img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [img drawInRect:CGRectMake((side - img.size.width) / 2, (side - img.size.height) / 2,
                                       img.size.width, img.size.height)];
        }];
        if (save) {
            NSData *png = UIImagePNGRepresentation(img);
            NSString *name = [NSString stringWithFormat:@"icon_%lu.png", (unsigned long)png.length];
            [png writeToFile:[[self iconLibraryDir] stringByAppendingPathComponent:name] atomically:YES];
        }
    }
    self.customIconImage = img;
    [self updateIPACard];
    [self refreshModeUI];
    [self log:img ? [self L:@"已选择新图标，处理/签名时替换。" en:@"New icon selected; it will replace the app icon when processing/signing."]
                  : [self L:@"图标已还原为默认。" en:@"Icon restored to default."]];
}

- (void)onEditIcon {
    if (!self.infoDict || self.busy) return;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:[self L:@"更换图标" en:@"Change Icon"]
                                                                message:nil
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    [ac addAction:[UIAlertAction actionWithTitle:[self L:@"从应用库获取" en:@"From Library"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [ws pickIconFromLibrary];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:[self L:@"从图库选择" en:@"From Photos"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIImagePickerController *p = [[UIImagePickerController alloc] init];
        p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        p.delegate = ws;
        [ws presentViewController:p animated:YES completion:nil];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:[self L:@"从文件选择" en:@"From Files"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        ViewController *ss = ws;
        if (!ss) return;
        ss.pickingIconFile = YES;
        UIDocumentPickerViewController *picker =
            [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.image"]
                                                                    inMode:UIDocumentPickerModeImport];
        picker.delegate = ss;
        picker.allowsMultipleSelection = NO;
        [ss presentViewController:picker animated:YES completion:nil];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:[self L:@"还原到默认" en:@"Restore Default"] style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [ws setCustomIcon:nil saveToLibrary:NO];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:[self L:@"取消" en:@"Cancel"] style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.iconEditButton;
    ac.popoverPresentationController.sourceRect = self.iconEditButton.bounds;
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *img = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (img) [self setCustomIcon:img saveToLibrary:YES];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

// 从应用库获取：应用库里各应用提取保存的图标 + 以前选过保存的图标，网格选取
- (void)pickIconFromLibrary {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSDictionary *m in [SignedStore allSigned]) {
        NSString *path = [SignedStore iconPathForSigned:m];
        NSString *key = m[@"bundleId"] ?: m[@"appName"] ?: path;
        if (!path || [seen containsObject:key]) continue;
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) continue;
        [seen addObject:key];
        [items addObject:@{@"name": m[@"appName"] ?: @"", @"path": path}];
    }
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self iconLibraryDir] error:nil]) {
        if ([f.pathExtension.lowercaseString isEqualToString:@"png"])
            [items addObject:@{@"name": [self L:@"已保存图标" en:@"Saved icon"],
                               @"path": [[self iconLibraryDir] stringByAppendingPathComponent:f]}];
    }
    if (!items.count) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:[self L:@"应用库里还没有可用图标" en:@"No icons in the library yet"]
            message:[self L:@"先在应用库里存几个应用，或从图库/文件选一张，选过的图标会自动保存到这里。" en:@"Save some apps to the library first, or pick from Photos/Files — picked icons are saved here automatically."]
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:[self L:@"好" en:@"OK"] style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    UIViewController *vc = [[UIViewController alloc] init];
    vc.title = [self L:@"从应用库获取图标" en:@"Icon from Library"];
    vc.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:vc.view.bounds];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:scroll];
    CGFloat W = self.view.bounds.size.width;
    NSInteger cols = MAX(3, (NSInteger)(W / 96));
    CGFloat cell = W / cols;
    __weak typeof(self) ws = self;
    for (NSUInteger i = 0; i < items.count; i++) {
        CGFloat cx = (i % cols) * cell, cy = (i / cols) * (cell + 22) + 16;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(cx + (cell - 64) / 2, cy, 64, 64);
        UIImage *img = [UIImage imageWithContentsOfFile:items[i][@"path"]];
        [b setImage:img forState:UIControlStateNormal];
        b.imageView.contentMode = UIViewContentModeScaleAspectFill;
        b.layer.cornerRadius = 14;
        b.clipsToBounds = YES;
        NSString *path = items[i][@"path"];
        [b addAction:[UIAction actionWithHandler:^(UIAction *a) {
            UIImage *picked = [UIImage imageWithContentsOfFile:path];
            [vc dismissViewControllerAnimated:YES completion:nil];
            if (picked) [ws setCustomIcon:picked saveToLibrary:NO];
        }] forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:b];
        UILabel *lab = [[UILabel alloc] initWithFrame:CGRectMake(cx + 4, cy + 66, cell - 8, 18)];
        lab.text = items[i][@"name"];
        lab.font = [UIFont systemFontOfSize:11];
        lab.textAlignment = NSTextAlignmentCenter;
        lab.lineBreakMode = NSLineBreakByTruncatingTail;
        lab.textColor = [UIColor secondaryLabelColor];
        [scroll addSubview:lab];
    }
    scroll.contentSize = CGSizeMake(W, ((items.count + cols - 1) / cols) * (cell + 22) + 32);
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    vc.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
        target:self action:@selector(dismissPresented)];
    if (nav.sheetPresentationController) {
        nav.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent,
                                                    UISheetPresentationControllerDetent.largeDetent];
        nav.sheetPresentationController.prefersGrabberVisible = YES;
    }
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)dismissPresented { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)onShareConfig {
    [ShareDomainConfigViewController presentFrom:self importedPEMFiles:nil];
}

- (void)onPick {
    [self.view endEditing:YES];
    // 4.9.45：旧 initWithDocumentTypes 按自定义/苹果 UTI 过滤，iOS 27 上
    // Files 给 .ipa 的 UTI 与之对不上，文件全灰选不了。改现代 API：
    // ipa 扩展名类型 + zip + public.data 兜底，宁可全可选，选错由
    // loadIPA 校验弹窗明说。asCopy:YES 等价旧 Import 复制语义。
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    UTType *ipaType = [UTType typeWithFilenameExtension:@"ipa"];
    if (ipaType) [types addObject:ipaType];
    UTType *zipType = [UTType typeWithIdentifier:@"public.zip-archive"];
    if (zipType) [types addObject:zipType];
    [types addObject:UTTypeData];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    picker.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    [self log:[self L:@"已取消选择。" en:@"Selection cancelled."]];
}

// 旧式单文件回调（导入模式在部分系统版本走这个）
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    if (url) {
        [self documentPicker:controller didPickDocumentsAtURLs:@[url]];
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (self.pickingIconFile) {
        self.pickingIconFile = NO;
        NSData *data = urls.firstObject ? [NSData dataWithContentsOfURL:urls.firstObject] : nil;
        UIImage *img = data ? [UIImage imageWithData:data] : nil;
        if (img) [self setCustomIcon:img saveToLibrary:YES];
        else {
            [self log:[self L:@"选的文件不是可用图片。" en:@"The picked file is not a usable image."]];
            [self showImportFailure:[self L:@"选的文件不是可用图片，请重新选择图片文件。" en:@"The picked file is not a usable image. Please pick an image file."]];
        }
        return;
    }
    if (urls.firstObject) [self loadIPAFromURL:urls.firstObject];
}

- (void)loadIPAFromURL:(NSURL *)url {
    [self loadIPAFromURL:url origBundleId:nil];
}

- (void)loadIPAFromURL:(NSURL *)url origBundleId:(NSString *)origBundleId {
    if (!url) return;
    [ViewController setShareImportActive:YES]; // 防启动清理删掉正在载入的原包/解包目录
    BOOL wasBusy = self.busy; // 正在处理/签名时不清暂存输出，免得把正在用的文件删掉
    self.sourceOrigBundleId = origBundleId;
    self.lastSignFingerprint = nil; // 换了 IPA，之前的签名指纹作废
    self.customIconImage = nil;
    self.signAfterRun = NO;
    self.inputCopyPath = nil;
    self.outputPath = nil;
    self.pluginEntries = [NSMutableArray array];
    self.origPlugins = nil;
    self.pluginSelecting = NO;
    self.selectedPluginNames = [NSMutableSet set];
    [self setBusy:YES];
    [self log:[NSString stringWithFormat:[self L:@"已选择：%@" en:@"Selected: %@"], url.lastPathComponent]];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        // 暂存一律进专用缓存区，不进文稿；选了新 IPA 就清掉上一个的暂存（原包/解压目录/未确认输出）
        NSString *tmp = [ViewController cacheAreaPath];
        if (!wasBusy) [fm removeItemAtPath:[tmp stringByAppendingPathComponent:@"output"] error:nil];
        NSString *work = [tmp stringByAppendingPathComponent:@"sdkpatch_work"];
        [fm removeItemAtPath:work error:nil];
        [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:nil];

        BOOL scoped = [url startAccessingSecurityScopedResource];
        NSString *copyPath = [tmp stringByAppendingPathComponent:@"sdkpatch_input.ipa"];
        [fm removeItemAtPath:copyPath error:nil];
        NSError *err = nil;
        BOOL ok = [fm copyItemAtURL:url toURL:[NSURL fileURLWithPath:copyPath] error:&err];
        if (scoped) [url stopAccessingSecurityScopedResource];
        if (!ok) {
            [self log:[NSString stringWithFormat:[self L:@"复制文件失败：%@" en:@"Failed to copy file: %@"], err.localizedDescription]];
            [self showImportFailure:[NSString stringWithFormat:[self L:@"复制文件失败：%@\n请先把文件保存到「文件」App，再重新导入。" en:@"Failed to copy the file: %@\nSave it to the Files app first, then import again."], err.localizedDescription ?: [self L:@"未知错误" en:@"unknown error"]]];
            [self setBusy:NO];
            return;
        }
        self.origBase = [[url.lastPathComponent stringByDeletingPathExtension] copy];

        [self log:[self L:@"正在解包（大文件要等一会儿）…" en:@"Extracting (large files take a while)…"]];
        int zrc = zip_extract(copyPath.UTF8String, work.UTF8String, NULL, NULL);
        if (zrc != 0) [fm removeItemAtPath:copyPath error:nil];
        else self.inputCopyPath = copyPath; // 留着原 IPA：没开修改项时直接签它
        if (zrc != 0) {
            [self log:[NSString stringWithFormat:[self L:@"解包失败（错误 %d），这可能不是一个 IPA 文件。" en:@"Extraction failed (error %d). This may not be an IPA file."], zrc]];
            [self showImportFailure:[NSString stringWithFormat:[self L:@"解包失败（错误 %d）。文件可能下载不完整或已损坏，请重新下载后再导入；也可能这根本不是一个 IPA 文件。" en:@"Extraction failed (error %d). The file may be an incomplete download or damaged — please download it again and re-import. It may also not be an IPA file at all."], zrc]];
            [self setBusy:NO];
            return;
        }

        // 找 Payload/*.app/Info.plist
        NSString *payload = [work stringByAppendingPathComponent:@"Payload"];
        NSArray *items = [fm contentsOfDirectoryAtPath:payload error:nil];
        NSString *appName = nil;
        for (NSString *it in items) {
            if ([it.pathExtension isEqualToString:@"app"]) { appName = it; break; }
        }
        if (!appName) {
            [self log:[self L:@"没找到 Payload/*.app，这不是一个标准 IPA。" en:@"No Payload/*.app found. Not a standard IPA."]];
            [self showImportFailure:[self L:@"包里没找到 Payload/*.app，这不是一个标准 IPA，无法导入。文件可能下载不完整，请重新下载后再试。" en:@"No Payload/*.app inside the package. This is not a standard IPA and cannot be imported. The file may be an incomplete download — please download it again."]];
            [self setBusy:NO];
            return;
        }
        NSString *appDir = [payload stringByAppendingPathComponent:appName];
        NSString *plistPath = [appDir stringByAppendingPathComponent:@"Info.plist"];
        NSData *pdata = [NSData dataWithContentsOfFile:plistPath];
        NSPropertyListFormat fmt = 0;
        NSError *perr = nil;
        id parsed = pdata ? [NSPropertyListSerialization propertyListWithData:pdata options:NSPropertyListMutableContainersAndLeaves format:&fmt error:&perr] : nil;
        NSDictionary *info = [parsed isKindOfClass:[NSDictionary class]] ? parsed : nil;
        if (!info) {
            [self log:[self L:@"Info.plist 读不出来，无法处理。" en:@"Cannot parse Info.plist."]];
            [self showImportFailure:[self L:@"Info.plist 读不出来，无法处理。文件可能下载不完整或已损坏，请重新下载后再导入。" en:@"Cannot parse Info.plist. The file may be an incomplete download or damaged — please download it again and re-import."]];
            [self setBusy:NO];
            return;
        }
        self.infoDict = (NSMutableDictionary *)parsed;
        self.plistFormat = (long)fmt;
        NSString *exe = info[@"CFBundleExecutable"];
        if (!exe) {
            [self log:[self L:@"Info.plist 里没有 CFBundleExecutable，找不到主程序。" en:@"No CFBundleExecutable in Info.plist; cannot find the main executable."]];
            [self showImportFailure:[self L:@"Info.plist 里没有 CFBundleExecutable，找不到主程序，无法导入。文件可能下载不完整或已损坏，请重新下载后再试。" en:@"No CFBundleExecutable in Info.plist; cannot find the main executable. The file may be an incomplete download or damaged — please download it again."]];
            [self setBusy:NO];
            return;
        }
        self.workDir = work;
        self.appDir = appDir;
        self.plistPath = plistPath;
        self.exePath = [appDir stringByAppendingPathComponent:exe];
        self.exeRelPath = [NSString stringWithFormat:@"Payload/%@/%@", appName, exe];
        [self scanPluginsInAppDir:appDir exePath:self.exePath]; // 读出这个 IPA 自带的插件（签名区列表的数据来源）
        self.infoIpad = [info[@"UIDeviceFamily"] containsObject:@2];
        self.infoHasSB = info[@"UILaunchStoryboardName"] != nil || info[@"UILaunchStoryboardName~ipad"] != nil;
        self.infoBID = info[@"CFBundleIdentifier"];

        uint32_t sdk = 0, minos = 0;
        int rc = macho_query_sdk(self.exePath.UTF8String, &sdk, &minos);
        NSString *appDisplay = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: appName;
        NSString *ver = info[@"CFBundleShortVersionString"] ?: @"?";
        if (rc == 0) {
            char sb[32], mb[32];
            format_version(sdk, sb, sizeof(sb));
            format_version(minos, mb, sizeof(mb));
            self.infoAppName = appDisplay;
            self.infoVer = ver;
            self.infoSdk = [NSString stringWithUTF8String:sb];
            self.infoMinos = [NSString stringWithUTF8String:mb];
            self.infoDT = info[@"DTSDKName"];
            // 卡片图标：从原包里读应用图标（读不到就用首字占位）
            NSDictionary *insp = [SignedStore inspectIPA:self.inputCopyPath];
            self.ipaIconImage = insp[@"iconData"] ? [UIImage imageWithData:insp[@"iconData"]] : nil;
            NSString *pfMinos = self.infoMinos, *pfName = self.infoAppName, *pfVer = self.infoVer, *pfBid = self.infoBID;
            dispatch_async(dispatch_get_main_queue(), ^{
                [self updateIPACard];
                if (self.sourceOrigBundleId.length && ![self.sourceOrigBundleId isEqualToString:self.infoBID]) {
                    [self log:[NSString stringWithFormat:[self L:@"这个包是签过的成品，包内 ID 已被改写为 %@；原始 ID 是 %@，签名时会按原始 ID 处理。" en:@"This package was already signed: its bundle ID was rewritten to %@. The original ID is %@, and signing will use the original."], self.infoBID, self.sourceOrigBundleId]];
                }
                // 四个文本项预填原包现值：在原值上修订即可；开关保持关，改动了才自动开
                self.minosField.text = pfMinos ?: @"";
                self.nameField.text = pfName ?: @"";
                self.verField.text = pfVer ?: @"";
                self.bidField.text = pfBid ?: @"";
                [self.swMinos setOn:NO animated:NO];
                [self.swName setOn:NO animated:NO];
                [self.swVer setOn:NO animated:NO];
                [self.swBid setOn:NO animated:NO];
                [self.swCertBid setOn:NO animated:NO]; // 换了原包，跟随证书选项重置（和其它字段开关一致）
                [self refreshModeUI];
            });
        } else {
            [self log:[NSString stringWithFormat:[self L:@"主程序读不出 SDK 字段（错误 %d），可能不是有效的 Mach-O。" en:@"Cannot read SDK fields from the main executable (error %d). Possibly not a valid Mach-O."], rc]];
            [self showImportFailure:[NSString stringWithFormat:[self L:@"主程序读不出 SDK 字段（错误 %d），可能不是有效的 Mach-O。文件可能下载不完整或已损坏，请重新下载后再导入。" en:@"Cannot read SDK fields from the main executable (error %d). It may not be a valid Mach-O, or the file may be an incomplete download — please download it again and re-import."], rc]];
            self.exePath = nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                self.minosField.text = @""; self.nameField.text = @"";
                self.verField.text = @""; self.bidField.text = @"";
            });
        }
        [self setBusy:NO];
    });
}

// 从缓存区里的原包副本重建解包工作区。第一次处理成功后工作区会被清掉，
// 再次处理（改参数重签、或弹窗里选了仍要重新签名）必须先重建，否则必然失败。
// 只恢复包本身的原始状态（infoDict/路径/检测值），不动界面参数、插件列表和证书选择
- (BOOL)rebuildWorkArea {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (!self.inputCopyPath || ![fm fileExistsAtPath:self.inputCopyPath]) return NO;
    NSString *work = [[ViewController cacheAreaPath] stringByAppendingPathComponent:@"sdkpatch_work"];
    [fm removeItemAtPath:work error:nil];
    [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:nil];
    if (zip_extract(self.inputCopyPath.UTF8String, work.UTF8String, NULL, NULL) != 0) return NO;
    NSString *payload = [work stringByAppendingPathComponent:@"Payload"];
    NSString *appName = nil;
    for (NSString *it in [fm contentsOfDirectoryAtPath:payload error:nil]) {
        if ([it.pathExtension isEqualToString:@"app"]) { appName = it; break; }
    }
    if (!appName) return NO;
    NSString *appDir = [payload stringByAppendingPathComponent:appName];
    NSString *plistPath = [appDir stringByAppendingPathComponent:@"Info.plist"];
    NSData *pdata = [NSData dataWithContentsOfFile:plistPath];
    NSPropertyListFormat fmt = 0;
    NSError *perr = nil;
    id parsed = pdata ? [NSPropertyListSerialization propertyListWithData:pdata options:NSPropertyListMutableContainersAndLeaves format:&fmt error:&perr] : nil;
    if (![parsed isKindOfClass:[NSDictionary class]]) return NO;
    NSDictionary *info = parsed;
    NSString *exe = info[@"CFBundleExecutable"];
    if (!exe) return NO;
    self.infoDict = (NSMutableDictionary *)parsed;
    self.plistFormat = (long)fmt;
    self.workDir = work;
    self.appDir = appDir;
    self.plistPath = plistPath;
    self.exePath = [appDir stringByAppendingPathComponent:exe];
    self.exeRelPath = [NSString stringWithFormat:@"Payload/%@/%@", appName, exe];
    self.infoIpad = [info[@"UIDeviceFamily"] containsObject:@2];
    self.infoHasSB = info[@"UILaunchStoryboardName"] != nil || info[@"UILaunchStoryboardName~ipad"] != nil;
    self.infoBID = info[@"CFBundleIdentifier"];
    self.infoAppName = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: appName;
    self.infoVer = info[@"CFBundleShortVersionString"] ?: @"?";
    self.infoDT = info[@"DTSDKName"];
    uint32_t sdk = 0, minos = 0;
    if (macho_query_sdk(self.exePath.UTF8String, &sdk, &minos) == 0) {
        char sb[32], mb[32];
        format_version(sdk, sb, sizeof(sb));
        format_version(minos, mb, sizeof(mb));
        self.infoSdk = [NSString stringWithUTF8String:sb];
        self.infoMinos = [NSString stringWithUTF8String:mb];
    } else {
        self.exePath = nil; // 与首次载入一致：主程序不可读时 SDK 类修改自动跳过
    }
    return YES;
}

- (void)onRun {
    if (self.busy || !self.infoDict) { self.signAfterRun = NO; self.saveAfterRun = NO; return; }
    if (![self anyOptionSelected]) {
        self.signAfterRun = NO;
        self.saveAfterRun = NO;
        [self log:[self L:@"还没选任何修改项，先打开至少一个开关。" en:@"Nothing selected. Turn on at least one switch first."]];
        return;
    }
    [self.view endEditing:YES];

    if (!self.workDir || ![[NSFileManager defaultManager] fileExistsAtPath:self.workDir]) {
        // 工作区不在了（上次处理成功后清掉的）：先从原包副本重建，再重新走处理流程
        [self setBusy:YES];
        [self log:[self L:@"正在重新解包原 IPA…" en:@"Re-extracting the original IPA…"]];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL ok = [self rebuildWorkArea];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self setBusy:NO];
                if (!ok) {
                    self.signAfterRun = NO;
                    self.saveAfterRun = NO;
                    [self log:[self L:@"重新解包失败，请重新选择一次 IPA 文件。" en:@"Re-extraction failed. Please pick the IPA file again."]];
                    [self showImportFailure:[self L:@"重新解包失败，请重新选择一次 IPA 文件。" en:@"Re-extraction failed. Please pick the IPA file again."]];
                    return;
                }
                [self onRun];
            });
        });
        return;
    }

    BOOL doSDK = self.swSDK.on && self.exePath != nil;
    if (self.swSDK.on && !self.exePath) {
        [self log:[self L:@"主程序不可读，SDK 修改跳过，其余修改项照常处理。" en:@"Main executable unreadable; skipping SDK change, other options still apply."]];
    }
    uint32_t target = 0;
    NSString *targetStr = nil;
    if (doSDK) {
        if (parse_version(self.versionField.text.UTF8String, &target) != 0) {
            [self log:[self L:@"版本号格式不对，填像 27.2.1 这样的。" en:@"Invalid version format. Use something like 27.2.1."]];
            return;
        }
        char tb[32];
        format_version(target, tb, sizeof(tb));
        targetStr = [NSString stringWithUTF8String:tb];
    }
    NSString *minosText = [self trimmed:self.minosField];
    BOOL doMinos = self.swMinos.on && [self fieldEdited:self.minosField];
    if (self.swMinos.on && minosText.length == 0) {
        [self log:[self L:@"最低系统版本的开关开着但没填值，已跳过这一项。" en:@"Minimum OS switch is on but empty; skipped."]];
    }
    uint32_t minosTarget = 0;
    NSString *minosStr = nil;
    if (doMinos) {
        if (parse_version(minosText.UTF8String, &minosTarget) != 0) {
            [self log:[self L:@"最低系统版本格式不对，填像 16.0 这样的。" en:@"Invalid minimum OS format. Use something like 16.0."]];
            return;
        }
        char mb2[32];
        format_version(minosTarget, mb2, sizeof(mb2));
        minosStr = [NSString stringWithUTF8String:mb2];
    }
    NSString *nameText = (self.swName.on && [self fieldEdited:self.nameField]) ? [self trimmed:self.nameField] : @"";
    NSString *verText = (self.swVer.on && [self fieldEdited:self.verField]) ? [self trimmed:self.verField] : @"";
    NSString *bidText = (self.swBid.on && [self fieldEdited:self.bidField]) ? [self trimmed:self.bidField] : @"";
    BOOL doAppear = self.swAppear.on;
    UIImage *customIcon = self.customIconImage;
    NSInteger appearIdx = self.appearSeg.selectedSegmentIndex; // 0=浅色 1=深色
    BOOL optShare = self.swShare.on, optAccess = self.swAccess.on, optHz = self.swHz.on;
    BOOL optGame = self.swGame.on, optNoWatch = self.swWatch.on, optNoScheme = self.swScheme.on;
    BOOL optIpad = self.swIpad.on;
    BOOL extra = [self extraSelected];

    [self setBusy:YES];
    NSMutableArray *plan = [NSMutableArray array];
    if (doSDK) [plan addObject:[NSString stringWithFormat:[self L:@"目标 SDK %@" en:@"target SDK %@"], targetStr]];
    if (optIpad) [plan addObject:[self L:@"兼容 iPad" en:@"iPad compatibility"]];
    if (doMinos) [plan addObject:[NSString stringWithFormat:[self L:@"最低系统 %@" en:@"min OS %@"], minosStr]];
    if (optShare) [plan addObject:[self L:@"文件共享" en:@"file sharing"]];
    if (optAccess) [plan addObject:[self L:@"文件访问" en:@"file access"]];
    if (optHz) [plan addObject:@"120Hz"];
    if (optGame) [plan addObject:[self L:@"游戏模式" en:@"game mode"]];
    if (optNoWatch) [plan addObject:[self L:@"移除 Watch" en:@"remove Watch"]];
    if (optNoScheme) [plan addObject:[self L:@"移除应用跳转" en:@"remove URL schemes"]];
    if (nameText.length) [plan addObject:[self L:@"改显示名" en:@"rename"]];
    if (verText.length) [plan addObject:[self L:@"改版本号" en:@"version"]];
    if (bidText.length) [plan addObject:@"Bundle ID"];
    if (self.customIconImage) [plan addObject:[self L:@"更换图标" en:@"icon"]];
    if (doAppear) [plan addObject:(appearIdx == 0) ? [self L:@"浅色外观" en:@"light appearance"] : [self L:@"深色外观" en:@"dark appearance"]];
    [self log:[NSString stringWithFormat:[self L:@"开始处理（%@）…" en:@"Processing (%@)…"], [plan componentsJoinedByString:@" · "]]];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableDictionary *info = self.infoDict;
        BOOL plistDirty = NO;

        // 功能一：修改 SDK
        if (doSDK) {
            if (!info[@"UIApplicationSceneManifest"]) {
                [self log:[self L:@"提醒：这个应用没有 Scene 生命周期（老应用），改高 SDK 后在新系统上可能启动闪退；若闪退，关掉 SDK 开关只签名再试。"
                               en:@"Note: this app has no Scene lifecycle (legacy app); raising its SDK may crash it on new systems. If it crashes, turn the SDK switch off and sign only."]];
            }
            patch_result_t res;
            int rc = macho_patch_sdk(self.exePath.UTF8String, target, &res);
            if (rc != 0) {
                [self log:[NSString stringWithFormat:[self L:@"修改主程序失败（错误 %d）。" en:@"Failed to patch the main executable (error %d)."], rc]];
                [self setBusy:NO];
                return;
            }
            char ob[32], mb[32];
            format_version(res.old_sdk, ob, sizeof(ob));
            format_version(res.minos, mb, sizeof(mb));
            [self log:[NSString stringWithFormat:[self L:@"主程序：SDK %s → %@（共改 %d 处，最低系统 %s 不变）" en:@"Main executable: SDK %s → %@ (%d field(s) changed, minimum OS %s unchanged)"],
                       ob, targetStr, res.patched, mb]];
            NSString *newDT = [@"iphoneos" stringByAppendingString:targetStr];
            if (![info[@"DTSDKName"] isEqualToString:newDT]) {
                info[@"DTSDKName"] = newDT;
                plistDirty = YES;
                [self log:[NSString stringWithFormat:[self L:@"Info.plist：DTSDKName 已改成 %@" en:@"Info.plist: DTSDKName set to %@"], newDT]];
            }
            self.infoSdk = targetStr;
            self.infoDT = newDT;
        }

        // 最低系统版本：Mach-O 的 minos 与 plist 的 MinimumOSVersion 同步改
        if (doMinos) {
            if (self.exePath) {
                patch_result_t mres;
                int mrc = macho_patch_minos(self.exePath.UTF8String, minosTarget, &mres);
                if (mrc == 0 && mres.found > 0) {
                    char ob2[32];
                    format_version(mres.minos, ob2, sizeof(ob2));
                    [self log:[NSString stringWithFormat:[self L:@"主程序：最低系统 %s → %@（共改 %d 处）" en:@"Main executable: minimum OS %s → %@ (%d field(s) changed)"], ob2, minosStr, mres.patched]];
                } else {
                    [self log:[self L:@"主程序里没找到最低系统字段，只改 Info.plist。" en:@"No minimum-OS field in the main executable; changing Info.plist only."]];
                }
            } else {
                [self log:[self L:@"主程序不可读，只改 Info.plist 的最低系统。" en:@"Main executable unreadable; changing Info.plist minimum OS only."]];
            }
            if (![info[@"MinimumOSVersion"] isEqualToString:minosStr]) {
                info[@"MinimumOSVersion"] = minosStr;
                plistDirty = YES;
            }
            self.infoMinos = minosStr;
            [self log:[NSString stringWithFormat:[self L:@"提醒：最低系统只是放行安装门槛，应用若用了高版本系统的新功能，装上仍可能闪退。" en:@"Note: minimum OS only gates installation; if the app uses newer system APIs it may still crash."]]];
        }

        // 功能二：兼容 iPad
        if (optIpad) {
            if (![info[@"UIDeviceFamily"] containsObject:@2]) {
                info[@"UIDeviceFamily"] = @[@1, @2];
                plistDirty = YES;
                [self log:[self L:@"UIDeviceFamily 已改为 [iPhone, iPad]" en:@"UIDeviceFamily set to [iPhone, iPad]"]];
            } else {
                [self log:[self L:@"UIDeviceFamily 本来就包含 iPad" en:@"UIDeviceFamily already includes iPad"]];
            }
            if (!info[@"UISupportedInterfaceOrientations~ipad"]) {
                info[@"UISupportedInterfaceOrientations~ipad"] = @[
                    @"UIInterfaceOrientationPortrait", @"UIInterfaceOrientationPortraitUpsideDown",
                    @"UIInterfaceOrientationLandscapeLeft", @"UIInterfaceOrientationLandscapeRight"];
                plistDirty = YES;
                [self log:[self L:@"已补上 iPad 的四个屏幕方向" en:@"Added all four iPad interface orientations"]];
            }
            self.infoIpad = YES;
            if (!self.infoHasSB) {
                [self log:[self L:@"提醒：这个应用没有启动屏，在 iPad 上多半只能全屏用，分屏可能用不了；界面是否错位要装上看它自己的布局。" en:@"Note: this app has no launch screen, so on iPad it will likely be full-screen only (no Split View). Whether its layout holds up depends on the app itself."]];
            }
        }

        // plist 开关类修改项
        if (optShare) {
            info[@"UIFileSharingEnabled"] = @YES;
            plistDirty = YES;
            [self log:[self L:@"文件共享已开启（UIFileSharingEnabled）" en:@"File sharing enabled (UIFileSharingEnabled)"]];
        }
        if (optAccess) {
            info[@"LSSupportsOpeningDocumentsInPlace"] = @YES;
            plistDirty = YES;
            [self log:[self L:@"文件访问已开启（LSSupportsOpeningDocumentsInPlace）" en:@"File access enabled (LSSupportsOpeningDocumentsInPlace)"]];
        }
        if (optHz) {
            info[@"CADisableMinimumFrameDurationOnPhone"] = @YES;
            plistDirty = YES;
            [self log:[self L:@"ProMotion 120Hz 已开启" en:@"ProMotion 120Hz enabled"]];
        }
        if (optGame) {
            info[@"GCSupportsGameMode"] = @YES;
            info[@"LSSupportsGameMode"] = @YES;
            plistDirty = YES;
            [self log:[self L:@"游戏模式已声明（新旧两个键同写）" en:@"Game Mode declared (both old and new keys)"]];
        }
        if (optNoScheme) {
            if (info[@"CFBundleURLTypes"]) {
                [info removeObjectForKey:@"CFBundleURLTypes"];
                plistDirty = YES;
                [self log:[self L:@"已移除应用跳转配置（CFBundleURLTypes）" en:@"Removed URL schemes (CFBundleURLTypes)"]];
            } else {
                [self log:[self L:@"这个应用本来就没有跳转配置，跳过。" en:@"This app has no URL schemes; skipped."]];
            }
        }
        if (doAppear) {
            info[@"UIUserInterfaceStyle"] = (appearIdx == 0) ? @"Light" : @"Dark";
            plistDirty = YES;
            [self log:[NSString stringWithFormat:[self L:@"应用外观已设为%@" en:@"Appearance set to %@"],
                       (appearIdx == 0) ? [self L:@"浅色" en:@"Light"] : [self L:@"深色" en:@"Dark"]]];
        }
        if (nameText.length) {
            info[@"CFBundleDisplayName"] = nameText;
            plistDirty = YES;
            self.infoAppName = nameText;
            [self log:[NSString stringWithFormat:[self L:@"显示名称已改为 %@" en:@"Display name set to %@"], nameText]];
        }
        if (verText.length) {
            info[@"CFBundleShortVersionString"] = verText;
            plistDirty = YES;
            self.infoVer = verText;
            [self log:[NSString stringWithFormat:[self L:@"版本号已改为 %@" en:@"Version set to %@"], verText]];
        }
        if (bidText.length) {
            info[@"CFBundleIdentifier"] = bidText;
            plistDirty = YES;
            self.infoBID = bidText;
            [self log:[NSString stringWithFormat:[self L:@"Bundle ID 已改为 %@" en:@"Bundle ID set to %@"], bidText]];
            [self log:[self L:@"提醒：改后的 Bundle ID 必须和签名用的描述文件 App ID 一致（通配描述文件除外），否则签完装不上；改 ID 后旧版数据也不会继承。" en:@"Note: the new Bundle ID must match the signing profile's App ID (unless it's a wildcard profile), otherwise the app won't install; data from the old ID won't carry over."]];
        }

        // 更换图标：生成各尺寸 PNG 写进 .app，Info.plist 指向新图标并去掉 Assets.car 图标名
        if (customIcon) {
            NSArray *specs = @[@[@"AppIcon60x60@2x", @120], @[@"AppIcon60x60@3x", @180],
                               @[@"AppIcon76x76@2x", @152], @[@"AppIcon83.5x83.5@2x", @167],
                               @[@"AppIcon1024", @1024]];
            NSMutableArray *files = [NSMutableArray array];
            for (NSArray *sp in specs) {
                CGFloat px = [sp[1] floatValue];
                UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(px, px)];
                UIImage *scaled = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                    [customIcon drawInRect:CGRectMake(0, 0, px, px)];
                }];
                NSData *png = UIImagePNGRepresentation(scaled);
                if (png) {
                    [png writeToFile:[self.appDir stringByAppendingPathComponent:
                        [sp[0] stringByAppendingPathExtension:@"png"]] atomically:YES];
                    [files addObject:sp[0]];
                }
            }
            NSDictionary *primary = @{@"CFBundleIconFiles": files, @"CFBundleIconName": @"AppIcon"};
            NSMutableDictionary *icons = [info[@"CFBundleIcons"] mutableCopy] ?: [NSMutableDictionary dictionary];
            icons[@"CFBundlePrimaryIcon"] = primary;
            info[@"CFBundleIcons"] = icons;
            NSMutableDictionary *iconsPad = [info[@"CFBundleIcons~ipad"] mutableCopy] ?: [NSMutableDictionary dictionary];
            iconsPad[@"CFBundlePrimaryIcon"] = primary;
            info[@"CFBundleIcons~ipad"] = iconsPad;
            [info removeObjectForKey:@"CFBundleIconName"];
            [info removeObjectForKey:@"CFBundleIconFiles"];
            plistDirty = YES;
            [self log:[self L:@"图标已更换（各尺寸 PNG 已写入，签名后生效）" en:@"Icon replaced (all sizes written; takes effect after signing)"]];
        }

        // 移除 Watch App（删 Watch 目录和手表扩展）
        if (optNoWatch) {
            int removed = 0;
            NSString *watchDir = [self.appDir stringByAppendingPathComponent:@"Watch"];
            BOOL isDir = NO;
            if ([fm fileExistsAtPath:watchDir isDirectory:&isDir] && isDir) {
                [fm removeItemAtPath:watchDir error:nil];
                removed++;
            }
            NSString *plugDir = [self.appDir stringByAppendingPathComponent:@"PlugIns"];
            for (NSString *it in [fm contentsOfDirectoryAtPath:plugDir error:nil]) {
                if (![it.pathExtension isEqualToString:@"appex"]) continue;
                NSString *ap = [plugDir stringByAppendingPathComponent:it];
                NSDictionary *ai = [NSDictionary dictionaryWithContentsOfFile:[ap stringByAppendingPathComponent:@"Info.plist"]];
                BOOL isWatch = [ai[@"WKWatchKitApp"] boolValue];
                id ext = ai[@"NSExtension"];
                if ([ext isKindOfClass:[NSDictionary class]] &&
                    [ext[@"NSExtensionPointIdentifier"] isEqualToString:@"com.apple.watchkit"]) {
                    isWatch = YES;
                }
                if (isWatch) {
                    [fm removeItemAtPath:ap error:nil];
                    removed++;
                }
            }
            if (removed > 0) {
                [self log:[NSString stringWithFormat:[self L:@"已移除 Watch 内容（%d 处）" en:@"Removed Watch content (%d item(s))"], removed]];
            } else {
                [self log:[self L:@"没找到 Watch App 内容，跳过。" en:@"No Watch app content found; skipped."]];
            }
        }

        // Info.plist 一次性写回
        if (plistDirty) {
            NSError *werr = nil;
            NSData *pd = [NSPropertyListSerialization dataWithPropertyList:info
                            format:(NSPropertyListFormat)self.plistFormat options:0 error:&werr];
            if (!pd || ![pd writeToFile:self.plistPath atomically:YES]) {
                [self log:[NSString stringWithFormat:[self L:@"写回 Info.plist 失败：%@" en:@"Failed to write Info.plist: %@"], werr.localizedDescription]];
                [self setBusy:NO];
                return;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [self updateIPACard]; });

        // 统一重新打包（暂存输出也只进缓存区）
        NSString *tmpOut = [[ViewController cacheAreaPath] stringByAppendingPathComponent:@"ipatools_output.ipa"];
        [fm removeItemAtPath:tmpOut error:nil];
        [self log:[self L:@"正在重新打包（大文件要等一会儿）…" en:@"Repacking (large files take a while)…"]];
        long long workSize = 0;
        {
            NSDirectoryEnumerator *sen = [fm enumeratorAtPath:self.workDir];
            NSString *srel;
            while ((srel = [sen nextObject])) {
                NSDictionary *attrs = [sen fileAttributes];
                if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular])
                    workSize += [attrs[NSFileSize] longLongValue];
            }
        }
        struct zip_t *zip = zip_open(tmpOut.UTF8String, workSize > 200LL * 1024 * 1024 ? 1 : 6, 'w');
        if (!zip) {
            [self log:[self L:@"创建输出文件失败。" en:@"Failed to create the output file."]];
            [self setBusy:NO];
            return;
        }
        NSDirectoryEnumerator *en = [fm enumeratorAtPath:self.workDir];
        NSString *rel;
        BOOL failed = NO;
        while ((rel = [en nextObject])) {
            NSString *full = [self.workDir stringByAppendingPathComponent:rel];
            BOOL isDir2 = NO;
            [fm fileExistsAtPath:full isDirectory:&isDir2];
            if (isDir2) continue;
            if (zip_entry_open(zip, rel.UTF8String) < 0 ||
                zip_entry_fwrite(zip, full.UTF8String) < 0) {
                failed = YES;
                break;
            }
            zip_entry_close(zip);
        }
        zip_close(zip);
        if (failed) {
            [self log:[self L:@"打包中途失败，可能空间不足。" en:@"Repacking failed midway, possibly out of space."]];
            [fm removeItemAtPath:tmpOut error:nil];
            [self setBusy:NO];
            return;
        }
        int prc = zip_fix_permissions(tmpOut.UTF8String, self.exeRelPath.UTF8String);
        if (prc != 0) {
            [self log:[self L:@"警告：权限修正失败，重签时请让签名工具重设权限。" en:@"Warning: permission fix failed; let your signing tool reset permissions when re-signing."]];
        }

        NSMutableArray *parts = [NSMutableArray array];
        if (doSDK) [parts addObject:[NSString stringWithFormat:@"sdk%@", targetStr]];
        if (optIpad) [parts addObject:@"ipad"];
        if (extra) [parts addObject:@"mod"];
        NSString *suffix = parts.count ? [@"_" stringByAppendingString:[parts componentsJoinedByString:@"_"]] : @"_mod";
        // 成品先落在缓存区：点了保存设置/签名并登记进「应用库」之后，才以登记副本的形式进文稿
        NSString *outDir = [[ViewController cacheAreaPath] stringByAppendingPathComponent:@"output"];
        [fm createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *outName = [NSString stringWithFormat:@"%@%@.ipa", self.origBase ?: @"output", suffix];
        NSString *outPath = [outDir stringByAppendingPathComponent:outName];
        [fm removeItemAtPath:outPath error:nil];
        NSError *err = nil;
        if (![fm moveItemAtPath:tmpOut toPath:outPath error:&err]) {
            [self log:[NSString stringWithFormat:[self L:@"保存输出失败：%@" en:@"Failed to save output: %@"], err.localizedDescription]];
            [self setBusy:NO];
            return;
        }
        self.outputPath = outPath;
        unsigned long long size = [[fm attributesOfItemAtPath:outPath error:nil] fileSize];
        [self log:[NSString stringWithFormat:[self L:@"完成：%@（%.1f MB）" en:@"Done: %@ (%.1f MB)"], outName, size / 1000000.0]];
        [fm removeItemAtPath:self.workDir error:nil];
        self.workDir = nil;
        [self setBusy:NO];
        if (self.signAfterRun) {
            self.signAfterRun = NO;
            NSString *op2 = self.outputPath;
            dispatch_async(dispatch_get_main_queue(), ^{
                [self signFlowWithPath:op2 name:[op2 lastPathComponent]];
            });
        } else if (self.saveAfterRun) {
            self.saveAfterRun = NO;
            NSString *op = self.outputPath;
            dispatch_async(dispatch_get_main_queue(), ^{
                [self finishSaveSettingsWithOutput:op name:[op lastPathComponent]];
            });
        }
    });
}

// 系统分享（导出）：分享任意路径的 IPA 文件
- (void)shareFileAtPath:(NSString *)path {
    if (!path) return;
    NSURL *url = [NSURL fileURLWithPath:path];
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    avc.popoverPresentationController.sourceView = self.patchButton;
    avc.popoverPresentationController.sourceRect = self.patchButton.bounds;
    [self presentViewController:avc animated:YES completion:nil];
}

// 选择页以 3/4 高的浮层弹出：点旁边、下滑或点完成都能返回（第一页隐藏了导航栏，push 过去会没有返回按钮）
- (void)presentPickerSheet:(UIViewController *)content {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:content];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.presentationController.delegate = self;
    UISheetPresentationController *sheet = nav.sheetPresentationController;
    // 不用 @available：它的运行时符号不在我们工具链的链接里
    if ([NSProcessInfo processInfo].operatingSystemVersion.majorVersion >= 16) {
        UISheetPresentationControllerDetent *threeQuarter =
            [UISheetPresentationControllerDetent customDetentWithIdentifier:@"threeQuarter"
                resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> ctx) {
                    return ctx.maximumDetentValue * 0.75;
                }];
        sheet.detents = @[threeQuarter, [UISheetPresentationControllerDetent largeDetent]];
        sheet.selectedDetentIdentifier = @"threeQuarter";
    } else {
        sheet.detents = @[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]];
    }
    sheet.prefersGrabberVisible = YES;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)onPickPlugins {
    PluginPickViewController *p = [[PluginPickViewController alloc] init];
    p.namesInUseProvider = ^NSSet<NSString *> *{
        NSMutableSet *s = [NSMutableSet set];
        for (NSDictionary *e in self.pluginEntries) [s addObject:e[@"name"]];
        return s;
    };
    p.onToggleName = ^(NSString *name) { [self togglePluginNamed:name]; };
    p.onImportSpecs = ^(NSArray<NSDictionary *> *specs) { [self addPluginSpecs:specs]; };
    p.onSelectAllNames = ^(NSArray<NSString *> *names) { [self selectAllPluginsNamed:names]; };
    p.onClearAll = ^{ [self clearAllPlugins]; };
    [self presentPickerSheet:p];
}

- (void)importPluginFilesAtURLs:(NSArray<NSURL *> *)urls {
    if (!urls.count) return;
    PluginPickViewController *p = [[PluginPickViewController alloc] init];
    p.namesInUseProvider = ^NSSet<NSString *> *{
        NSMutableSet *s = [NSMutableSet set];
        for (NSDictionary *e in self.pluginEntries) [s addObject:e[@"name"]];
        return s;
    };
    p.onToggleName = ^(NSString *name) { [self togglePluginNamed:name]; };
    p.onImportSpecs = ^(NSArray<NSDictionary *> *specs) { [self addPluginSpecs:specs]; };
    p.onSelectAllNames = ^(NSArray<NSString *> *names) { [self selectAllPluginsNamed:names]; };
    p.onClearAll = ^{ [self clearAllPlugins]; };
    [self presentPickerSheet:p];
    [p importFilesAtURLs:urls];
}

- (void)onPickCerts {
    CertPickViewController *c = [[CertPickViewController alloc] init];
    __weak typeof(self) ws = self;
    c.onDoneBlock = ^{ [ws refreshSignSection]; [ws continuePendingSignIfNeeded]; }; // 选完证书同步 Bundle ID 跟随/置灰
    [self presentPickerSheet:c];
}

// 选证书浮层被下滑关掉时也要续上待签流程（点「完成」走的是 onDoneBlock）
- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
    [self refreshSignSection]; // 下滑关掉选证书浮层也要同步 Bundle ID 跟随/置灰
    [self continuePendingSignIfNeeded];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshSignSection];
}

// 当前签名参数的指纹：源 IPA + 全部修改项（开关/输入框/外观）+ 证书选择 + 插件方案。
// 与上次成功签名时完全相同 = 再签一次只会产出相同的包（且修改工作目录已被消费，还会报错）
- (NSString *)currentSignFingerprint {
    NSMutableString *fp = [NSMutableString string];
    unsigned long long sz = self.inputCopyPath ? [[[NSFileManager defaultManager] attributesOfItemAtPath:self.inputCopyPath error:nil] fileSize] : 0;
    [fp appendFormat:@"src:%@|%@|%llu;", self.origBase ?: @"", self.infoBID ?: @"", sz];
    [fp appendFormat:@"sw:%d%d%d%d%d%d%d%d%d%d%d%d%d%d;",
        self.swSDK.on, self.swIpad.on, self.swShare.on, self.swAccess.on, self.swHz.on,
        self.swGame.on, self.swWatch.on, self.swScheme.on, self.swMinos.on, self.swName.on,
        self.swVer.on, self.swBid.on, self.swCertBid.on, self.swAppear.on];
    [fp appendFormat:@"tx:%@|%@|%@|%@|%@|%ld;",
        self.versionField.text ?: @"", self.minosField.text ?: @"", self.nameField.text ?: @"",
        self.verField.text ?: @"", self.bidField.text ?: @"", (long)self.appearSeg.selectedSegmentIndex];
    [fp appendFormat:@"icon:%lu;", (unsigned long)(self.customIconImage ? UIImagePNGRepresentation(self.customIconImage).length : 0)];
    NSArray *certIds = [[CertPickViewController selectedCertIds] sortedArrayUsingSelector:@selector(compare:)];
    [fp appendFormat:@"cert:%@;", [certIds componentsJoinedByString:@","]];
    NSDictionary *plan = [self currentPluginPlan];
    for (NSString *k in @[@"inject", @"frameworks", @"toRoot", @"toFrameworks", @"remove", @"strip"]) {
        [fp appendFormat:@"%@:%@;", k, [plan[k] componentsJoinedByString:@","]];
    }
    return fp;
}

// 第一页一键签名：开了修改项就先修改、成功后自动接着签；没开就直接签原 IPA
- (void)onSignRun {
    if (self.busy) return;
    if (!self.infoDict) {
        [self log:[self L:@"先选择一个 IPA 文件。" en:@"Pick an IPA file first."]];
        return;
    }
    // 防误触重复签名：参数（IPA/修改项/证书/插件）和上次全部成功的那次完全一致时，弹窗提示而不是再跑一遍
    if (!self.skipDupeCheckOnce && self.lastSignFingerprint.length &&
        [self.lastSignFingerprint isEqualToString:[self currentSignFingerprint]]) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:[self L:@"已经签过名了" en:@"Already signed"]
                                                                      message:[self L:@"当前 IPA、修改参数、证书和插件都与上次签名相同，无需重复操作。改动任意一项后即可再次签名。" en:@"The IPA, modification options, certificates and plugins are all identical to the last signing — no need to sign again. Change any of them to sign again."]
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:[self L:@"仍要重新签名" en:@"Sign again anyway"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            self.skipDupeCheckOnce = YES;
            [self onSignRun];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:[self L:@"知道了" en:@"OK"] style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    self.skipDupeCheckOnce = NO;
    self.saveAfterRun = NO;
    BOOL canModify = [self anyOptionSelected] &&
                     (!self.swSDK.on || self.exePath != nil || [self nonSDKSelected]);
    if (canModify) {
        // 有修改项：先按设置处理，再接着签名（证书没选时，处理完会在签名入口弹选证书）
        self.signAfterRun = YES;
        [self onRun];
    } else if ([self anyOptionSelected]) {
        [self log:[self L:@"有修改项打开但条件不满足（比如主程序读不出），先按日志提示处理，或关掉那些开关只签名。" en:@"Some options are on but cannot run (see the log). Fix that first, or turn them off to only sign."]];
    } else {
        [self signFlowWithPath:self.inputCopyPath
                          name:[NSString stringWithFormat:@"%@.ipa", self.origBase ?: @"App"]];
    }
}

- (void)startSigningWithPath:(NSString *)path sourceName:(NSString *)sourceName {
    if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [self log:[self L:@"找不到待签名的 IPA，请重新选择文件。" en:@"Cannot find the IPA to sign. Please pick the file again."]];
        return;
    }
    NSArray *certIds = [CertPickViewController selectedCertIds];
    // 签名从不改应用 ID（与其他签名工具一致），不需要任何 ID 冲突检查，直接签
    [self proceedSigningWithPath:path sourceName:sourceName certIds:certIds];
}

// 真正执行签名
- (void)proceedSigningWithPath:(NSString *)path sourceName:(NSString *)sourceName certIds:(NSArray<NSString *> *)certIds {
    // 按这批证书的范围算安装方向（企业/判断不了=两个方向都行；本机证书只能装本机；其他设备证书只能给其他设备）
    BOOL hasLocal = NO, hasOther = NO;
    for (NSString *cid in certIds) {
        NSDictionary *cert = [CertStore certWithId:cid];
        NSString *scope = cert ? [CertStore scopeForCert:cert] : @"unknown";
        if ([scope isEqualToString:@"local"]) hasLocal = YES;
        else if ([scope isEqualToString:@"other"]) hasOther = YES;
        else { hasLocal = YES; hasOther = YES; }
    }
    if (certIds.count == 0) { hasLocal = YES; hasOther = YES; }
    self.lastSignLocalOK = hasLocal;
    self.lastSignOtherOK = hasOther;
    NSDictionary *plan = [self currentPluginPlan];
    for (NSString *warn in plan[@"warnings"]) [self log:warn];
    NSInteger activePlugins = (NSInteger)self.pluginEntries.count;
    [self setBusy:YES];
    [self log:[NSString stringWithFormat:[self L:@"开始签名：%lu 套证书，插件 %ld 个。" en:@"Signing: %lu certificate(s), %ld plugin(s)."],
               (unsigned long)certIds.count, (long)activePlugins]];
    // 继续编辑带过来的原始 ID（仅登记时记录，签名不动 ID）；用户自己改了 Bundle ID 时以新 ID 为准，不再附原始值
    NSString *origHint = self.sourceOrigBundleId;
    if (self.swBid.on && [self fieldEdited:self.bidField]) origHint = nil;
    [SignRunner signIPAAtPath:path sourceName:sourceName certIds:certIds pluginPlan:plan
                 origBundleId:origHint
                          log:^(NSString *line) { [self log:line]; }
                   completion:^(NSInteger ok, NSInteger total, NSArray<NSDictionary *> *metas) {
                       self.lastSignedMetas = metas;
                       // 全部成功才记指纹（部分失败留着让用户原样重试）；记的是完成时刻界面上的参数
                       if (ok == total && total > 0) self.lastSignFingerprint = [self currentSignFingerprint];
                       [self setBusy:NO];
                       [self refreshSignSection];
                       if (ok > 0) [self showInstallOptions];
                   }];
}

// 签名成功后弹选项：本机安装 / 为其他设备安装
- (void)showInstallOptions {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:[self L:@"签名完成" en:@"Signing complete"]
                                                                      message:[self L:@"接下来安装到哪里？" en:@"Install it where?"]
                                                               preferredStyle:UIAlertControllerStyleActionSheet];
        UIAlertAction *actLocal = [UIAlertAction actionWithTitle:[self L:@"为本机安装" en:@"Install on This Device"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self installLastSignedLocally];
        }];
        actLocal.enabled = self.lastSignLocalOK;
        [ac addAction:actLocal];
        UIAlertAction *actOther = [UIAlertAction actionWithTitle:[self L:@"其他设备安装" en:@"Install on Another Device"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            // 整批分发：本批里非本机证书的包都列出来（本机的除外），
            // 不同设备扫同一个码，各选自己那本证书签的包
            NSMutableArray *batch = [NSMutableArray array];
            for (NSDictionary *m in self.lastSignedMetas) {
                NSDictionary *cert = [m[@"certId"] length] ? [CertStore certWithId:m[@"certId"]] : nil;
                NSString *scope = cert ? [CertStore scopeForCert:cert] : @"unknown";
                if (![scope isEqualToString:@"local"]) [batch addObject:m];
            }
            if (batch.count) [InstallFlow distributeFrom:self items:batch];
            else [InstallFlow distributeFrom:self item:self.lastSignedMetas.firstObject];
        }];
        actOther.enabled = self.lastSignOtherOK;
        [ac addAction:actOther];
        [ac addAction:[UIAlertAction actionWithTitle:[self L:@"完成" en:@"Done"] style:UIAlertActionStyleCancel handler:nil]];
        ac.popoverPresentationController.sourceView = self.signRunButton;
        ac.popoverPresentationController.sourceRect = self.signRunButton.bounds;
        [self presentViewController:ac animated:YES completion:nil];
    });
}

// 本机安装刚签好的包：能装本机的候选只有一个就直接装，多个先让用户选（按证书备注区分）
- (void)installLastSignedLocally {
    NSMutableArray<NSDictionary *> *candidates = [NSMutableArray array];
    for (NSDictionary *m in self.lastSignedMetas) {
        NSDictionary *cert = [m[@"certId"] length] ? [CertStore certWithId:m[@"certId"]] : nil;
        NSString *scope = cert ? [CertStore scopeForCert:cert] : @"unknown";
        if (![scope isEqualToString:@"other"]) [candidates addObject:m];
    }
    if (candidates.count == 0) return;
    if (candidates.count == 1) {
        [InstallFlow installLocalFrom:self item:candidates.firstObject];
        return;
    }
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:[self L:@"选择要安装的包" en:@"Choose the package to install"]
                                                                  message:[self L:@"这批签了多个能装本机的包，选一个安装（其余的在「应用库」里也能装）。" en:@"Several packages from this batch can install here. Pick one (the rest are in Library too)."]
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *m in candidates) {
        NSString *t = [NSString stringWithFormat:@"%@ · %@", m[@"appName"] ?: m[@"fileName"], m[@"certNote"] ?: @""];
        [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [InstallFlow installLocalFrom:self item:m];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:[self L:@"取消" en:@"Cancel"] style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.signRunButton;
    ac.popoverPresentationController.sourceRect = self.signRunButton.bounds;
    [self presentViewController:ac animated:YES completion:nil];
}

// 解析一个 Mach-O（含 fat 多架构）里主程序对 dylib 的加载命令，返回 [{name（精确名）, weak}]（按命令顺序，去重）
- (NSArray<NSDictionary *> *)dylibLoadsInMachO:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!data) return @[];
    const uint8_t *base = (const uint8_t *)data.bytes;
    NSUInteger len = data.length;
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    void (^parseThin)(const uint8_t *, NSUInteger) = ^(const uint8_t *p, NSUInteger size) {
        if (size < 28) return;
        uint32_t magic;
        memcpy(&magic, p, 4);
        NSUInteger headerSize;
        if (magic == 0xfeedfacf) headerSize = 32;      // MH_MAGIC_64（本机小端读法）
        else if (magic == 0xfeedface) headerSize = 28; // MH_MAGIC
        else return;
        if (size < headerSize + 4) return;
        uint32_t ncmds;
        memcpy(&ncmds, p + 16, 4);
        NSUInteger off = headerSize;
        for (uint32_t i = 0; i < ncmds && off + 8 <= size; i++) {
            uint32_t cmd, cmdsize;
            memcpy(&cmd, p + off, 4);
            memcpy(&cmdsize, p + off + 4, 4);
            if (cmdsize < 8 || off + cmdsize > size) break;
            // LOAD_DYLIB=0xC / LOAD_WEAK_DYLIB=0x18|LC_REQ_DYLD=0x80000018 / REEXPORT_DYLIB=0x1F
            if (cmd == 0xC || cmd == 0x80000018 || cmd == 0x18 || cmd == 0x1F) {
                uint32_t nameOff;
                memcpy(&nameOff, p + off + 8, 4);
                if (nameOff < cmdsize) {
                    const char *s = (const char *)(p + off + nameOff);
                    NSUInteger maxLen = cmdsize - nameOff;
                    NSString *name = [[NSString alloc] initWithBytes:s length:strnlen(s, maxLen) encoding:NSUTF8StringEncoding];
                    if (name.length && ![seen containsObject:name]) {
                        [seen addObject:name];
                        [out addObject:@{@"name": name, @"weak": @(cmd == 0x80000018 || cmd == 0x18)}];
                    }
                }
            }
            off += cmdsize;
        }
    };
    if (len >= 8 && base[0] == 0xCA && base[1] == 0xFE && base[2] == 0xBA && base[3] == 0xBE) {
        // fat：大端头
        uint32_t nfat = ((uint32_t)base[4] << 24) | ((uint32_t)base[5] << 16) | ((uint32_t)base[6] << 8) | base[7];
        for (uint32_t i = 0; i < nfat; i++) {
            NSUInteger rec = 8 + (NSUInteger)i * 20;
            if (rec + 20 > len) break;
            uint32_t off = ((uint32_t)base[rec + 8] << 24) | ((uint32_t)base[rec + 9] << 16) | ((uint32_t)base[rec + 10] << 8) | base[rec + 11];
            uint32_t size = ((uint32_t)base[rec + 12] << 24) | ((uint32_t)base[rec + 13] << 16) | ((uint32_t)base[rec + 14] << 8) | base[rec + 15];
            if (off + size <= len && size > 0) parseThin(base + off, size);
        }
    } else {
        parseThin(base, len);
    }
    return out;
}

// 扫描 .app 根目录和 Frameworks/ 里的 dylib，结合主程序加载命令，生成原始插件清单和可编辑列表
- (void)scanPluginsInAppDir:(NSString *)appDir exePath:(NSString *)exePath {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *loads = [self dylibLoadsInMachO:exePath];
    NSMutableDictionary<NSString *, NSMutableArray *> *loadsByBase = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *loadOrder = [NSMutableArray array];
    for (NSDictionary *l in loads) {
        NSString *b = [l[@"name"] lastPathComponent];
        if (!loadsByBase[b]) {
            loadsByBase[b] = [NSMutableArray array];
            [loadOrder addObject:b];
        }
        [loadsByBase[b] addObject:l[@"name"]];
    }
    NSArray<NSString *> *(^dylibsIn)(NSString *) = ^NSArray<NSString *> *(NSString *dir) {
        NSMutableArray *r = [NSMutableArray array];
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            if (![[f.pathExtension lowercaseString] isEqualToString:@"dylib"]) continue;
            // libswift* 是 Swift 运行库（老包随包带，如迅雷的 libswiftContacts/
            // libswiftMediaPlayer/libswiftos），不是插件：不进清单、不挪位置、
            // 不注入加载命令，原样留在原处由系统/框架按需加载。
            if ([[f lowercaseString] hasPrefix:@"libswift"]) continue;
            [r addObject:f];
        }
        return [r sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    };
    // Frameworks 里被包内其他二进制（框架/扩展/其他 dylib）加载命令引用的
    // dylib 是应用自带库（如 libswift*、libffmpeg 等），不是插件：挪到根目录
    // 会断掉 @rpath 引用导致 dyld 闪退。不进清单、原样保留。
    NSMutableSet<NSString *> *referencedByOther = [NSMutableSet set];
    {
        NSDirectoryEnumerator *en = [fm enumeratorAtPath:appDir];
        NSString *rel;
        while ((rel = [en nextObject])) {
            NSDictionary *attrs = [en fileAttributes];
            if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
            NSString *base = rel.lastPathComponent;
            BOOL isDylib = [[base.pathExtension lowercaseString] isEqualToString:@"dylib"];
            BOOL bundleExe = base.pathExtension.length == 0 &&
                ([rel containsString:@".framework/"] || [rel containsString:@".appex/"] ||
                 [rel containsString:@".xctest/"]);
            if (!isDylib && !bundleExe) continue;
            NSString *full = [appDir stringByAppendingPathComponent:rel];
            if ([full isEqualToString:exePath]) continue;
            for (NSDictionary *l in [self dylibLoadsInMachO:full]) {
                NSString *b = [l[@"name"] lastPathComponent];
                if (![b isEqualToString:base]) [referencedByOther addObject:b];
            }
        }
    }
    NSArray *rootFiles = dylibsIn(appDir);
    NSSet *rootSet = [NSSet setWithArray:rootFiles];
    NSMutableArray *orig = [NSMutableArray array];
    // 根目录：先按主程序加载顺序排被加载的，再排没被加载的
    for (NSString *b in loadOrder) {
        if ([rootSet containsObject:b]) {
            [orig addObject:@{@"name": b, @"loc": @"root", @"loads": loadsByBase[b]}];
        }
    }
    for (NSString *f in rootFiles) {
        if (![loadOrder containsObject:f]) {
            [orig addObject:@{@"name": f, @"loc": @"root", @"loads": loadsByBase[f] ?: @[]}];
        }
    }
    for (NSString *f in dylibsIn([appDir stringByAppendingPathComponent:@"Frameworks"])) {
        // 被其他二进制引用且主程序没直接加载的自带库不算插件（见上）
        if (!loadsByBase[f] && [referencedByOther containsObject:f]) continue;
        [orig addObject:@{@"name": f, @"loc": @"fw", @"loads": loadsByBase[f] ?: @[]}];
    }
    self.origPlugins = orig;
    BOOL hostPresent = NO;
    for (NSDictionary *o in orig)
        if ([o[@"name"] caseInsensitiveCompare:@"LoadControl.dylib"] == NSOrderedSame) hostPresent = YES;
    NSMutableArray *entries = [NSMutableArray array];
    for (NSDictionary *o in orig) {
        NSString *method;
        if ([o[@"name"] caseInsensitiveCompare:@"LoadControl.dylib"] == NSOrderedSame) method = @"main";
        else if (hostPresent && [o[@"loc"] isEqualToString:@"fw"] && [o[@"loads"] count] == 0) method = @"lc";
        else method = @"main"; // 默认通过主程序，只有选了通过 LoadControl 才走它
        [entries addObject:[@{@"name": o[@"name"], @"method": method,
                              @"origin": @"ipa"} mutableCopy]];
    }
    // 默认排序：走主程序加载的（含 LoadControl 本体）排前面，其余保持原相对顺序
    NSMutableArray *ordered = [NSMutableArray array];
    for (NSDictionary *e in entries) if ([e[@"method"] isEqualToString:@"main"]) [ordered addObject:e];
    for (NSDictionary *e in entries) if (![e[@"method"] isEqualToString:@"main"]) [ordered addObject:e];
    self.pluginEntries = ordered;
}

// 把插件列表（当前状态）换算成签名方案：哪些注入主程序、哪些放 Frameworks、哪些挪动/删除/摘命令
- (NSDictionary *)currentPluginPlan {
    NSMutableArray *inject = [NSMutableArray array];
    NSMutableArray *frameworks = [NSMutableArray array];
    NSMutableArray *toRoot = [NSMutableArray array];
    NSMutableArray *toFrameworks = [NSMutableArray array];
    NSMutableArray *remove = [NSMutableArray array];
    NSMutableArray *strip = [NSMutableArray array];
    NSMutableArray *warnings = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *libDir = [PluginPickViewController pluginsDir];
    NSMutableDictionary *origByName = [NSMutableDictionary dictionary];
    for (NSDictionary *o in self.origPlugins) origByName[o[@"name"]] = o;

    BOOL needsLC = NO, hasHost = NO;
    NSMutableSet *keptIpaNames = [NSMutableSet set];
    for (NSDictionary *e in self.pluginEntries) {
        // 只有用户明确选了「通过 LoadControl」才需要本体：库里加入的插件选了 lc，
        // 或包内插件被手动改成 lc。包内插件的默认 lc 只是显示分类，不触发补本体
        if ([e[@"method"] isEqualToString:@"lc"] &&
            ([e[@"origin"] isEqualToString:@"lib"] || [e[@"explicit"] boolValue])) needsLC = YES;
        if ([e[@"name"] caseInsensitiveCompare:@"LoadControl.dylib"] == NSOrderedSame) hasHost = YES;
        if ([e[@"origin"] isEqualToString:@"ipa"]) [keptIpaNames addObject:e[@"name"]];
    }
    // IPA 自带但已不在列表里的插件：从包里删掉并摘掉主程序的加载命令
    for (NSDictionary *o in self.origPlugins) {
        if (![keptIpaNames containsObject:o[@"name"]]) {
            [remove addObject:o[@"name"]];
            [strip addObjectsFromArray:o[@"loads"]];
        }
    }
    for (NSDictionary *e in self.pluginEntries) {
        NSString *name = e[@"name"];
        BOOL isMain = [e[@"method"] isEqualToString:@"main"];
        if ([e[@"origin"] isEqualToString:@"lib"]) {
            NSString *p = [libDir stringByAppendingPathComponent:name];
            if (![fm fileExistsAtPath:p]) {
                [warnings addObject:[NSString stringWithFormat:[self L:@"插件 %@ 的文件不见了，已跳过" en:@"Plugin file %@ is missing, skipped"], name]];
                continue;
            }
            if (![PluginPickViewController isMachOFile:p]) {
                [warnings addObject:[NSString stringWithFormat:[self L:@"插件 %@ 不是有效的 Mach-O 文件，已跳过" en:@"Plugin %@ is not a valid Mach-O file, skipped"], name]];
                continue;
            }
            if (isMain) [inject addObject:p]; else [frameworks addObject:p];
        } else {
            NSDictionary *o = origByName[name];
            if (!o) continue;
            BOOL wasFw = [o[@"loc"] isEqualToString:@"fw"];
            BOOL wasLoaded = [o[@"loads"] count] > 0;
            // 包内插件已被主程序加载（不管在根目录还是 Frameworks，如抖音的
            // @executable_path/Frameworks/LoadControl.dylib）：原样保留，不挪位置不摘命令。
            // 之前默认把 Frameworks 里的 LoadControl 挪到根目录重注入，签完打开闪退。
            if (wasLoaded) continue;
            // 默认通过 LoadControl 的（原包自带本体、插件在 Frameworks）且没手动改过：
            // 原样保留由本体加载；默认通过主程序的走下面的注入逻辑
            if (![e[@"explicit"] boolValue] && !isMain) continue;
            if (isMain) {
                // 原来不在主程序直达的位置（在 Frameworks 或没被主程序加载）→ 挪到根目录并加载
                if (wasFw || !wasLoaded) {
                    [toRoot addObject:name];
                    [strip addObjectsFromArray:o[@"loads"]];
                }
            } else {
                // 走 LoadControl：原来在根目录 → 挪进 Frameworks 并摘掉主程序的加载命令
                if (!wasFw) {
                    [toFrameworks addObject:name];
                    [strip addObjectsFromArray:o[@"loads"]];
                }
            }
        }
    }
    // 有插件走 LoadControl 时必须有本体；自带本体被删了就保留它，库里有就自动补，都没有就警告
    if (needsLC && !hasHost) {
        NSDictionary *hostOrig = nil;
        for (NSDictionary *o in self.origPlugins) {
            if ([o[@"name"] caseInsensitiveCompare:@"LoadControl.dylib"] == NSOrderedSame) { hostOrig = o; break; }
        }
        if (hostOrig) {
            [remove removeObject:hostOrig[@"name"]];
            if ([hostOrig[@"loc"] isEqualToString:@"fw"]) {
                [toRoot addObject:hostOrig[@"name"]]; // 挪到根目录加载，旧命令保留在 strip 里摘掉
            } else if ([hostOrig[@"loads"] count] == 0) {
                [toRoot addObject:hostOrig[@"name"]];
            } else {
                [strip removeObjectsInArray:hostOrig[@"loads"]]; // 根目录且已被主程序加载：原样保留
            }
            [warnings addObject:[self L:@"还有插件走 LoadControl 加载，LoadControl 本体已保留" en:@"LoadControl host kept: some plugins still load through it"]];
        } else {
            // IPA 自带没有本体才补：插件库和 app 内置比版本，取高的那份（自带本体永远不动）
            NSString *hostInLib = [libDir stringByAppendingPathComponent:@"LoadControl.dylib"];
            NSString *hostBundled = [[NSBundle mainBundle] pathForResource:@"LoadControl" ofType:@"dylib" inDirectory:@"Bundled"];
            BOOL libExists = [fm fileExistsAtPath:hostInLib];
            if (libExists || hostBundled) {
                NSString *chosen = libExists ? hostInLib : hostBundled;
                NSString *source = libExists ? [self L:@"插件库" en:@"plugin library"] : [self L:@"内置" en:@"bundled"];
                if (libExists && hostBundled) {
                    long long libV = [[PluginPickViewController dylibInfoAtPath:hostInLib][@"versionValue"] longLongValue];
                    long long bunV = [[PluginPickViewController dylibInfoAtPath:hostBundled][@"versionValue"] longLongValue];
                    if (bunV > libV) {
                        chosen = hostBundled;
                        source = [self L:@"内置" en:@"bundled"];
                    }
                }
                [inject addObject:chosen];
                NSString *ver = [PluginPickViewController dylibInfoAtPath:chosen][@"version"];
                [warnings addObject:[NSString stringWithFormat:
                    [self L:@"已自动加入 LoadControl 本体%@（来源：%@，通过主程序）" en:@"LoadControl host%@ added automatically (from %@, via main executable)"],
                    ver ? [@" v" stringByAppendingString:ver] : @"", source]];
            } else {
                [warnings addObject:[self L:@"⚠️ 没有 LoadControl 本体，走 LoadControl 的插件不会被加载（先导入 LoadControl.dylib）" en:@"⚠️ No LoadControl host; plugins set to LoadControl will not load (import LoadControl.dylib first)"]];
            }
        }
    }
    return @{@"inject": inject, @"frameworks": frameworks, @"toRoot": toRoot,
             @"toFrameworks": toFrameworks, @"remove": remove, @"strip": strip,
             @"warnings": warnings};
}

@end
