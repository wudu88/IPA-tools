#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// 域名直达配置：用户自填优先（域名存 UserDefaults，证书链/私钥/令牌存 Keychain），
// 无用户配置时回退编译时配置（ShareConfig.h + 打包证书，开发者自用）。
@interface ShareDomainConfig : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly, copy) NSString *domain;      // 生效分发域名，空=未配置
@property (nonatomic, readonly, copy) NSString *localHost;   // 生效本机子域名
@property (nonatomic, readonly) BOOL hasUserConfig;
@property (nonatomic, readonly) BOOL usingUserConfig;
@property (nonatomic, readonly) BOOL active;                 // 配置完整且校验通过（含未过期）
@property (nonatomic, readonly, nullable) NSDate *certExpiry;
@property (nonatomic, readonly) BOOL expiringSoon;           // 30 天内到期
@property (nonatomic, readonly, copy) NSString *statusText;  // 双语状态说明（不含敏感内容）
- (void)reload;
// 保存用户配置（先校验，不合格不保存并返回错误说明）；token 可空（保留旧令牌）
- (BOOL)saveDomain:(NSString *)domain localHost:(NSString *)localHost
         chainPEM:(NSString *)chainPEM keyPEM:(NSString *)keyPEM
            token:(nullable NSString *)token error:(NSString *_Nullable *_Nullable)error;
- (void)clearUserConfig; // 清域名/证书/私钥/令牌
- (nullable NSString *)savedToken;
- (void)saveToken:(nullable NSString *)token;
// 生效证书 PEM（链+私钥拼接），无有效配置返回 nil；内容只供 TLS 加载，禁止打印日志
- (nullable NSString *)effectiveCertPEM;
// 校验：SAN 覆盖 *.domain 与 localHost、私钥匹配、链签名相连、未过期
+ (BOOL)validateChainPEM:(NSString *)chainPEM keyPEM:(NSString *)keyPEM
                  domain:(NSString *)domain localHost:(NSString *)localHost
                  expiry:(NSDate *_Nullable *_Nullable)expiry
                   error:(NSString *_Nullable *_Nullable)error;
@end
NS_ASSUME_NONNULL_END
