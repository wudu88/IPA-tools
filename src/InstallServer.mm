// InstallServer：应用内 CA + 本地/局域网 OTA 安装服务（实现说明见 InstallServer.h）
#import "InstallServer.h"
#import "SignedStore.h"
#import "LogStore.h"
#import "ShareConfig.h"
#import <openssl/evp.h>
#import <openssl/x509.h>
#import <openssl/x509v3.h>
#import <openssl/pem.h>
#import <openssl/rand.h>
#import <openssl/ssl.h>
#import <openssl/err.h>
#import <sys/socket.h>
#import <sys/time.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <poll.h>
#import <signal.h>
#import <unistd.h>
#import <fcntl.h>
#import <string>
#import <vector>

static const int kHTTPPort = 18080;
static const int kHTTPSPort = 18443;

static NSString *XMLEscape(NSString *s) {
    if (!s) return @"";
    s = [s stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    s = [s stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    s = [s stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
    return s;
}
static NSString *HTMLEscape(NSString *s) { return XMLEscape(s); }

static BOOL AddExtension(X509 *x, X509V3_CTX *ctx, int nid, const char *value) {
    X509_EXTENSION *ext = X509V3_EXT_conf_nid(NULL, ctx, nid, value);
    if (!ext) return NO;
    BOOL ok = X509_add_ext(x, ext, -1) == 1;
    X509_EXTENSION_free(ext);
    return ok;
}

@interface InstallServer () {
    EVP_PKEY *_caKey;
    X509 *_caCert;
    SSL_CTX *_sslCtx;
    SSL_CTX *_sslCtxPub;
    int _httpFd;
    int _httpsFd;
    BOOL _stopFlag;
    int _acceptGen;
    NSString *_token;
    NSString *_lanIP;
    NSMutableDictionary<NSString *, NSMutableDictionary *> *_stats; // pid -> {served, started}
    NSLock *_statsLock;
}
@property (nonatomic, readwrite) BOOL running;
@property (nonatomic, readwrite) BOOL publicCertActive;
- (SSL_CTX *)ctxForServerName:(const char *)name;
@end

// 按 SNI 选证书：*.example.com（自备通配符证书）（本机域名直装）用内置公网证书，其余（按 IP 访问的分发）保留本地 CA 证书
static int SniSelectCert(SSL *ssl, int *ad, void *arg) {
    InstallServer *srv = (__bridge InstallServer *)arg;
    const char *name = SSL_get_servername(ssl, TLSEXT_NAMETYPE_host_name);
    SSL_CTX *ctx = [srv ctxForServerName:name];
    if (ctx) SSL_set_SSL_CTX(ssl, ctx);
    return SSL_TLSEXT_ERR_OK;
}

@implementation InstallServer

+ (instancetype)shared {
    static InstallServer *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[InstallServer alloc] init]; });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _httpFd = -1;
        _httpsFd = -1;
        _stats = [NSMutableDictionary dictionary];
        _statsLock = [[NSLock alloc] init];
    }
    return self;
}

- (NSString *)sessionToken { return _token; }

#pragma mark - 目录

