// zsign / OpenSSL 与 Objective-C 之间的桥。目前只做 p12 解析（证书页用），
// 签名入口在后续版本接 ZSignAsset。
#import <Foundation/Foundation.h>
#include "zs_bridge.h"

#include <string>
#include <cstring>
#include <pthread.h>

#include <openssl/pkcs12.h>
#include <openssl/x509.h>
#include <openssl/evp.h>
#include <openssl/bio.h>
#include <openssl/provider.h>
#include <openssl/core_dispatch.h>
#include <openssl/err.h>

#include "openssl.h" // zsign 的 ZSignAsset（借用 ASN1_TIMEtoString）

extern "C" OSSL_provider_init_fn ossl_legacy_provider_init;

static void zs_init_once_fn(void) {
    // 静态链接的 legacy 提供者需要手动登记，否则老式 RC2/3DES 加密的 p12 解不开
    OSSL_PROVIDER_add_builtin(NULL, "legacy", ossl_legacy_provider_init);
    OSSL_PROVIDER_load(NULL, "legacy");
    OSSL_PROVIDER_load(NULL, "default");
}

static void zs_ensure_init(void) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, zs_init_once_fn);
}

static void json_escape(const std::string &in, std::string &out) {
    for (char c : in) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if ((unsigned char)c < 0x20) {
                    char buf[8];
                    snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out += c;
                }
        }
    }
}

static bool name_text(X509_NAME *name, int nid, std::string &out) {
    int idx = X509_NAME_get_index_by_NID(name, nid, -1);
    if (idx < 0) return false;
    X509_NAME_ENTRY *e = X509_NAME_get_entry(name, idx);
    ASN1_STRING *s = X509_NAME_ENTRY_get_data(e);
    const unsigned char *utf = ASN1_STRING_get0_data(s);
    int len = ASN1_STRING_length(s);
    if (!utf || len < 0) return false;
    out.assign((const char *)utf, (size_t)len);
    return true;
}

int zs_parse_p12(const char *path, const char *password,
                 char *jsonBuf, unsigned long jsonSize,
                 char *errBuf, unsigned long errSize) {
    zs_ensure_init();
    auto set_err = [&](const char *code) {
        if (errBuf && errSize) snprintf(errBuf, errSize, "%s", code);
    };

    // 先把文件读进内存，每次尝试密码都从头解，避免失败尝试污染 PKCS12 结构
    BIO *fbio = BIO_new_file(path, "rb");
    if (!fbio) { set_err("badfile"); return 1; }
    std::string fileData;
    char chunk[8192];
    int n;
    while ((n = BIO_read(fbio, chunk, (int)sizeof(chunk))) > 0) fileData.append(chunk, (size_t)n);
    BIO_free(fbio);
    if (fileData.empty()) { set_err("badfile"); return 1; }

    const char *attempts[3];
    int nAttempts = 0;
    attempts[nAttempts++] = password ? password : "";
    attempts[nAttempts++] = NULL; // 空密码的另一种表示，老 p12 常见
    if (password && password[0] != '\0') attempts[nAttempts++] = "";

    EVP_PKEY *pkey = NULL;
    X509 *cert = NULL;
    bool parsed = false;
    for (int i = 0; i < nAttempts && !parsed; i++) {
        BIO *bio = BIO_new_mem_buf(fileData.data(), (int)fileData.size());
        PKCS12 *p12 = d2i_PKCS12_bio(bio, NULL);
        BIO_free(bio);
        if (!p12) { ERR_clear_error(); continue; }
        STACK_OF(X509) *ca = NULL;
        EVP_PKEY *k = NULL;
        X509 *c = NULL;
        if (PKCS12_parse(p12, attempts[i], &k, &c, &ca) == 1 && c) {
            pkey = k;
            cert = c;
            parsed = true;
            if (ca) sk_X509_pop_free(ca, X509_free);
        } else {
            ERR_clear_error();
            if (k) EVP_PKEY_free(k);
            if (c) X509_free(c);
            if (ca) sk_X509_pop_free(ca, X509_free);
        }
        PKCS12_free(p12);
    }
    if (!parsed) { set_err("badpass"); return 2; }
    if (!pkey) { X509_free(cert); set_err("nopkey"); return 3; }

    std::string cn, ou, serialHex;
    X509_NAME *subj = X509_get_subject_name(cert);
    name_text(subj, NID_commonName, cn);
    name_text(subj, NID_organizationalUnitName, ou);
    ASN1_INTEGER *ai = X509_get_serialNumber(cert);
    if (ai) {
        BIGNUM *bn = ASN1_INTEGER_to_BN(ai, NULL);
        if (bn) {
            char *hex = BN_bn2hex(bn);
            if (hex) { serialHex = hex; OPENSSL_free(hex); }
            BN_free(bn);
        }
    }
    std::string nb = ZSignAsset::ASN1_TIMEtoString(X509_get0_notBefore(cert));
    std::string na = ZSignAsset::ASN1_TIMEtoString(X509_get0_notAfter(cert));
    EVP_PKEY_free(pkey);
    X509_free(cert);

    std::string j = "{", e;
    json_escape(cn, e); j += "\"cn\":\"" + e + "\",";
    e.clear(); json_escape(serialHex, e); j += "\"serial\":\"" + e + "\",";
    e.clear(); json_escape(ou, e); j += "\"teamId\":\"" + e + "\",";
    e.clear(); json_escape(nb, e); j += "\"notBefore\":\"" + e + "\",";
    e.clear(); json_escape(na, e); j += "\"notAfter\":\"" + e + "\"}";
    if (jsonBuf && jsonSize) snprintf(jsonBuf, jsonSize, "%s", j.c_str());
    return 0;
}

