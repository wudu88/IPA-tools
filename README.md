# IPA工具（IPA Tools）

在 iPhone / iPad 上直接运行的 IPA 修改、签名与安装工具，原创分享安装：扫码即可把签名好的应用分发到其他设备安装（Objective-C / Objective-C++，iOS 原生组件 UI，中英双语）。无需电脑：导入 IPA 后可在手机上改参数、注入插件、用自己的证书签名，并本机一键直装或扫码分发给其他设备。

当前版本：4.9.38（build 186），Bundle ID `com.du.ipatools`，最低 iOS 15.0。

## 功能

- **修改**：显示名称、Bundle ID、版本号、最低系统版本、SDK 版本戳、iPad 全屏、文件共享、ProMotion、游戏模式、图标替换等参数修改；插件（dylib / .deb）导入、排序、注入方式选择（通过主程序 / 通过 LoadControl）。
- **签名**：证书（p12 + 描述文件）导入与管理、权限查看、批量签名、签名永不自动改应用 ID（手动修改除外）。
- **应用库**：已签名应用管理、批量导入、分享导入（IPA / 证书 / 插件 / zip 自动识别）。
- **发现**：AltStore 格式软件源订阅、跨源搜索、版本分组、下载后直接处理/签名。
- **安装与分发**：应用内本地 CA + HTTPS OTA 安装服务；本机一键直装；扫码分发给其他设备（局域网/热点）；可选的域名直达免信任分发（见「配置」）。
- 全应用日志（可导出），方便排查签名/分发问题。

## 分享安装（原创功能）

签名好的应用不用电脑、不用数据线，就能直接装到自己或别人的设备上，这是本工具的原创核心功能：

- **本机一键直装**：应用内起本地 HTTPS 安装服务，点「为本机安装」即可走系统 OTA 流程直接安装，不用先导出再想办法装回来。
- **扫码分发给其他设备**：点「为其他设备安装」生成二维码，对方用相机扫码打开分发页，点「安装」即可，应用包由你的手机直接提供下载。
- **热点分发**：没有共同 WiFi 也没关系，开启本机个人热点让对方连接，再刷新二维码扫码即可；分发页会显示当前分发 IP，方便排查扫码打不开的问题。
- **零设置接收方**：接收方不需要安装任何工具、不需要注册账号，扫码、点安装两步完成；可选配置域名直达后（见「配置」），连信任描述文件都不用装。

## 构建

产物为**未签名 IPA**，需用自己的证书签名后安装（可用本工具自身或任意签名工具）。

依赖：clang / clang++、iPhoneOS SDK、ld64.lld（或 Xcode 链接器）、zip。

```bash
./build.sh            # 产物 SDKPatcher.ipa
```

在 macOS + Xcode 环境可指定 SDK：

```bash
SDKROOT=$(xcrun --sdk iphoneos --show-sdk-path) ./build.sh
```

可用环境变量：`CLANG`、`CLANGXX`、`SDKROOT`、`LD64`、`DEPLOYMENT_TARGET`、`SDK_VERSION`、`TOOLCHAIN`。

注意：`vendor/openssl/lib/` 为预编译的 arm64 iOS 静态库；如需在其他架构/环境构建，请自行编译 OpenSSL 并替换。

## 配置（可选：域名直达免信任分发）

> **不配置域名、通配证书和 DNSPod 令牌，不影响 IPA 修改、签名、应用库、发现等核心功能，只影响分享分发与本机直装的顺滑程度**：未配置时走本地 CA 信任流程（接收方需装 CA 描述文件并开启完全信任，多两步），配置后扫码直装免信任。

如需「对方扫码直接点安装、不用装信任描述文件」的域名直达方式，需要你自己的域名与证书，全部在应用内配置，不用改源码、不用重新编译：

1. 准备一个 DNS 托管在 DNSPod 的域名；
2. 为该域名申请通配符证书（覆盖 `*.你的域名`，如 Let's Encrypt 免费证书），准备好证书链 PEM 与私钥 PEM 两个文件；
3. 在 DNSPod 控制台创建 API 令牌（ID + Token）；
4. 打开应用，点修改页导航栏的齿轮按钮进入「域名直达配置」页，填写分发域名、本机子域名（默认 `i.<域名>`）、DNSPod 令牌，并导入证书链与私钥文件，保存启用。分享导入 `.pem/.crt/.cer/.key` 文件也会自动路由到该配置页预填。

保存时会校验：证书 SAN 覆盖通配域名与本机子域名、私钥与证书匹配、证书链完整、未过期，不合格会明确报错且不启用。私钥与令牌只存本机钥匙串，日志不会打印其内容。配置页显示证书到期日，30 天内到期会提醒，过期后自动回退本地 CA 流程、不中断分发；也可在配置页清除/更换配置。

自己编译的开发者也可以用编译时配置作为回退：把证书链与私钥保存为 `Resources/install_fullchain.pem` 与 `Resources/install_key.pem`，新建 `src/ShareConfig.local.h` 写 `kShareDomain` 与 `kShareLocalHost`（均已被 `.gitignore` 忽略，不要提交）。应用内用户配置优先于编译时配置。

## 目录结构

```
src/          应用源码（Objective-C / C / Objective-C++）
  ShareConfig.h   域名直达编译时配置占位（默认留空；应用内配置优先）
  ShareDomainConfig.*  域名直达配置存储与证书校验
vendor/
  zsign/      zsign 签名核心（第三方，见 THIRD_PARTY_NOTICES.md）
  openssl/    OpenSSL 头文件与预编译静态库（第三方）
Resources/    图标、本地化；可选的证书/LoadControl 本体本地放入（不入库）
tests/        主机侧测试源码
Info.plist    应用信息
build.sh      构建脚本
```

## 注意事项

- **LoadControl 本体不随源码分发**：它是第三方闭源插件宿主。需要「通过 LoadControl」注入方式时，请自行合法获取 `LoadControl.dylib` 放到 `Resources/`（已被忽略），构建时会自动打包到应用的 `Bundled/` 子目录；不放也不影响其他功能，应用内也可从插件库导入。
- 签名请使用你自己的证书；不要把证书、私钥、令牌提交到仓库（`.gitignore` 已覆盖常见类型）。
- 本工具仅供处理你有权处理的应用包；请遵守当地法律法规与平台规则。

## 许可证

本项目自有代码采用 MIT 许可证（见 `LICENSE`）。第三方组件（zsign、OpenSSL、zlib/minizip、miniz、zip 等）遵循各自许可证，见 `THIRD_PARTY_NOTICES.md`。