+ (NSString *)caDir { // CA 要跨启动保留（信任一次长期有效），放文稿
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [docs stringByAppendingPathComponent:@"InstallCA"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}
+ (NSString *)certWorkDir { // 服务器证书按 IP 现签，放缓存区即可
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [[caches stringByAppendingPathComponent:@"IPACache"] stringByAppendingPathComponent:@"server"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

#pragma mark - CA 与服务器证书

- (BOOL)loadOrCreateCA {
    if (_caCert && _caKey) return YES;
    NSString *path = [[InstallServer caDir] stringByAppendingPathComponent:@"ca.pem"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
        FILE *f = fopen(path.UTF8String, "r");
        if (f) {
            X509 *c = PEM_read_X509(f, NULL, NULL, NULL);
            EVP_PKEY *k = PEM_read_PrivateKey(f, NULL, NULL, NULL);
            fclose(f);
            if (c && k) { _caCert = c; _caKey = k; return YES; }
            if (c) X509_free(c);
            if (k) EVP_PKEY_free(k);
        }
    }
    // 生成新的本地 CA：RSA 2048，自签，CA:TRUE，有效期 10 年
    EVP_PKEY *key = EVP_PKEY_Q_keygen(NULL, NULL, "RSA", (size_t)2048);
    if (!key) return NO;
    X509 *x = X509_new();
    if (!x) { EVP_PKEY_free(key); return NO; }
    unsigned char serialBytes[16];
    RAND_bytes(serialBytes, sizeof(serialBytes));
    serialBytes[0] &= 0x7F;
    if (serialBytes[0] == 0) serialBytes[0] = 1;
    BIGNUM *bn = BN_bin2bn(serialBytes, sizeof(serialBytes), NULL);
    BN_to_ASN1_INTEGER(bn, X509_get_serialNumber(x));
    BN_free(bn);
    X509_set_version(x, 2);
    X509_NAME *name = X509_get_subject_name(x);
    X509_NAME_add_entry_by_txt(name, "CN", MBSTRING_ASC, (const unsigned char *)"IPA Tools Local CA", -1, -1, 0);
    X509_NAME_add_entry_by_txt(name, "O", MBSTRING_ASC, (const unsigned char *)"IPA Tools", -1, -1, 0);
    X509_set_issuer_name(x, name);
    X509_gmtime_adj(X509_get_notBefore(x), -86400);
    X509_gmtime_adj(X509_get_notAfter(x), 3650L * 86400);
    X509_set_pubkey(x, key);
    X509V3_CTX v3ctx;
    X509V3_set_ctx(&v3ctx, x, x, NULL, NULL, 0);
    AddExtension(x, &v3ctx, NID_basic_constraints, "critical,CA:TRUE");
    AddExtension(x, &v3ctx, NID_key_usage, "critical,keyCertSign,cRLSign");
    AddExtension(x, &v3ctx, NID_subject_key_identifier, "hash");
    if (X509_sign(x, key, EVP_sha256()) == 0) { X509_free(x); EVP_PKEY_free(key); return NO; }
    FILE *f = fopen(path.UTF8String, "w");
    if (!f) { X509_free(x); EVP_PKEY_free(key); return NO; }
    PEM_write_X509(f, x);
    PEM_write_PrivateKey(f, key, NULL, NULL, 0, NULL, NULL);
    fclose(f);
    _caCert = x;
    _caKey = key;
    return YES;
}

- (SSL_CTX *)ctxForServerName:(const char *)name {
    if (!_sslCtxPub || !name) return nil;
    NSString *host = [NSString stringWithUTF8String:name];
    if (!kShareDomain.length) return nil;
    return [host hasSuffix:[@"." stringByAppendingString:kShareDomain]] ? _sslCtxPub : nil;
}

// 内置公网证书（*.example.com（自备通配符证书），Let's Encrypt）：i.example.com 的解析指向 127.0.0.1，
// 系统原生信任公网 CA，本机安装零设置。证书+私钥打包在 app 资源里，拼成一个 PEM 供 OpenSSL 加载
- (NSString *)prepareBundledCert {
    NSString *chainPath = [[NSBundle mainBundle] pathForResource:@"install_fullchain" ofType:@"pem"];
    NSString *keyPath = [[NSBundle mainBundle] pathForResource:@"install_key" ofType:@"pem"];
    if (!chainPath || !keyPath) return nil;
    NSString *chain = [NSString stringWithContentsOfFile:chainPath encoding:NSUTF8StringEncoding error:nil];
    NSString *key = [NSString stringWithContentsOfFile:keyPath encoding:NSUTF8StringEncoding error:nil];
    if (!chain.length || !key.length) return nil;
    NSString *pem = [[[chain stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                        stringByAppendingString:@"\n"]
                       stringByAppendingString:[key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
    pem = [pem stringByAppendingString:@"\n"];
    NSString *pemPath = [[InstallServer certWorkDir] stringByAppendingPathComponent:@"server_pub.pem"];
    return [pem writeToFile:pemPath atomically:YES encoding:NSUTF8StringEncoding error:nil] ? pemPath : nil;
}

// 按当前地址签发服务器证书：SAN 覆盖 127.0.0.1 / 当前局域网 IP / localhost
- (BOOL)mintServerCert {
    NSString *dir = [InstallServer certWorkDir];
    NSString *pemPath = [dir stringByAppendingPathComponent:@"server.pem"];
    EVP_PKEY *key = EVP_PKEY_Q_keygen(NULL, NULL, "RSA", (size_t)2048);
    if (!key) return NO;
    X509 *x = X509_new();
    if (!x) { EVP_PKEY_free(key); return NO; }
    unsigned char serialBytes[16];
    RAND_bytes(serialBytes, sizeof(serialBytes));
    serialBytes[0] &= 0x7F;
    if (serialBytes[0] == 0) serialBytes[0] = 1;
    BIGNUM *bn = BN_bin2bn(serialBytes, sizeof(serialBytes), NULL);
    BN_to_ASN1_INTEGER(bn, X509_get_serialNumber(x));
    BN_free(bn);
    X509_set_version(x, 2);
    X509_NAME *name = X509_get_subject_name(x);
    NSString *cn = _lanIP ?: @"localhost";
    X509_NAME_add_entry_by_txt(name, "CN", MBSTRING_ASC, (const unsigned char *)cn.UTF8String, -1, -1, 0);
    X509_set_issuer_name(x, X509_get_subject_name(_caCert));
    X509_gmtime_adj(X509_get_notBefore(x), -3600);
    X509_gmtime_adj(X509_get_notAfter(x), 800L * 86400);
    X509_set_pubkey(x, key);
    X509V3_CTX v3ctx;
    X509V3_set_ctx(&v3ctx, _caCert, x, NULL, NULL, 0);
    AddExtension(x, &v3ctx, NID_basic_constraints, "critical,CA:FALSE");
    AddExtension(x, &v3ctx, NID_key_usage, "critical,digitalSignature,keyEncipherment");
    AddExtension(x, &v3ctx, NID_ext_key_usage, "serverAuth");
    AddExtension(x, &v3ctx, NID_subject_key_identifier, "hash");
    AddExtension(x, &v3ctx, NID_authority_key_identifier, "keyid:always");
    NSMutableString *san = [NSMutableString stringWithString:@"IP:127.0.0.1,DNS:localhost"];
    if (_lanIP) [san appendFormat:@",IP:%@", _lanIP];
    AddExtension(x, &v3ctx, NID_subject_alt_name, san.UTF8String);
    if (X509_sign(x, _caKey, EVP_sha256()) == 0) { X509_free(x); EVP_PKEY_free(key); return NO; }
    FILE *f = fopen(pemPath.UTF8String, "w");
    if (!f) { X509_free(x); EVP_PKEY_free(key); return NO; }
    PEM_write_X509(f, x);
    PEM_write_PrivateKey(f, key, NULL, NULL, 0, NULL, NULL);
    PEM_write_X509(f, _caCert); // 链：叶子 + CA
    fclose(f);
    X509_free(x);
    EVP_PKEY_free(key);
    return YES;
}

- (NSData *)caProfileData {
    if (![self loadOrCreateCA]) return [NSData data];
    // CA 证书 DER → base64，装进 RootCertificate 描述文件
    int len = i2d_X509(_caCert, NULL);
    if (len <= 0) return [NSData data];
    std::vector<unsigned char> der(len);
    unsigned char *p = der.data();
    i2d_X509(_caCert, &p);
    NSData *derData = [NSData dataWithBytes:der.data() length:len];
    NSString *b64 = [derData base64EncodedStringWithOptions:NSDataBase64Encoding76CharacterLineLength |
                     NSDataBase64EncodingEndLineWithLineFeed];
    NSString *caUUID = [[NSUUID UUID] UUIDString];
    NSString *topUUID = [[NSUUID UUID] UUIDString];
    NSString *xml = [NSString stringWithFormat:
        @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
        "<plist version=\"1.0\">\n<dict>\n"
        "\t<key>PayloadContent</key>\n\t<array>\n\t<dict>\n"
        "\t\t<key>PayloadCertificateFileName</key>\n\t\t<string>IPAToolsCA.cer</string>\n"
        "\t\t<key>PayloadContent</key>\n\t\t<data>\n%@\t\t</data>\n"
        "\t\t<key>PayloadDescription</key>\n\t\t<string>IPA工具的本地安装证书颁发机构</string>\n"
        "\t\t<key>PayloadDisplayName</key>\n\t\t<string>IPA Tools Local CA</string>\n"
        "\t\t<key>PayloadIdentifier</key>\n\t\t<string>com.du.ipatools.ca.cert</string>\n"
        "\t\t<key>PayloadType</key>\n\t\t<string>com.apple.security.root</string>\n"
        "\t\t<key>PayloadUUID</key>\n\t\t<string>%@</string>\n"
        "\t\t<key>PayloadVersion</key>\n\t\t<integer>1</integer>\n"
        "\t</dict>\n\t</array>\n"
        "\t<key>PayloadDescription</key>\n\t<string>用于本机/局域网安装 IPA 的本地信任证书，只需安装一次。</string>\n"
        "\t<key>PayloadDisplayName</key>\n\t<string>IPA工具 安装信任证书</string>\n"
        "\t<key>PayloadIdentifier</key>\n\t<string>com.du.ipatools.ca</string>\n"
        "\t<key>PayloadOrganization</key>\n\t<string>IPA Tools</string>\n"
        "\t<key>PayloadType</key>\n\t<string>Configuration</string>\n"
        "\t<key>PayloadUUID</key>\n\t<string>%@</string>\n"
        "\t<key>PayloadVersion</key>\n\t<integer>1</integer>\n"
        "</dict>\n</plist>\n", b64, caUUID, topUUID];
    return [xml dataUsingEncoding:NSUTF8StringEncoding];
}

#pragma mark - 网络地址

- (NSString *)lanIP {
    NSString *fallback = nil;
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0) return nil;
    for (struct ifaddrs *it = list; it; it = it->ifa_next) {
        if (!it->ifa_addr || it->ifa_addr->sa_family != AF_INET) continue;
        if (!(it->ifa_flags & IFF_UP) || (it->ifa_flags & IFF_LOOPBACK)) continue;
        NSString *name = [NSString stringWithUTF8String:it->ifa_name];
        char buf[INET_ADDRSTRLEN] = {0};
        inet_ntop(AF_INET, &((struct sockaddr_in *)it->ifa_addr)->sin_addr, buf, sizeof(buf));
        NSString *ip = [NSString stringWithUTF8String:buf];
        if ([name isEqualToString:@"en0"]) { freeifaddrs(list); return ip; }
        if (!fallback && ([name hasPrefix:@"bridge"] || [name isEqualToString:@"en1"])) fallback = ip;
    }
    freeifaddrs(list);
    return fallback;
}

- (NSString *)hotspotIP {
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0) return nil;
    NSString *found = nil;
    for (struct ifaddrs *it = list; it; it = it->ifa_next) {
        if (!it->ifa_addr || it->ifa_addr->sa_family != AF_INET) continue;
        if (!(it->ifa_flags & IFF_UP) || (it->ifa_flags & IFF_LOOPBACK)) continue;
        NSString *name = [NSString stringWithUTF8String:it->ifa_name];
        if (![name hasPrefix:@"bridge"]) continue;
        char buf[INET_ADDRSTRLEN] = {0};
        inet_ntop(AF_INET, &((struct sockaddr_in *)it->ifa_addr)->sin_addr, buf, sizeof(buf));
        found = [NSString stringWithUTF8String:buf];
        break;
    }
    freeifaddrs(list);
    return found;
}

- (NSString *)wifiIP {
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0) return nil;
    NSString *found = nil;
    for (struct ifaddrs *it = list; it; it = it->ifa_next) {
        if (!it->ifa_addr || it->ifa_addr->sa_family != AF_INET) continue;
        if (!(it->ifa_flags & IFF_UP) || (it->ifa_flags & IFF_LOOPBACK)) continue;
        if (strcmp(it->ifa_name, "en0") != 0) continue;
        char buf[INET_ADDRSTRLEN] = {0};
        inet_ntop(AF_INET, &((struct sockaddr_in *)it->ifa_addr)->sin_addr, buf, sizeof(buf));
        found = [NSString stringWithUTF8String:buf];
        break;
    }
    freeifaddrs(list);
    return found;
}

- (NSString *)httpLandingURL {
    return [NSString stringWithFormat:@"http://%@:%d/t/%@/", _lanIP ?: @"127.0.0.1", kHTTPPort, _token ?: @""];
}
- (NSString *)httpsBaseURL {
    return [NSString stringWithFormat:@"https://%@:%d/t/%@", _lanIP ?: @"127.0.0.1", kHTTPSPort, _token ?: @""];
}
- (NSString *)localManifestURLForPackage:(NSString *)pid {
    // 公网证书模式走域名（i.example.com 解析到 127.0.0.1，证书对得上、系统原生信任）；
    // 回退模式仍走 127.0.0.1 + 本地 CA 信任
    NSString *host = (_publicCertActive && kShareLocalHost.length) ? kShareLocalHost : @"127.0.0.1";
    return [NSString stringWithFormat:@"https://%@:%d/t/%@/manifest/%@.plist", host, kHTTPSPort, _token ?: @"", pid];
}

#pragma mark - 下载统计

- (void)resetStatsForPackage:(NSString *)pid {
    [_statsLock lock];
    _stats[pid] = [@{@"served": @0, @"started": @NO} mutableCopy];
    [_statsLock unlock];
}
- (BOOL)downloadStartedForPackage:(NSString *)pid {
    [_statsLock lock];
    BOOL v = [_stats[pid][@"started"] boolValue];
    [_statsLock unlock];
    return v;
}
- (BOOL)manifestRequestedForPackage:(NSString *)pid {
    [_statsLock lock];
    BOOL v = [_stats[pid][@"manifest"] boolValue];
    [_statsLock unlock];
    return v;
}
- (void)noteManifestForPackage:(NSString *)pid {
    [_statsLock lock];
    NSMutableDictionary *d = _stats[pid];
    if (!d) { d = [@{@"served": @0, @"started": @NO} mutableCopy]; _stats[pid] = d; }
    d[@"manifest"] = @YES;
    d[@"at"] = @([NSDate timeIntervalSinceReferenceDate]);
    [_statsLock unlock];
}
- (long long)servedBytesForPackage:(NSString *)pid {
    [_statsLock lock];
    long long v = [_stats[pid][@"served"] longLongValue];
    [_statsLock unlock];
    return v;
}
- (void)noteServedForPackage:(NSString *)pid bytes:(long long)n started:(BOOL)started {
    [_statsLock lock];
    NSMutableDictionary *d = _stats[pid];
    if (!d) { d = [@{@"served": @0, @"started": @NO} mutableCopy]; _stats[pid] = d; }
    if (started) d[@"started"] = @YES;
    d[@"served"] = @([d[@"served"] longLongValue] + n);
    d[@"at"] = @([NSDate timeIntervalSinceReferenceDate]);
    [_statsLock unlock];
}
- (NSTimeInterval)lastActivityForPackage:(NSString *)pid {
    [_statsLock lock];
    NSTimeInterval v = [_stats[pid][@"at"] doubleValue];
    [_statsLock unlock];
    return v;
}

#pragma mark - 包清单

// 当前可安装的包：已处理里 signed=YES 且文件还在的，按时间倒序
- (NSArray<NSDictionary *> *)installablePackages {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *m in [SignedStore allSigned]) {
        if (m[@"signed"] && ![m[@"signed"] boolValue]) continue;
        NSString *path = [SignedStore filePathForSigned:m];
        if (path && [[NSFileManager defaultManager] fileExistsAtPath:path]) [out addObject:m];
    }
    return out;
}
- (NSDictionary *)packageWithId:(NSString *)pid {
    for (NSDictionary *m in [self installablePackages]) {
        if ([m[@"id"] isEqualToString:pid]) return m;
    }
    return nil;
}

#pragma mark - 服务器启停

static int MakeListener(int port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = INADDR_ANY;
    addr.sin_port = htons(port);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, 16) != 0) {
        close(fd);
        return -1;
    }
    return fd;
}

