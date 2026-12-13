#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 签名证书多选页（第一页用）：勾选集合持久化保存。
@interface CertPickViewController : UIViewController

// 点「完成」关闭前回调（用来在选完证书后自动接着签名）
@property (nonatomic, copy, nullable) void (^onDoneBlock)(void);

+ (NSArray<NSString *> *)selectedCertIds;   // 已过滤掉不存在的证书
+ (void)setSelectedCertIds:(NSArray<NSString *> *)ids;

@end

NS_ASSUME_NONNULL_END