#include "bundle.h"
extern "C" {
#include "patcher.h"
}
#include "common/archive.h"
#include "common/fs.h"
#include <vector>

static void zs_set_err(char *errBuf, unsigned long errSize, const char *code) {
    if (errBuf && errSize) snprintf(errBuf, errSize, "%s", code);
}

static std::vector<std::string> zs_str_vec(const char **arr, int count) {
    std::vector<std::string> v;
    for (int i = 0; i < count; i++) {
        if (arr && arr[i]) v.push_back(arr[i]);
    }
    return v;
}

int zs_sign_ipa(const char *ipaPath, const char *p12Path, const char *password,
                const char *profilePath, const char *outputPath,
                const char **injectPaths, int injectCount,
                const char **frameworkPaths, int frameworkCount,
                const char **toRootNames, int toRootCount,
                const char **toFrameworksNames, int toFrameworksCount,
                const char **removeNames, int removeCount,
                const char **stripNames, int stripCount,
                char *errBuf, unsigned long errSize) {
    return zs_sign_ipa_v2(ipaPath, p12Path, password, profilePath, outputPath,
                          injectPaths, injectCount, frameworkPaths, frameworkCount,
                          toRootNames, toRootCount, toFrameworksNames, toFrameworksCount,
                          removeNames, removeCount, stripNames, stripCount,
                          NULL, errBuf, errSize);
}

