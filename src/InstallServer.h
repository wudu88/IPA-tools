#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 本机/局域网安装服务：应用内 CA + 本地 HTTPS 分发。
// 原理：OTA 安装（itms-services）要求清单和 IPA 都走设备已信任的 HTTPS；
// 局域网 IP 拿不到公网证书，所以 app 自己签一个本地 CA（每台设备只需在
// 「证书信任设置」里信任一次），再用它按当前 IP 现签服务器证书。
// HTTP 口（18080）只做未信任设备的落地页（装描述文件 → 开信任 → 进分发页）；
// HTTPS 口（18443）提供分发页、清单和 IPA。所有路径带会话 token，猜不到链接就访问不了。
@interface InstallServer : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) BOOL running;
@property (nonatomic, readonly, nullable) NSString *sessionToken;
// YES = 内置公网证书（*.example.com（自备通配符证书），Let's Encrypt）已启用：本机安装走 i.example.com 域名直装，
// 系统原生信任公网 CA，不需要装描述文件/开信任；NO 时回退本地 CA + 信任流程
@property (nonatomic, readonly) BOOL publicCertActive;

- (BOOL)start;   // 加载/生成 CA、按当前 IP 签发服务器证书、开始监听；已启动直接返回 YES
- (void)stop;

// 当前局域网地址（en0 优先，其次热点 bridge 口）；没有可用地址返回 nil
- (nullable NSString *)lanIP;
// 个人热点地址（bridge 口的 IPv4，通常 172.20.10.1）；热点没开返回 nil
- (nullable NSString *)hotspotIP;
// WiFi 地址（仅 en0 的 IPv4）；WiFi 没连返回 nil
- (nullable NSString *)wifiIP;
- (NSString *)httpLandingURL;    // http://<lanIP>:18080/t/<token>/（二维码内容）
- (NSString *)httpsBaseURL;      // https://<lanIP>:18443/t/<token>
- (NSString *)localManifestURLForPackage:(NSString *)pid; // https://127.0.0.1:18443/t/<token>/manifest/<id>.plist

// CA 信任描述文件（.mobileconfig 内容）
- (NSData *)caProfileData;

// 自检本机是否已完成「安装描述文件 + 开启完全信任」：用系统网络栈请求自己的 HTTPS 口，
// 能通过证书校验才算信任就绪
- (void)checkLocalTrust:(void (^)(BOOL trusted))done;

// 分阶段信任诊断：先探明文口（服务器在不在），再探 HTTPS 口（证书信任是否就绪），
// result: {httpOK, httpsOK, errorCode, stage: trusted|serverDown|untrusted|tlsError}
- (void)diagnoseTrust:(void (^)(NSDictionary *result))done;

// 本机安装的下载进度（系统安装器从本机服务器拉 IPA 时统计）
- (void)resetStatsForPackage:(NSString *)pid;
- (BOOL)downloadStartedForPackage:(NSString *)pid;
- (BOOL)manifestRequestedForPackage:(NSString *)pid; // 系统安装器是否已来取过清单（没取=弹窗没拉起）
- (long long)servedBytesForPackage:(NSString *)pid;
- (NSTimeInterval)lastActivityForPackage:(NSString *)pid; // 最近一次发数据的时间（判断安装是否还在进行）

@end

NS_ASSUME_NONNULL_END
