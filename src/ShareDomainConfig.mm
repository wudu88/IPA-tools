#import "ShareDomainConfig.h"
#import "ShareConfig.h"
#import <Security/Security.h>
#import <openssl/pem.h>
#import <openssl/x509.h>
#import <openssl/x509v3.h>
#import <openssl/evp.h>
#import <openssl/asn1.h>

static BOOL SDUseEn(void){return [[NSUserDefaults standardUserDefaults] boolForKey:@"useEnglish"];}
static NSString *SDCL(NSString *zh, NSString *en){return SDUseEn()?en:zh;}
static NSString * const kSvc=@"com.du.ipatools.dnspod";
static NSString *KCGet(NSString *acct){
    NSDictionary *q=@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
      (__bridge id)kSecAttrService:kSvc,(__bridge id)kSecAttrAccount:acct,
      (__bridge id)kSecReturnData:@YES,(__bridge id)kSecMatchLimit:(__bridge id)kSecMatchLimitOne};
    CFTypeRef r=NULL;
    if(SecItemCopyMatching((__bridge CFDictionaryRef)q,&r)!=errSecSuccess||!r)return nil;
    NSData *d=(__bridge_transfer NSData*)r;
    return [[NSString alloc]initWithData:d encoding:NSUTF8StringEncoding];
}
static void KCSet(NSString *acct, NSString *val){
    NSDictionary *q=@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
      (__bridge id)kSecAttrService:kSvc,(__bridge id)kSecAttrAccount:acct};
    SecItemDelete((__bridge CFDictionaryRef)q);
    if(!val.length)return;
    NSMutableDictionary *it=[q mutableCopy];
    it[(__bridge id)kSecValueData]=[val dataUsingEncoding:NSUTF8StringEncoding];
    it[(__bridge id)kSecAttrAccessible]=(__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    SecItemAdd((__bridge CFDictionaryRef)it,NULL);
}
static NSString *NormHost(NSString *s){
    s=[[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if([s hasPrefix:@"https://"])s=[s substringFromIndex:8];
    if([s hasPrefix:@"http://"])s=[s substringFromIndex:7];
    NSRange sl=[s rangeOfString:@"/"]; if(sl.location!=NSNotFound)s=[s substringToIndex:sl.location];
    while([s hasSuffix:@"."])s=[s substringToIndex:s.length-1];
    return s;
}
static BOOL ValidDomain(NSString *s){
    if(s.length<4||![s containsString:@"."])return NO;
    NSCharacterSet *bad=[[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-."] invertedSet];
    return [s rangeOfCharacterFromSet:bad].location==NSNotFound && ![s hasPrefix:@"."] && ![s hasPrefix:@"-"];
}

@implementation ShareDomainConfig{
    NSString *_domain,*_localHost,*_statusText;
    BOOL _hasUser,_usingUser,_active;
    NSDate *_expiry;
}
+ (instancetype)shared{static ShareDomainConfig *i;static dispatch_once_t o;
    dispatch_once(&o,^{i=[[ShareDomainConfig alloc]init];[i reload];});return i;}
- (NSString *)domain{return _domain?:@"";}
- (NSString *)localHost{return _localHost?:@"";}
- (BOOL)hasUserConfig{return _hasUser;}
- (BOOL)usingUserConfig{return _usingUser;}
- (BOOL)active{return _active;}
- (NSDate *)certExpiry{return _expiry;}
- (BOOL)expiringSoon{return _expiry && [_expiry timeIntervalSinceNow]<30*86400 && [_expiry timeIntervalSinceNow]>0;}
- (NSString *)statusText{return _statusText?:@"";}
- (NSString *)savedToken{return KCGet(@"token");}
- (void)saveToken:(NSString *)t{KCSet(@"token",t);}

- (void)reload{
    NSUserDefaults *ud=[NSUserDefaults standardUserDefaults];
    NSString *udomain=NormHost([ud stringForKey:@"shareDomain"]?:@"");
    NSString *ulocal=NormHost([ud stringForKey:@"shareLocalHost"]?:@"");
    NSString *chain=KCGet(@"certChain"),*key=KCGet(@"certKey");
    _hasUser=udomain.length>0||chain.length>0||key.length>0;
    _active=NO;_expiry=nil;_usingUser=NO;
    if(_hasUser){
        _usingUser=YES;_domain=udomain;
        _localHost=ulocal.length?ulocal:(udomain.length?[NSString stringWithFormat:@"i.%@",udomain]:@"");
        NSString *err=nil;NSDate *exp=nil;
        if(udomain.length&&chain.length&&key.length&&
           [ShareDomainConfig validateChainPEM:chain keyPEM:key domain:_domain localHost:_localHost expiry:&exp error:&err]){
            _active=YES;_expiry=exp;
            _statusText=self.expiringSoon
              ?SDCL(@"已启用（证书即将到期，请尽快续期）",@"Enabled (certificate expiring soon — renew it)")
              :SDCL(@"已启用",@"Enabled");
        }else{
            _expiry=exp;
            _statusText=[NSString stringWithFormat:SDCL(@"配置未启用：%@。已回退本地 CA 信任流程。",
                @"Not enabled: %@. Falling back to the local CA trust flow."),
                err?:SDCL(@"配置不完整",@"incomplete configuration")];
        }
        return;
    }
    // 开发者回退：编译时域名 + 打包证书
    _domain=kShareDomain?:@"";
    _localHost=kShareLocalHost.length?kShareLocalHost:(_domain.length?[NSString stringWithFormat:@"i.%@",_domain]:@"");
    NSString *cp=[[NSBundle mainBundle]pathForResource:@"install_fullchain" ofType:@"pem"];
    NSString *kp=[[NSBundle mainBundle]pathForResource:@"install_key" ofType:@"pem"];
    if(_domain.length&&cp&&kp){
        NSString *chain=[NSString stringWithContentsOfFile:cp encoding:NSUTF8StringEncoding error:nil];
        NSString *key=[NSString stringWithContentsOfFile:kp encoding:NSUTF8StringEncoding error:nil];
        NSString *err=nil;NSDate *exp=nil;
        if(chain.length&&key.length&&
           [ShareDomainConfig validateChainPEM:chain keyPEM:key domain:_domain localHost:_localHost expiry:&exp error:&err]){
            _active=YES;_expiry=exp;
            _statusText=self.expiringSoon
              ?SDCL(@"已启用（内置证书即将到期）",@"Enabled (bundled certificate expiring soon)")
              :SDCL(@"已启用（内置配置）",@"Enabled (bundled configuration)");
            return;
        }
        _expiry=exp;
        _statusText=[NSString stringWithFormat:SDCL(@"内置证书未启用：%@。已回退本地 CA 信任流程。",
            @"Bundled certificate not enabled: %@. Falling back to the local CA trust flow."),
            err?:SDCL(@"配置不完整",@"incomplete configuration")];
        return;
    }
    _statusText=SDCL(@"未配置：分享安装走本地 CA 信任流程。配置后对方扫码即可直接安装。",
                     @"Not configured: sharing uses the local CA trust flow. Configure it for scan-and-install.");
}

- (NSString *)effectiveCertPEM{
    if(!_active)return nil;
    NSString *chain=nil,*key=nil;
    if(_usingUser){chain=KCGet(@"certChain");key=KCGet(@"certKey");}
    else{
        NSString *cp=[[NSBundle mainBundle]pathForResource:@"install_fullchain" ofType:@"pem"];
        NSString *kp=[[NSBundle mainBundle]pathForResource:@"install_key" ofType:@"pem"];
        chain=cp?[NSString stringWithContentsOfFile:cp encoding:NSUTF8StringEncoding error:nil]:nil;
        key=kp?[NSString stringWithContentsOfFile:kp encoding:NSUTF8StringEncoding error:nil]:nil;
    }
    if(!chain.length||!key.length)return nil;
    NSCharacterSet *ws=[NSCharacterSet whitespaceAndNewlineCharacterSet];
    return [NSString stringWithFormat:@"%@\n%@\n",
        [chain stringByTrimmingCharactersInSet:ws],[key stringByTrimmingCharactersInSet:ws]];
}

- (BOOL)saveDomain:(NSString *)domain localHost:(NSString *)localHost
         chainPEM:(NSString *)chainPEM keyPEM:(NSString *)keyPEM
            token:(NSString *)token error:(NSString **)error{
    domain=NormHost(domain?:@"");localHost=NormHost(localHost?:@"");
    if(!localHost.length&&domain.length)localHost=[NSString stringWithFormat:@"i.%@",domain];
    if(!ValidDomain(domain)){
        if(error)*error=SDCL(@"分发域名格式不正确（例如 example.com）",@"Invalid sharing domain (e.g. example.com)");
        return NO;
    }
    if(!ValidDomain(localHost)||![localHost hasSuffix:[@"." stringByAppendingString:domain]]){
        if(error)*error=SDCL(@"本机子域名必须是分发域名下的子域名（例如 i.example.com），并在 DNS 中解析到 127.0.0.1",
                             @"The local host must be a subdomain of the sharing domain (e.g. i.example.com) resolving to 127.0.0.1 in DNS");
        return NO;
    }
    // 允许只改域名/令牌时沿用已存证书
    if(!chainPEM.length)chainPEM=KCGet(@"certChain");
    if(!keyPEM.length)keyPEM=KCGet(@"certKey");
    if(!chainPEM.length||!keyPEM.length){
        if(error)*error=SDCL(@"请导入证书链 PEM 和私钥 PEM",@"Please import the certificate chain PEM and private key PEM");
        return NO;
    }
    NSDate *exp=nil;NSString *err=nil;
    if(![ShareDomainConfig validateChainPEM:chainPEM keyPEM:keyPEM domain:domain localHost:localHost expiry:&exp error:&err]){
        if(error)*error=err;return NO;
    }
    NSUserDefaults *ud=[NSUserDefaults standardUserDefaults];
    [ud setObject:domain forKey:@"shareDomain"];
    [ud setObject:localHost forKey:@"shareLocalHost"];
    KCSet(@"certChain",chainPEM);KCSet(@"certKey",keyPEM);
    if(token.length)KCSet(@"token",token);
    [self reload];
    return _active;
}
- (void)clearUserConfig{
    NSUserDefaults *ud=[NSUserDefaults standardUserDefaults];
    [ud removeObjectForKey:@"shareDomain"];[ud removeObjectForKey:@"shareLocalHost"];
    KCSet(@"certChain",nil);KCSet(@"certKey",nil);KCSet(@"token",nil);
    [self reload];
}

+ (BOOL)validateChainPEM:(NSString *)chainPEM keyPEM:(NSString *)keyPEM
                  domain:(NSString *)domain localHost:(NSString *)localHost
                  expiry:(NSDate **)expiry error:(NSString **)error{
    domain=NormHost(domain?:@"");localHost=NormHost(localHost?:@"");
    BIO *bio=BIO_new_mem_buf(chainPEM.UTF8String,-1);
    NSMutableArray *certs=[NSMutableArray array];
    X509 *c=NULL;
    while((c=PEM_read_bio_X509(bio,NULL,NULL,NULL))!=NULL)[certs addObject:[NSValue valueWithPointer:c]];
    BIO_free(bio);
    if(!certs.count){
        if(error)*error=SDCL(@"证书链 PEM 里没有可解析的证书",@"No parseable certificate in the chain PEM");
        return NO;
    }
    BIO *kb=BIO_new_mem_buf(keyPEM.UTF8String,-1);
    EVP_PKEY *key=PEM_read_bio_PrivateKey(kb,NULL,NULL,NULL);
    BIO_free(kb);
    BOOL ok=NO;NSString *err=nil;
    X509 *leaf=(X509*)[certs[0] pointerValue];
    // 到期日（先取出，过期也展示）
    const ASN1_TIME *na=X509_get0_notAfter(leaf);
    struct tm tmv;memset(&tmv,0,sizeof(tmv));
    if(na&&ASN1_TIME_to_tm(na,&tmv)){
        time_t t=timegm(&tmv);
        if(expiry&&t>0)*expiry=[NSDate dateWithTimeIntervalSince1970:t];
    }
    do{
        if(!key){err=SDCL(@"私钥 PEM 无法解析（需未加密私钥）",@"Private key PEM can't be parsed (unencrypted key required)");break;}
        if(X509_check_private_key(leaf,key)!=1){
            err=SDCL(@"私钥与证书不匹配",@"Private key does not match the certificate");break;}
        // SAN 覆盖
        NSMutableArray<NSString*> *sans=[NSMutableArray array];
        GENERAL_NAMES *gn=(GENERAL_NAMES*)X509_get_ext_d2i(leaf,NID_subject_alt_name,NULL,NULL);
        if(gn){
            for(int i=0;i<sk_GENERAL_NAME_num(gn);i++){
                GENERAL_NAME *g=sk_GENERAL_NAME_value(gn,i);
                if(g->type==GEN_DNS){
                    const unsigned char *s=ASN1_STRING_get0_data(g->d.dNSName);
                    int len=ASN1_STRING_length(g->d.dNSName);
                    if(s&&len>0)[sans addObject:[[NSString alloc]initWithBytes:s length:len encoding:NSUTF8StringEncoding]];
                }
            }
            GENERAL_NAMES_free(gn);
        }
        NSString *wild=[NSString stringWithFormat:@"*.%@",domain];
        BOOL coverWild=NO,coverLocal=NO;
        for(NSString *n in sans){
            NSString *ln=[n lowercaseString];
            if([ln isEqualToString:wild])coverWild=YES;
            if([ln isEqualToString:localHost])coverLocal=YES;
            if([ln hasPrefix:@"*."]){
                NSString *suffix=[ln substringFromIndex:1]; // .domain
                if([localHost hasSuffix:suffix]){
                    NSString *head=[localHost substringToIndex:localHost.length-suffix.length];
                    if(head.length&&![head containsString:@"."])coverLocal=YES;
                }
            }
        }
        if(!coverWild){
            err=[NSString stringWithFormat:SDCL(@"证书未覆盖通配域名 %@（SAN：%@）",
                @"Certificate does not cover wildcard %@ (SAN: %@)"),wild,
                sans.count?[sans componentsJoinedByString:@", "]:SDCL(@"无",@"none")];break;}
        if(!coverLocal){
            err=[NSString stringWithFormat:SDCL(@"证书未覆盖本机子域名 %@",@"Certificate does not cover local host %@"),localHost];break;}
        // 有效期
        if(X509_cmp_current_time(X509_get0_notBefore(leaf))>0){
            err=SDCL(@"证书尚未生效",@"Certificate is not yet valid");break;}
        if(X509_cmp_current_time(X509_get0_notAfter(leaf))<0){
            err=SDCL(@"证书已过期",@"Certificate has expired");break;}
        // 链完整：至少叶子+中间证书，且逐级签名相连
        if(certs.count<2){
            err=SDCL(@"证书链不完整：缺少中间证书（请导入 fullchain）",
                     @"Incomplete chain: intermediate certificate missing (import the fullchain)");break;}
        BOOL chainOK=YES;
        for(NSUInteger i=0;i+1<certs.count;i++){
            X509 *cur=(X509*)[certs[i] pointerValue],*iss=(X509*)[certs[i+1] pointerValue];
            if(X509_NAME_cmp(X509_get_issuer_name(cur),X509_get_subject_name(iss))!=0||
               X509_verify(cur,X509_get_pubkey(iss))!=1){chainOK=NO;break;}
        }
        if(!chainOK){
            err=SDCL(@"证书链不完整或顺序不对（应为叶子证书在前、中间证书在后）",
                     @"Chain is incomplete or out of order (leaf first, then intermediates)");break;}
        ok=YES;
    }while(0);
    if(key)EVP_PKEY_free(key);
    for(NSValue *v in certs)X509_free((X509*)[v pointerValue]);
    if(!ok&&error)*error=err;
    return ok;
}
@end