int zs_sign_ipa_v2(const char *ipaPath, const char *p12Path, const char *password,
                   const char *profilePath, const char *outputPath,
                   const char **injectPaths, int injectCount,
                   const char **frameworkPaths, int frameworkCount,
                   const char **toRootNames, int toRootCount,
                   const char **toFrameworksNames, int toFrameworksCount,
                   const char **removeNames, int removeCount,
                   const char **stripNames, int stripCount,
                   const char *requestedBundleId,
                   char *errBuf, unsigned long errSize) {
    zs_ensure_init();
    ZSignAsset zsa;
    if (!zsa.Init("", p12Path, profilePath, "", password ? password : "", false, true, false)) {
        zs_set_err(errBuf, errSize, "init");
        return 1;
    }
    NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                        [@"zsign-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    std::string folder = tmpDir.UTF8String;
    if (!Zip::Extract(ipaPath, folder.c_str())) {
        zs_set_err(errBuf, errSize, "unzip");
        return 2;
    }
    // 签名不改 Bundle ID（与其他签名工具一致）：描述文件的授权原样签入，包内 ID 是什么签完还是什么。
    // ID 只有在修改流程里被手动编辑时才变（那一步在签名之前就写进包里了）。
    // requestedBundleId 目前没有调用方传（保留参数位），传了才按它改
    std::string targetBundleId;
    if (requestedBundleId && requestedBundleId[0]) targetBundleId = requestedBundleId;

    // ---- 插件处理（签名前在解压目录里先摆好位置，签名会把整个 .app 一起签）----
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *payloadDir = [tmpDir stringByAppendingPathComponent:@"Payload"];
    NSString *appDir = nil;
    for (NSString *item in [fm contentsOfDirectoryAtPath:payloadDir error:nil]) {
        if ([item.pathExtension isEqualToString:@"app"]) {
            appDir = [payloadDir stringByAppendingPathComponent:item];
            break;
        }
    }
    std::vector<std::string> injectVec = zs_str_vec(injectPaths, injectCount);
    std::vector<std::string> fwCopies = zs_str_vec(frameworkPaths, frameworkCount);
    if (appDir) {
        NSString *stageDir = [tmpDir stringByAppendingPathComponent:@"stage"];
        [fm createDirectoryAtPath:stageDir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *fwDir = [appDir stringByAppendingPathComponent:@"Frameworks"];
        auto findDylib = [&](NSString *name) -> NSString * {
            NSString *root = [appDir stringByAppendingPathComponent:name];
            if ([fm fileExistsAtPath:root]) return root;
            NSString *infw = [fwDir stringByAppendingPathComponent:name];
            if ([fm fileExistsAtPath:infw]) return infw;
            return nil;
        };
        // 删除：根目录和 Frameworks 里的同名文件都删
        for (const std::string &n : zs_str_vec(removeNames, removeCount)) {
            NSString *name = [NSString stringWithUTF8String:n.c_str()];
            [fm removeItemAtPath:[appDir stringByAppendingPathComponent:name] error:nil];
            [fm removeItemAtPath:[fwDir stringByAppendingPathComponent:name] error:nil];
        }
        // 挪进 Frameworks：先暂存（签名时统一复制进去）
        for (const std::string &n : zs_str_vec(toFrameworksNames, toFrameworksCount)) {
            NSString *name = [NSString stringWithUTF8String:n.c_str()];
            NSString *src = findDylib(name);
            if (!src) continue;
            NSString *staged = [stageDir stringByAppendingPathComponent:name];
            [fm removeItemAtPath:staged error:nil];
            if ([fm copyItemAtPath:src toPath:staged error:nil]) {
                [fm removeItemAtPath:src error:nil];
                fwCopies.push_back(staged.UTF8String);
            }
        }
        // 挪到根目录并加载：暂存后交给 zsign 注入（复制进根目录 + 加弱加载命令）
        for (const std::string &n : zs_str_vec(toRootNames, toRootCount)) {
            NSString *name = [NSString stringWithUTF8String:n.c_str()];
            NSString *src = findDylib(name);
            if (!src) continue;
            NSString *staged = [stageDir stringByAppendingPathComponent:name];
            [fm removeItemAtPath:staged error:nil];
            if ([fm copyItemAtPath:src toPath:staged error:nil]) {
                [fm removeItemAtPath:src error:nil];
                injectVec.push_back(staged.UTF8String);
            }
        }
        // 走 LoadControl 的插件放进 Frameworks/，等宿主启动时扫描加载
        if (!fwCopies.empty()) {
            [fm createDirectoryAtPath:fwDir withIntermediateDirectories:YES attributes:nil error:nil];
            for (const std::string &p : fwCopies) {
                NSString *src = [NSString stringWithUTF8String:p.c_str()];
                NSString *dest = [fwDir stringByAppendingPathComponent:src.lastPathComponent];
                [fm removeItemAtPath:dest error:nil];
                [fm copyItemAtPath:src toPath:dest error:nil];
            }
        }
    }
    std::vector<std::string> stripVec = zs_str_vec(stripNames, stripCount);

    ZBundle bundle;
    bool ok = bundle.SignFolder(&zsa, folder, targetBundleId, "", "", injectVec, stripVec,
                                true, true, false, false);
    if (!ok) {
        ZFile::RemoveFolder(folder.c_str());
        zs_set_err(errBuf, errSize, "sign");
        return 3;
    }
    size_t pos = bundle.m_strAppFolder.rfind("Payload");
    if (pos == std::string::npos || pos == 0) {
        ZFile::RemoveFolder(folder.c_str());
        zs_set_err(errBuf, errSize, "payload");
        return 4;
    }
    std::string baseFolder = bundle.m_strAppFolder.substr(0, pos - 1);
    // 插件暂存目录不能进包：之前 stage/ 被一起打包进签名 IPA 根目录
    [[NSFileManager defaultManager] removeItemAtPath:
        [tmpDir stringByAppendingPathComponent:@"stage"] error:nil];
    // 压缩打包（之前 0 级存储，签完体积翻倍）；大包用 1 级保速度
    long long totalSize = 0;
    {
        NSString *base = [NSString stringWithUTF8String:baseFolder.c_str()];
        NSDirectoryEnumerator *en = [[NSFileManager defaultManager] enumeratorAtPath:base];
        NSString *rel;
        while ((rel = [en nextObject])) {
            NSDictionary *attrs = [en fileAttributes];
            if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular])
                totalSize += [attrs[NSFileSize] longLongValue];
        }
    }
    int zipLevel = totalSize > 200LL * 1024 * 1024 ? 1 : 6;
    if (!Zip::Archive(baseFolder.c_str(), outputPath, zipLevel)) {
        ZFile::RemoveFolder(folder.c_str());
        zs_set_err(errBuf, errSize, "archive");
        return 5;
    }
    // zsign 打包不写 unix 权限（external_attr=0）：补上主程序/扩展/框架
    // 可执行文件与 dylib 的 0755，其余 0644，避免扩展因无执行位起不来
    {
        NSString *exeRel = nil;
        if (appDir) {
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                [appDir stringByAppendingPathComponent:@"Info.plist"]];
            NSString *exe = info[@"CFBundleExecutable"];
            if (exe.length)
                exeRel = [NSString stringWithFormat:@"Payload/%@/%@", appDir.lastPathComponent, exe];
        }
        zip_fix_permissions(outputPath, exeRel ? exeRel.UTF8String : NULL);
    }
    ZFile::RemoveFolder(folder.c_str());
    return 0;
}
