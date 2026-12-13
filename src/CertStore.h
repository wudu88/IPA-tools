#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 证书存储：Documents/Certificates/<id>/ 下放 cert.p12、profile.mobileprovision、meta.json；
// p12 密码只进钥匙串（service = com.du.ipatools.certkey，account = 证书 id），不落盘。
@interface CertStore : NSObject

+ (NSArray<NSDictionary *> *)allCerts;
+ (nullable NSDictionary *)certWithId:(NSString *)certId;

// 查重复：同一张证书（团队+序列号；老数据没序列号时退回团队+名称+到期比对）已导入则返回那条记录
+ (nullable NSDictionary *)existingCertForP12Info:(NSDictionary *)p12Info profileInfo:(NSDictionary *)profileInfo;

// 解析描述文件，返回 {name, team, appId, expire(NSDate), devices(NSNumber), allDevices(NSNumber)}，失败返回 nil
+ (nullable NSDictionary *)parseProfileAtPath:(NSString *)path;

// 把已解析的一套证书存入仓库（复制文件、写 meta、密码进钥匙串）。p12Info 来自 zs_parse_p12。
+ (nullable NSDictionary *)addCertWithP12Path:(NSString *)p12Path
                                  profilePath:(NSString *)profilePath
                                     password:(NSString *)password
                                         note:(NSString *)note
                                      p12Info:(NSDictionary *)p12Info
                                  profileInfo:(NSDictionary *)profileInfo;

+ (void)deleteCert:(NSString *)certId;
+ (void)updateNote:(NSString *)note forCert:(NSString *)certId;
+ (nullable NSString *)passwordForCert:(NSString *)certId;
+ (NSString *)p12PathForCert:(NSString *)certId;
+ (NSString *)profilePathForCert:(NSString *)certId;

// 生效到期 = min(证书到期, 描述文件到期)；返回剩余天数（负数 = 已过期）
+ (NSInteger)daysLeftForCert:(NSDictionary *)cert;

// 本机 UDID：从本应用自身的 embedded.mobileprovision 读——个人证书的描述文件带设备列表，
// 列表里只有一个设备时那就是本机（应用能装上就说明本机在列表里）。读不到返回 nil：
// 本应用是企业证书签的（没有设备列表）、列表里有多台设备（分不清哪台是本机）等情况。
+ (nullable NSString *)thisDeviceUDID;

// 证书适用范围：any = 企业通用；local = 本机能用；other = 别的设备专用；unknown = 判断不了（没读到本机 UDID）
+ (NSString *)scopeForCert:(NSDictionary *)cert;

// 手动指定本机 UDID（本应用由企业证书签名、自动读不到时用：用户在证书详情里把本机证书设为本机）
+ (void)setThisDeviceUDID:(NSString *)udid manual:(BOOL)manual;
+ (BOOL)thisDeviceUDIDIsManual;
+ (void)clearThisDeviceUDID;

@end

NS_ASSUME_NONNULL_END
