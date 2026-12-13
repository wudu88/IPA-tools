#pragma once
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// 解析一个 p12 证书文件。
// 成功返回 0，jsonBuf 写入 {"cn","teamId","notBefore","notAfter"}（时间为 ASN1_TIME_print 格式）；
// 失败返回非 0，errBuf 写入错误代码：badfile（文件无效）/ badpass（密码不对）/ nopkey（没有私钥）。
int zs_parse_p12(const char *path, const char *password,
                 char *jsonBuf, unsigned long jsonSize,
                 char *errBuf, unsigned long errSize);

// 用一套证书给一个 IPA 签名，产出新的 IPA。
// 成功返回 0；失败返回非 0，errBuf 写入错误代码：
// init（证书/密码/描述文件问题）/ unzip（解压失败）/ sign（签名失败）/ payload（结构异常）/ archive（打包失败）。
// 签名不改应用 Bundle ID（v1 等同 v2 不给目标 ID）：ID 只通过修改流程的手动编辑改变。
//
// 插件处理（签名时一并完成，注入的插件用弱加载）：
// injectPaths     外部 dylib 文件：复制到 .app 根目录并让主程序加载（通过主程序）
// frameworkPaths  外部 dylib 文件：复制到 .app/Frameworks/（通过 LoadControl，由宿主扫描加载）
// toRootNames     包内已有 dylib 的文件名：挪到根目录并让主程序加载
// toFrameworksNames 包内已有 dylib 的文件名：挪进 Frameworks/
// removeNames     包内已有 dylib 的文件名：从包里删掉（根目录和 Frameworks 都查）
// stripNames      主程序里要摘掉的加载命令的精确名字（如 "@executable_path/X.dylib"），与上面的挪动/删除配套
int zs_sign_ipa(const char *ipaPath, const char *p12Path, const char *password,
                const char *profilePath, const char *outputPath,
                const char * _Nullable * _Nullable injectPaths, int injectCount,
                const char * _Nullable * _Nullable frameworkPaths, int frameworkCount,
                const char * _Nullable * _Nullable toRootNames, int toRootCount,
                const char * _Nullable * _Nullable toFrameworksNames, int toFrameworksCount,
                const char * _Nullable * _Nullable removeNames, int removeCount,
                const char * _Nullable * _Nullable stripNames, int stripCount,
                char *errBuf, unsigned long errSize);

// v2：多一个 requestedBundleId（可为 NULL）。签名默认不改 Bundle ID：给了才改成它，不给就
// 保留包内现有 ID——连描述文件锁定 ID 时也不自动对齐（不一致会装不上，拦截确认在调用方做）。
// requestedBundleId 只用于经用户确认的改 ID：继续编辑恢复原始 ID、同意按证书锁定 ID 对齐
int zs_sign_ipa_v2(const char *ipaPath, const char *p12Path, const char *password,
                   const char *profilePath, const char *outputPath,
                   const char * _Nullable * _Nullable injectPaths, int injectCount,
                   const char * _Nullable * _Nullable frameworkPaths, int frameworkCount,
                   const char * _Nullable * _Nullable toRootNames, int toRootCount,
                   const char * _Nullable * _Nullable toFrameworksNames, int toFrameworksCount,
                   const char * _Nullable * _Nullable removeNames, int removeCount,
                   const char * _Nullable * _Nullable stripNames, int stripCount,
                   const char * _Nullable requestedBundleId,
                   char *errBuf, unsigned long errSize);

#ifdef __cplusplus
}
#endif
