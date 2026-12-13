#import "ShareDomainConfigViewController.h"
#import "ShareDomainConfig.h"
#import "InstallServer.h"
#import "LogStore.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static BOOL VCUseEn(void){return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"];}
static NSString *VCCL(NSString *zh, NSString *en){return VCUseEn()?en:zh;}

@interface ShareDomainConfigViewController ()<UIDocumentPickerDelegate>
@property (nonatomic, strong) UITextField *domainField,*localField,*tokenIdField,*tokenField;
@property (nonatomic, copy) NSString *chainPEM,*keyPEM;
@property (nonatomic, copy) NSString *chainName,*keyName;
@property (nonatomic, assign) NSInteger picking; // 1=证书链 2=私钥
@property (nonatomic, copy) void (^onSaved)(void);
@end

@implementation ShareDomainConfigViewController
+ (void)presentFrom:(UIViewController *)host importedPEMFiles:(NSArray<NSURL *> *)files{
    ShareDomainConfigViewController *vc=[[ShareDomainConfigViewController alloc]
        initWithStyle:UITableViewStyleInsetGrouped];
    for(NSURL *u in files?:@[]){
        NSString *s=[NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:nil];
        if(!s.length)continue;
        if([s containsString:@"PRIVATE KEY"]){vc.keyPEM=s;vc.keyName=u.lastPathComponent;}
        else if([s containsString:@"BEGIN CERTIFICATE"]){vc.chainPEM=s;vc.chainName=u.lastPathComponent;}
    }
    UINavigationController *nav=[[UINavigationController alloc]initWithRootViewController:vc];
    [host presentViewController:nav animated:YES completion:nil];
}
- (UITextField *)makeField:(NSString *)ph secure:(BOOL)secure{
    UITextField *f=[[UITextField alloc]init];
    f.placeholder=ph;f.secureTextEntry=secure;
    f.autocapitalizationType=UITextAutocapitalizationTypeNone;
    f.autocorrectionType=UITextAutocorrectionTypeNo;
    f.font=[UIFont systemFontOfSize:16];
    f.textAlignment=NSTextAlignmentRight;
    return f;
}
- (void)viewDidLoad{
    [super viewDidLoad];
    self.title=VCCL(@"域名直达配置",@"Domain Sharing");
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(onDone)];
    ShareDomainConfig *cfg=[ShareDomainConfig shared];
    self.domainField=[self makeField:@"example.com" secure:NO];
    self.localField=[self makeField:@"i.example.com" secure:NO];
    self.tokenIdField=[self makeField:@"ID" secure:NO];
    self.tokenIdField.keyboardType=UIKeyboardTypeNumberPad;
    self.tokenField=[self makeField:@"Token" secure:YES];
    if(cfg.hasUserConfig){
        self.domainField.text=cfg.domain;
        self.localField.text=cfg.localHost;
        if(!self.chainName)self.chainName=VCCL(@"已导入（钥匙串）",@"Imported (Keychain)");
        if(!self.keyName)self.keyName=VCCL(@"已导入（钥匙串）",@"Imported (Keychain)");
    }
    [self.domainField addTarget:self action:@selector(domainChanged) forControlEvents:UIControlEventEditingChanged];
}
- (void)domainChanged{
    NSString *d=[self.domainField.text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if(d.length&&!self.localField.text.length)
        self.localField.placeholder=[NSString stringWithFormat:@"i.%@",d];
}
- (void)onDone{[self dismissViewControllerAnimated:YES completion:nil];}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t{return 4;}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{
    return s==0?1:(s==1?2:(s==2?4:2));
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s{
    return @[VCCL(@"状态",@"Status"),VCCL(@"域名",@"Domain"),
             VCCL(@"证书与令牌",@"Certificate & Token"),@""][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{
    if(s==1)return VCCL(@"本机子域名需在 DNS 中解析到 127.0.0.1；分发子域名由应用通过 DNSPod 自动登记。私钥与令牌只存本机钥匙串，绝不上传。",
        @"The local host must resolve to 127.0.0.1 in DNS; share subdomains are registered via DNSPod automatically. The key and token stay in this device's Keychain and are never uploaded.");
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip{
    UITableViewCell *cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    ShareDomainConfig *cfg=[ShareDomainConfig shared];
    if(ip.section==0){
        cell.textLabel.text=cfg.statusText;
        cell.textLabel.numberOfLines=0;
        cell.textLabel.font=[UIFont systemFontOfSize:15];
        if(cfg.certExpiry){
            NSDateFormatter *df=[[NSDateFormatter alloc]init];
            df.dateStyle=NSDateFormatterMediumStyle;df.timeStyle=NSDateFormatterNoStyle;
            cell.detailTextLabel.text=[NSString stringWithFormat:VCCL(@"到期 %@",@"Expires %@"),
                [df stringFromDate:cfg.certExpiry]];
            cell.detailTextLabel.textColor=cfg.expiringSoon?[UIColor systemOrangeColor]:[UIColor secondaryLabelColor];
        }
        cell.selectionStyle=UITableViewCellSelectionStyleNone;
    }else if(ip.section==1){
        cell.textLabel.text=ip.row==0?VCCL(@"分发域名",@"Sharing domain"):VCCL(@"本机子域名",@"Local host");
        UITextField *f=ip.row==0?self.domainField:self.localField;
        cell.accessoryView=f;
        f.frame=CGRectMake(0,0,190,30);
        cell.selectionStyle=UITableViewCellSelectionStyleNone;
    }else if(ip.section==2){
        if(ip.row==0){cell.textLabel.text=VCCL(@"证书链 PEM（fullchain）",@"Chain PEM (fullchain)");
            cell.detailTextLabel.text=self.chainName?:VCCL(@"未导入",@"Not imported");
            cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;}
        else if(ip.row==1){cell.textLabel.text=VCCL(@"私钥 PEM",@"Private key PEM");
            cell.detailTextLabel.text=self.keyName?:VCCL(@"未导入",@"Not imported");
            cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;}
        else{
            cell.textLabel.text=ip.row==2?VCCL(@"DNSPod 令牌 ID",@"DNSPod token ID"):VCCL(@"DNSPod Token",@"DNSPod token");
            UITextField *f=ip.row==2?self.tokenIdField:self.tokenField;
            if(cfg.savedToken.length&&!f.text.length)f.placeholder=VCCL(@"已保存，留空不改",@"Saved; blank = keep");
            cell.accessoryView=f;f.frame=CGRectMake(0,0,170,30);
            cell.selectionStyle=UITableViewCellSelectionStyleNone;
        }
    }else{
        cell.textLabel.textAlignment=NSTextAlignmentCenter;
        if(ip.row==0){cell.textLabel.text=VCCL(@"保存并启用",@"Save & Enable");
            cell.textLabel.textColor=[UIColor systemBlueColor];}
        else{cell.textLabel.text=VCCL(@"清除配置",@"Clear Configuration");
            cell.textLabel.textColor=[UIColor systemRedColor];}
    }
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip{
    [t deselectRowAtIndexPath:ip animated:YES];
    if(ip.section==2&&(ip.row==0||ip.row==1)){
        self.picking=ip.row+1;
        NSMutableArray *types=[NSMutableArray array];
        for(NSString *ext in @[@"pem",@"crt",@"cer",@"key",@"txt"]){
            UTType *ty=[UTType typeWithFilenameExtension:ext];
            if(ty)[types addObject:ty];
        }
        [types addObject:UTTypeData];
        UIDocumentPickerViewController *p=[[UIDocumentPickerViewController alloc]
            initForOpeningContentTypes:types asCopy:YES];
        p.delegate=self;p.allowsMultipleSelection=NO;
        [self presentViewController:p animated:YES completion:nil];
    }else if(ip.section==3&&ip.row==0)[self onSave];
    else if(ip.section==3&&ip.row==1)[self onClear];
}
- (void)documentPicker:(UIDocumentPickerViewController *)p didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls{
    NSURL *u=urls.firstObject;if(!u)return;
    BOOL scoped=[u startAccessingSecurityScopedResource];
    NSString *s=[NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:nil];
    if(scoped)[u stopAccessingSecurityScopedResource];
    if(!s.length){[self alert:VCCL(@"读不到这个文件",@"Couldn't read that file")];return;}
    // 内容自动识别：选错行也能纠正
    if([s containsString:@"PRIVATE KEY"]){self.keyPEM=s;self.keyName=u.lastPathComponent;}
    else if([s containsString:@"BEGIN CERTIFICATE"]){self.chainPEM=s;self.chainName=u.lastPathComponent;}
    else{[self alert:VCCL(@"这个文件里没有 PEM 证书或私钥",@"No PEM certificate or key in that file")];return;}
    [self.tableView reloadData];
}
- (void)alert:(NSString *)msg{
    UIAlertController *a=[UIAlertController alertControllerWithTitle:nil message:msg
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:VCCL(@"好",@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)onSave{
    NSString *tid=[self.tokenIdField.text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *tok=[self.tokenField.text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *token=(tid.length&&tok.length)?[NSString stringWithFormat:@"%@,%@",tid,tok]:nil;
    if((tid.length||tok.length)&&!token){
        [self alert:VCCL(@"DNSPod 令牌的 ID 和 Token 要一起填",@"Enter both the DNSPod token ID and token")];return;}
    NSString *err=nil;
    BOOL ok=[[ShareDomainConfig shared] saveDomain:self.domainField.text
        localHost:self.localField.text chainPEM:self.chainPEM keyPEM:self.keyPEM
        token:token error:&err];
    if(!ok){[self alert:err?:VCCL(@"保存失败",@"Save failed")];return;}
    [[InstallServer shared] stop]; // 下次启动按新配置加载证书
    [LogStore append:VCCL(@"域名直达配置已保存并启用",@"Domain sharing configuration saved and enabled")];
    [self.tableView reloadData];
    [self alert:VCCL(@"已保存并启用。下次分享安装即走域名直达。",
                     @"Saved and enabled. Domain sharing will be used next time.")];
    if(self.onSaved)self.onSaved();
}
- (void)onClear{
    UIAlertController *a=[UIAlertController alertControllerWithTitle:
        VCCL(@"清除域名直达配置？",@"Clear domain sharing configuration?")
        message:VCCL(@"域名、证书、私钥和令牌都会从本机删除，分享安装回退本地 CA 信任流程。",
                     @"The domain, certificate, key and token will be removed from this device; sharing falls back to the local CA trust flow.")
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:VCCL(@"清除",@"Clear")
        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x){
        [[ShareDomainConfig shared] clearUserConfig];
        [[InstallServer shared] stop];
        self.chainPEM=nil;self.keyPEM=nil;self.chainName=nil;self.keyName=nil;
        self.domainField.text=@"";self.localField.text=@"";
        self.tokenIdField.text=@"";self.tokenField.text=@"";
        [LogStore append:VCCL(@"域名直达配置已清除",@"Domain sharing configuration cleared")];
        [self.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:VCCL(@"取消",@"Cancel")
        style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