- (BOOL)start {
    if (self.running) {
        // 偶发不出弹窗的一类原因：app 进过后台/被系统回收后监听 socket 已失效，
        // 但 running 仍为 YES，旧逻辑直接返回成功、系统取不到清单就静默无弹窗。
        // 这里校验监听 fd 还活着，死了就清状态走完整重启
        if (_httpFd >= 0 && _httpsFd >= 0 && fcntl(_httpFd, F_GETFD) != -1 && fcntl(_httpsFd, F_GETFD) != -1) return YES;
        [LogStore append:@"安装服务监听已失效，自动重启"];
        _stopFlag = YES;
        if (_httpFd >= 0) close(_httpFd);
        if (_httpsFd >= 0) close(_httpsFd);
        _httpFd = _httpsFd = -1;
        self.running = NO;
    }
    // 关键：忽略 SIGPIPE。系统安装器会频繁主动断开/重置连接（清单连接、探测连接、下载重试），
    // 往已断开的 socket 写数据默认会发 SIGPIPE 直接杀掉整个进程——4.1.0 真机上点确认后
    // app 闪退、桌面图标卡「等待中」就是这个原因。忽略后写失败只返回错误，连接干净关闭即可
    signal(SIGPIPE, SIG_IGN);
    if (![self loadOrCreateCA]) return NO;
    _lanIP = [self lanIP];
    if (![self mintServerCert]) return NO;
    unsigned char tb[6];
    RAND_bytes(tb, sizeof(tb));
    NSMutableString *tok = [NSMutableString string];
    for (int i = 0; i < 6; i++) [tok appendFormat:@"%02x", tb[i]];
    _token = [tok copy];

    NSString *pemPath = [[InstallServer certWorkDir] stringByAppendingPathComponent:@"server.pem"];
    SSL_CTX *ctx = SSL_CTX_new(TLS_server_method());
    if (!ctx) return NO;
    SSL_CTX_set_min_proto_version(ctx, TLS1_2_VERSION);
    if (SSL_CTX_use_certificate_chain_file(ctx, pemPath.UTF8String) != 1 ||
        SSL_CTX_use_PrivateKey_file(ctx, pemPath.UTF8String, SSL_FILETYPE_PEM) != 1) {
        SSL_CTX_free(ctx);
        return NO;
    }
    _sslCtx = ctx;
    // 内置公网证书（有就启用）：与本地 CA 证书按 SNI 分流，互不影响
    _publicCertActive = NO;
    _sslCtxPub = NULL;
    NSString *pubPem = [self prepareBundledCert];
    if (pubPem) {
        SSL_CTX *pctx = SSL_CTX_new(TLS_server_method());
        if (pctx) {
            SSL_CTX_set_min_proto_version(pctx, TLS1_2_VERSION);
            if (SSL_CTX_use_certificate_chain_file(pctx, pubPem.UTF8String) == 1 &&
                SSL_CTX_use_PrivateKey_file(pctx, pubPem.UTF8String, SSL_FILETYPE_PEM) == 1) {
                _sslCtxPub = pctx;
                _publicCertActive = YES;
            } else {
                SSL_CTX_free(pctx);
            }
        }
    }
    if (_sslCtxPub) {
        SSL_CTX_set_tlsext_servername_callback(_sslCtx, SniSelectCert);
        SSL_CTX_set_tlsext_servername_arg(_sslCtx, (__bridge void *)self);
    }
    _httpFd = MakeListener(kHTTPPort);
    _httpsFd = MakeListener(kHTTPSPort);
    if (_httpFd < 0 || _httpsFd < 0) {
        if (_httpFd >= 0) close(_httpFd);
        if (_httpsFd >= 0) close(_httpsFd);
        _httpFd = _httpsFd = -1;
        return NO;
    }
    _stopFlag = NO;
    self.running = YES;
    int gen = ++_acceptGen;
    [NSThread detachNewThreadWithBlock:^{ [self acceptLoop:gen]; }];
    return YES;
}

