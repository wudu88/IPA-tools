// ShareConfig.h — 域名直达分发的本地配置（开源版占位）
//
// 默认全部留空：应用照常构建与运行，本机/局域网安装走本地 CA + 信任流程，
// 域名直达（免信任）功能不启用。
//
// 如需启用域名直达，请在本机填写你自己的配置，不要把填好真实值的文件提交到仓库
// （.gitignore 已忽略 ShareConfig.local.h；新建该文件、只写下面两行真实值即可，
//  构建时自动优先使用且不覆盖本文件，见 README「配置」一节）
//    static NSString * const kShareDomain = @"example.com";
//    static NSString * const kShareLocalHost = @"i.example.com";
//   1. 拥有一个域名，DNS 托管在 DNSPod；
//   2. 为该域名申请通配符证书（*.example.com），把证书链与私钥分别保存为
//      Resources/install_fullchain.pem 与 Resources/install_key.pem（已被 .gitignore 忽略）；
//   3. 把下面 kShareDomain 改为你的域名、kShareLocalHost 改为指向 127.0.0.1 的子域名；
//   4. DNSPod 令牌不要写进源码：首次分发时在应用内输入，令牌只存本机钥匙串。
#pragma once
#import <Foundation/Foundation.h>
#if __has_include("ShareConfig.local.h")
#include "ShareConfig.local.h"
#else

// 分发域名（留空 = 不启用域名直达），例如 @"example.com"
static NSString * const kShareDomain = @"";
// 本机直装子域名，需在 DNS 中解析到 127.0.0.1，例如 @"i.example.com"；留空走 127.0.0.1 + 本地 CA
static NSString * const kShareLocalHost = @"";
#endif