- (void)stop {
    _stopFlag = YES;
    if (_httpFd >= 0) { shutdown(_httpFd, SHUT_RDWR); close(_httpFd); _httpFd = -1; }
    if (_httpsFd >= 0) { shutdown(_httpsFd, SHUT_RDWR); close(_httpsFd); _httpsFd = -1; }
    self.running = NO;
}

- (void)acceptLoop:(int)gen {
    @autoreleasepool {
        while (!_stopFlag && gen == _acceptGen) {
            struct pollfd pfds[2];
            pfds[0].fd = _httpFd; pfds[0].events = POLLIN; pfds[0].revents = 0;
            pfds[1].fd = _httpsFd; pfds[1].events = POLLIN; pfds[1].revents = 0;
            if (_httpFd < 0 && _httpsFd < 0) break;
            int r = poll(pfds, 2, 500);
            if (r <= 0) continue;
            for (int i = 0; i < 2; i++) {
                if (pfds[i].fd >= 0 && (pfds[i].revents & POLLIN)) {
                    int c = accept(pfds[i].fd, NULL, NULL);
                    if (c >= 0) {
                        struct timeval tv; tv.tv_sec = 60; tv.tv_usec = 0;
                        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
                        setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
                        BOOL tls = (i == 1);
                        [NSThread detachNewThreadWithBlock:^{
                            [self handleConnection:c tls:tls];
                        }];
                    }
                }
            }
        }
    }
}

#pragma mark - 连接处理

// 统一的读写通道（明文 socket / TLS 二选一）
typedef struct {
    int fd;
    SSL *ssl;
} Conn;

static BOOL ConnWriteAll(Conn *c, const void *buf, size_t len) {
    const char *p = (const char *)buf;
    size_t left = len;
    while (left > 0) {
        ssize_t n = c->ssl ? SSL_write(c->ssl, p, (int)MIN(left, (size_t)1 << 20))
                           : send(c->fd, p, left, MSG_NOSIGNAL);
        if (n <= 0) return NO;
        p += n;
        left -= (size_t)n;
    }
    return YES;
}

static void ConnRespond(Conn *c, int status, NSString *contentType, NSData *body) {
    NSString *reason = status == 200 ? @"OK" : (status == 206 ? @"Partial Content" : (status == 404 ? @"Not Found" : @"Error"));
    NSString *head = [NSString stringWithFormat:@"HTTP/1.1 %d %@\r\nContent-Type: %@\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
                      status, reason, contentType, (unsigned long)body.length];
    NSData *hd = [head dataUsingEncoding:NSUTF8StringEncoding];
    ConnWriteAll(c, hd.bytes, hd.length);
    if (body.length) ConnWriteAll(c, body.bytes, body.length);
}

- (void)handleConnection:(int)fd tls:(BOOL)tls {
    @autoreleasepool {
        Conn conn;
        conn.fd = fd;
        conn.ssl = NULL;
        struct sockaddr_in peer; socklen_t plen = sizeof(peer);
        NSString *peerIP = @"?";
        if (getpeername(fd, (struct sockaddr *)&peer, &plen) == 0 && peer.sin_family == AF_INET) {
            char ipbuf[INET_ADDRSTRLEN];
            if (inet_ntop(AF_INET, &peer.sin_addr, ipbuf, sizeof(ipbuf))) peerIP = @(ipbuf);
        }
        if (tls) {
            SSL *ssl = SSL_new(_sslCtx);
            SSL_set_fd(ssl, fd);
            if (SSL_accept(ssl) != 1) {
                [LogStore append:[NSString stringWithFormat:@"分发：%@ 的 HTTPS 连接握手失败（对方可能还没信任/网络不通）", peerIP]];
                SSL_free(ssl); close(fd); return;
            }
            conn.ssl = ssl;
        }
        // 读请求头
        std::string raw;
        char buf[8192];
        while (raw.find("\r\n\r\n") == std::string::npos && raw.size() < 32768) {
            ssize_t n = conn.ssl ? SSL_read(conn.ssl, buf, sizeof(buf)) : recv(fd, buf, sizeof(buf), 0);
            if (n <= 0) break;
            raw.append(buf, (size_t)n);
        }
        if (raw.size()) {
            NSString *req = [NSString stringWithUTF8String:raw.c_str()] ?: @"";
            NSArray<NSString *> *lines = [req componentsSeparatedByString:@"\r\n"];
            NSArray<NSString *> *first = [lines.firstObject componentsSeparatedByString:@" "];
            NSString *path = first.count >= 2 ? first[1] : @"/";
            NSString *host = nil;
            NSString *range = nil;
            for (NSString *line in lines) {
                if ([line.lowercaseString hasPrefix:@"host:"]) host = [[line substringFromIndex:5] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if ([line.lowercaseString hasPrefix:@"range:"]) range = [[line substringFromIndex:6] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            }
            // 访问日志：只记类型不记 token，方便排查第二台设备扫码无反应这类问题
            NSString *kind = [path containsString:@"/manifest/"] ? @"清单" :
                             [path containsString:@"/ipa/"] ? @"下载 IPA" :
                             [path containsString:@"/icon/"] ? @"图标" :
                             [path hasPrefix:@"/t/"] ? @"安装页" : path;
            if (![kind isEqualToString:@"图标"])
                [LogStore append:[NSString stringWithFormat:@"分发：%@ 请求%@（Host %@）", peerIP, kind, host ?: @"-"]];
            [self route:&conn tls:tls path:path host:host range:range];
        }
        if (conn.ssl) { SSL_shutdown(conn.ssl); SSL_free(conn.ssl); }
        close(fd);
    }
}

- (void)route:(Conn *)conn tls:(BOOL)tls path:(NSString *)rawPath host:(NSString *)host range:(NSString *)range {
    NSString *path = [rawPath componentsSeparatedByString:@"?"].firstObject ?: @"/";
    NSString *query = [rawPath containsString:@"?"] ? [rawPath componentsSeparatedByString:@"?"].lastObject : @"";
    if (!host.length) host = [NSString stringWithFormat:@"127.0.0.1:%d", tls ? kHTTPSPort : kHTTPPort];

    if ([path isEqualToString:@"/ping"]) { // 本机信任自检（只认回环）
        ConnRespond(conn, 200, @"text/plain; charset=utf-8", [@"ok" dataUsingEncoding:NSUTF8StringEncoding]);
        return;
    }
    // 路径必须带会话 token：/t/<token>/...
    NSString *prefix = [NSString stringWithFormat:@"/t/%@/", _token];
    NSString *prefixBare = [NSString stringWithFormat:@"/t/%@", _token];
    NSString *sub = nil;
    if ([path hasPrefix:prefix]) sub = [path substringFromIndex:prefix.length];
    else if ([path isEqualToString:prefixBare]) sub = @"";
    else if ([path isEqualToString:@"/ca.mobileconfig"]) sub = @"ca.mobileconfig"; // 描述文件允许直达（Safari 首次打开方便）
    if (sub == nil) {
        ConnRespond(conn, 404, @"text/plain; charset=utf-8", [@"not found" dataUsingEncoding:NSUTF8StringEncoding]);
        return;
    }
    NSString *base = [NSString stringWithFormat:@"%@://%@/t/%@", tls ? @"https" : @"http", host, _token];

    if ([sub isEqualToString:@"ca.mobileconfig"]) {
        ConnRespond(conn, 200, @"application/x-apple-aspen-config", [self caProfileData]);
        return;
    }
    if ([sub isEqualToString:@""] || [sub isEqualToString:@"index.html"]) {
        NSData *page = tls ? [self distributionPageWithBase:base query:query] : [self landingPageWithHost:host query:query];
        ConnRespond(conn, 200, @"text/html; charset=utf-8", page);
        return;
    }
    if ([sub hasPrefix:@"manifest/"] && [sub hasSuffix:@".plist"]) {
        NSString *pid = [[sub substringFromIndex:9] stringByDeletingPathExtension];
        NSDictionary *pkg = [self packageWithId:pid];
        if (!pkg) { ConnRespond(conn, 404, @"text/plain", [@"no such package" dataUsingEncoding:NSUTF8StringEncoding]); return; }
        if (![query containsString:@"selfcheck=1"]) [self noteManifestForPackage:pid];
        ConnRespond(conn, 200, @"application/xml; charset=utf-8", [self manifestForPackage:pkg base:base]);
        return;
    }
    if ([sub hasPrefix:@"icon/"] && [sub hasSuffix:@".png"]) {
        NSString *pid = [[sub substringFromIndex:5] stringByDeletingPathExtension];
        NSDictionary *pkg = [self packageWithId:pid];
        NSString *iconPath = pkg ? [SignedStore iconPathForSigned:pkg] : nil;
        NSData *data = iconPath ? [NSData dataWithContentsOfFile:iconPath] : nil;
        if (!data) { ConnRespond(conn, 404, @"text/plain", [@"no icon" dataUsingEncoding:NSUTF8StringEncoding]); return; }
        ConnRespond(conn, 200, @"image/png", data);
        return;
    }
    if ([sub hasPrefix:@"ipa/"] && [sub hasSuffix:@".ipa"]) {
        NSString *pid = [[sub substringFromIndex:4] stringByDeletingPathExtension];
        NSDictionary *pkg = [self packageWithId:pid];
        NSString *filePath = pkg ? [SignedStore filePathForSigned:pkg] : nil;
        if (!filePath) { ConnRespond(conn, 404, @"text/plain", [@"no such package" dataUsingEncoding:NSUTF8StringEncoding]); return; }
        [self serveFile:conn path:filePath pid:pid range:range];
        return;
    }
    ConnRespond(conn, 404, @"text/plain; charset=utf-8", [@"not found" dataUsingEncoding:NSUTF8StringEncoding]);
}

// IPA 文件流（支持 Range；边发边统计进度，本机安装的进度条就靠它）
- (void)serveFile:(Conn *)conn path:(NSString *)filePath pid:(NSString *)pid range:(NSString *)range {
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:filePath];
    if (!fh) { ConnRespond(conn, 404, @"text/plain", [@"gone" dataUsingEncoding:NSUTF8StringEncoding]); return; }
    unsigned long long total = [[NSFileManager defaultManager] attributesOfItemAtPath:filePath error:nil].fileSize;
    unsigned long long start = 0, end = total > 0 ? total - 1 : 0;
    BOOL partial = NO;
    if ([range hasPrefix:@"bytes="]) {
        NSArray<NSString *> *parts = [[range substringFromIndex:6] componentsSeparatedByString:@"-"];
        if (parts.count >= 1 && parts[0].length) {
            start = strtoull(parts[0].UTF8String, NULL, 10);
            if (parts.count >= 2 && parts[1].length) end = strtoull(parts[1].UTF8String, NULL, 10);
            if (end >= total) end = total - 1;
            partial = (start > 0 || end < total - 1);
        }
    }
    unsigned long long len = (total == 0 || end < start) ? 0 : (end - start + 1);
    NSMutableString *head = [NSMutableString stringWithFormat:@"HTTP/1.1 %d %@\r\nContent-Type: application/octet-stream\r\nContent-Length: %llu\r\nAccept-Ranges: bytes\r\nConnection: close\r\n",
                             partial ? 206 : 200, partial ? @"Partial Content" : @"OK", len];
    if (partial) [head appendFormat:@"Content-Range: bytes %llu-%llu/%llu\r\n", start, end, total];
    [head appendString:@"\r\n"];
    NSData *hd = [head dataUsingEncoding:NSUTF8StringEncoding];
    if (!ConnWriteAll(conn, hd.bytes, hd.length)) { [fh closeFile]; return; }
    if (start == 0) [self resetStatsForPackage:pid];
    [fh seekToFileOffset:start];
    unsigned long long left = len;
    while (left > 0) {
        @autoreleasepool {
            NSUInteger chunk = (NSUInteger)(left < (1 << 16) ? left : (1 << 16));
            NSData *data = [fh readDataOfLength:chunk];
            if (!data.length) break;
            if (!ConnWriteAll(conn, data.bytes, data.length)) { [fh closeFile]; return; }
            [self noteServedForPackage:pid bytes:(long long)data.length started:YES];
            left -= data.length;
        }
    }
    [fh closeFile];
}

#pragma mark - 清单与页面

- (NSData *)manifestForPackage:(NSDictionary *)pkg base:(NSString *)base {
    NSString *pid = pkg[@"id"];
    NSString *iconAsset = @"";
    NSString *iconPath = [SignedStore iconPathForSigned:pkg];
    if (iconPath && [[NSFileManager defaultManager] fileExistsAtPath:iconPath]) {
        NSString *iconURL = [NSString stringWithFormat:@"%@/icon/%@.png", base, pid];
        iconAsset = [NSString stringWithFormat:
            @"<dict><key>kind</key><string>display-image</string><key>needs-shine</key><false/><key>url</key><string>%@</string></dict>"
            "<dict><key>kind</key><string>full-size-image</string><key>needs-shine</key><false/><key>url</key><string>%@</string></dict>",
            iconURL, iconURL];
    }
    NSString *name = pkg[@"appName"] ?: pkg[@"fileName"] ?: @"App";
    NSString *xml = [NSString stringWithFormat:
        @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
        "<plist version=\"1.0\">\n<dict><key>items</key><array><dict>\n"
        "<key>assets</key><array>"
        "<dict><key>kind</key><string>software-package</string><key>url</key><string>%@/ipa/%@.ipa</string></dict>%@"
        "</array>\n"
        "<key>metadata</key><dict>"
        "<key>bundle-identifier</key><string>%@</string>"
        "<key>bundle-version</key><string>%@</string>"
        "<key>kind</key><string>software</string>"
        "<key>title</key><string>%@</string>"
        "</dict>\n</dict></array></dict>\n</plist>\n",
        base, pid, iconAsset,
        XMLEscape(pkg[@"bundleId"] ?: @""),
        XMLEscape(pkg[@"version"] ?: @"1.0"),
        XMLEscape(name)];
    return [xml dataUsingEncoding:NSUTF8StringEncoding];
}

// HTTP 落地页（对方设备还没信任 CA，只能走明文）：三步 —— 装描述文件 → 开完全信任 → 进 HTTPS 分发页
- (NSData *)landingPageWithHost:(NSString *)host query:(NSString *)query {
    NSString *ip = [host componentsSeparatedByString:@":"].firstObject ?: @"127.0.0.1";
    NSString *pkgParam = @"";
    for (NSString *kv in [query componentsSeparatedByString:@"&"]) {
        if ([kv hasPrefix:@"pkg="] || [kv hasPrefix:@"pkgs="]) pkgParam = kv;
    }
    NSString *httpsURL = [NSString stringWithFormat:@"https://%@:%d/t/%@/%@", ip, kHTTPSPort, _token,
                          pkgParam.length ? [@"?" stringByAppendingString:pkgParam] : @""];
    NSString *html = [NSString stringWithFormat:
        @"<!DOCTYPE html><html lang=\"zh\"><head><meta charset=\"utf-8\">"
        "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
        "<title>IPA工具 · 安装准备</title><style>"
        "body{font-family:-apple-system,sans-serif;margin:24px;line-height:1.65;color:#111;background:#fff}"
        "h1{font-size:22px}.step{margin:18px 0;padding:14px 16px;background:#f2f2f7;border-radius:12px}"
        "a.btn{display:inline-block;margin-top:6px;padding:10px 18px;background:#007aff;color:#fff;"
        "border-radius:10px;text-decoration:none;font-weight:600}"
        ".note{color:#666;font-size:14px}</style></head><body>"
        "<h1>安装准备（只需一次）</h1>"
        "<div class=\"step\"><b>第 1 步</b><br>下载并安装信任描述文件：<br>"
        "<a class=\"btn\" href=\"/t/%@/ca.mobileconfig\">下载描述文件</a><br>"
        "<span class=\"note\">下载后到「设置」顶部点「已下载描述文件」完成安装。</span></div>"
        "<div class=\"step\"><b>第 2 步</b><br>打开完全信任：<br>设置 → 通用 → 关于本机 → 证书信任设置 → 打开「IPA Tools Local CA」。</div>"
        "<div class=\"step\"><b>第 3 步</b><br>信任完成后进入分发页安装应用：<br>"
        "<a class=\"btn\" href=\"%@\">进入分发页</a></div>"
        "<p class=\"note\">安装期间请保持发送方手机上的 IPA工具 停留在前台。</p>"
        "</body></html>", _token, httpsURL];
    return [html dataUsingEncoding:NSUTF8StringEncoding];
}

// HTTPS 分发页：列出全部已签名包，每个一个「安装」按钮（itms-services）
- (NSData *)distributionPageWithBase:(NSString *)base query:(NSString *)query {
    NSString *focusId = nil;
    NSArray<NSString *> *focusIds = nil;
    for (NSString *kv in [query componentsSeparatedByString:@"&"]) {
        if ([kv hasPrefix:@"pkgs="]) focusIds = [[kv substringFromIndex:5] componentsSeparatedByString:@","];
        else if ([kv hasPrefix:@"pkg="]) focusId = [kv substringFromIndex:4];
    }
    NSArray *pkgs = [self installablePackages];
    NSArray *sorted = pkgs;
    if (focusIds.count) {
        // 批量定向分享（签名完成后分发整批）：只列这批里的包，按传入的顺序——
        // 不同设备扫同一个码，各选自己证书的那一个
        NSMutableArray *picked = [NSMutableArray array];
        for (NSString *fid in focusIds) {
            for (NSDictionary *p in pkgs) {
                if ([p[@"id"] isEqualToString:fid]) { [picked addObject:p]; break; }
            }
        }
        sorted = picked;
    } else if (focusId) {
        // 带 pkg 参数 = 定向分享某一个应用：页面只展示这一个，不暴露其他已签名的包
        sorted = [pkgs filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *p, NSDictionary *b) {
            return [p[@"id"] isEqualToString:focusId];
        }]];
    }
    NSMutableString *cards = [NSMutableString string];
    for (NSDictionary *pkg in sorted) {
        NSString *pid = pkg[@"id"];
        NSString *name = HTMLEscape(pkg[@"appName"] ?: pkg[@"fileName"] ?: @"App");
        NSString *ver = HTMLEscape(pkg[@"version"] ?: @"");
        NSString *build = HTMLEscape(pkg[@"build"] ?: @"");
        if (ver.length && build.length && ![ver isEqualToString:build])
            ver = [NSString stringWithFormat:@"%@ (%@)", ver, build];
        else if (!ver.length && build.length)
            ver = build;
        NSString *note = HTMLEscape(pkg[@"certNote"] ?: @"");
        double mb = [pkg[@"size"] doubleValue] / 1000000.0;
        NSString *manifestURL = [NSString stringWithFormat:@"%@/manifest/%@.plist", base, pid];
        NSString *installURL = [NSString stringWithFormat:@"itms-services://?action=download-manifest&url=%@",
                                [manifestURL stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"]]];
        BOOL focus = focusId && [pid isEqualToString:focusId];
        NSString *bid = HTMLEscape(pkg[@"bundleId"] ?: @"");
        NSString *origBid = pkg[@"origBundleId"];
        if (origBid.length && ![origBid isEqualToString:pkg[@"bundleId"] ?: @""]) {
            bid = [NSString stringWithFormat:@"%@（原始 %@）", bid, HTMLEscape(origBid)];
        }
        [cards appendFormat:
         @"<div class=\"card%@\"><img src=\"%@/icon/%@.png\" onerror=\"this.style.visibility='hidden'\">"
         "<div class=\"info\"><div class=\"name\">%@ <span style=\"color:#888;font-size:12px;font-weight:400\">%@</span></div>"
         "<div class=\"meta\">%@ · %.1f MB%@</div></div>"
         "<a class=\"btn\" href=\"%@\">安装</a></div>",
         focus ? @" focus" : @"", base, pid, name, bid, ver, mb,
         note.length ? [NSString stringWithFormat:@" · 证书：%@", note] : @"", installURL];
    }
    if (!sorted.count) [cards appendString:@"<p class=\"note\">暂时没有可安装的应用。</p>"];
    NSString *html = [NSString stringWithFormat:
        @"<!DOCTYPE html><html lang=\"zh\"><head><meta charset=\"utf-8\">"
        "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
        "<title>IPA工具 · 分发</title><style>"
        "body{font-family:-apple-system,sans-serif;margin:20px;color:#111;background:#fff}"
        "h1{font-size:22px}.card{display:flex;align-items:center;gap:12px;padding:12px;"
        "background:#f2f2f7;border-radius:14px;margin:10px 0}"
        ".card.focus{outline:2px solid #007aff}"
        ".card img{width:52px;height:52px;border-radius:12px;background:#ddd}"
        ".info{flex:1;min-width:0}.name{font-weight:600;font-size:17px}"
        ".meta{color:#666;font-size:13px;margin-top:2px}"
        "a.btn{padding:9px 18px;background:#007aff;color:#fff;border-radius:10px;"
        "text-decoration:none;font-weight:600}"
        ".note{color:#666;font-size:14px;line-height:1.6}</style></head><body>"
        "<h1>%@</h1>%@"
        "<p class=\"note\">点「安装」后按系统提示确认即可。安装期间请保持发送方手机上的 IPA工具 不要关闭。</p>"
        "</body></html>", focusId ? @"安装应用" : @"选择要安装的应用", cards];
    return [html dataUsingEncoding:NSUTF8StringEncoding];
}

#pragma mark - 信任自检

- (void)checkLocalTrust:(void (^)(BOOL trusted))done {
    [self diagnoseTrust:^(NSDictionary *r) { done([r[@"httpsOK"] boolValue]); }];
}

- (void)diagnoseTrust:(void (^)(NSDictionary *result))done {
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 5;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];
    NSURL *httpURL = [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%d/ping", kHTTPPort]];
    [[session dataTaskWithURL:httpURL completionHandler:^(NSData *d1, NSURLResponse *r1, NSError *e1) {
        BOOL httpOK = !e1 && [(NSHTTPURLResponse *)r1 statusCode] == 200;
        NSURL *httpsURL = [NSURL URLWithString:[NSString stringWithFormat:@"https://127.0.0.1:%d/ping", kHTTPSPort]];
        [[session dataTaskWithURL:httpsURL completionHandler:^(NSData *d2, NSURLResponse *r2, NSError *e2) {
            BOOL httpsOK = !e2 && [(NSHTTPURLResponse *)r2 statusCode] == 200;
            NSInteger code = e2 ? e2.code : 0;
            NSString *stage;
            if (httpsOK) stage = @"trusted";
            else if (!httpOK) stage = @"serverDown";
            else if (code <= -1201 && code >= -1206) stage = @"untrusted"; // 证书类错误（未信任/未知根/过期等）
            else stage = @"tlsError";
            [session invalidateAndCancel];
            NSDictionary *result = @{@"httpOK": @(httpOK), @"httpsOK": @(httpsOK),
                                     @"errorCode": @(code), @"stage": stage};
            dispatch_async(dispatch_get_main_queue(), ^{ done(result); });
        }] resume];
    }] resume];
}

@end
