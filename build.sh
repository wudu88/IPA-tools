#!/bin/bash
# 构建 IPA工具（未签名 IPA）
# 依赖：clang/clang++、iPhoneOS SDK、ld64.lld（或 Xcode 自带链接器）、zip
# 可用环境变量覆盖：CLANG、CLANGXX、SDKROOT、LD64、DEPLOYMENT_TARGET
# 例：SDKROOT=$(xcrun --sdk iphoneos --show-sdk-path) ./build.sh
set -e
cd "$(dirname "$0")"

TOOLCHAIN="${TOOLCHAIN:-$HOME/workspace/toolchain}"
CLANG="${CLANG:-$TOOLCHAIN/llvm/bin/clang}"
CLANGXX="${CLANGXX:-$TOOLCHAIN/llvm/bin/clang++}"
[ -x "$CLANG" ] || CLANG="$(command -v clang)"
[ -x "$CLANGXX" ] || CLANGXX="$(command -v clang++)"
SDK="${SDKROOT:-$TOOLCHAIN/iPhoneOS16.5.sdk}"
if [ ! -d "$SDK" ] && command -v xcrun >/dev/null 2>&1; then
  SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
fi
LD64="${LD64:-$TOOLCHAIN/llvm/bin/ld64.lld}"
DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-15.0.0}"
SDK_VERSION="${SDK_VERSION:-16.5.0}"
if [ -d "$TOOLCHAIN/compat/lib/x86_64-linux-gnu" ]; then
  export LD_LIBRARY_PATH="$TOOLCHAIN/compat/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

APP=build/Payload/SDKPatcher.app
rm -rf build
mkdir -p "$APP" build/obj
TGT="-target arm64-apple-ios$DEPLOYMENT_TARGET -isysroot $SDK"
ZSINC="-Ivendor/zsign/src -Ivendor/zsign/src/common -Ivendor/zsign/src/third-party -Ivendor/zsign/src/third-party/zlib -Ivendor/zsign/src/third-party/minizip -Ivendor/openssl/include"
CXXSTD="-nostdinc++ -I$SDK/usr/include/c++/v1"

for f in src/main.m src/AppDelegate.m src/SceneDelegate.m src/ViewController.m src/CertStore.m src/CertViewController.m src/SignedStore.m src/SignedViewController.m src/SignRunner.m src/PluginPickViewController.m src/CertPickViewController.m src/InstallFlow.m src/ShareDomainConfigViewController.m src/LogStore.m src/SourceStore.m src/DownloadManager.m src/SourcesViewController.m src/SourceDetailViewController.m src/SourceAppViewController.m; do
  "$CLANG" $TGT -fobjc-arc -O2 -D_DARWIN_C_SOURCE -Wno-error=implicit-function-declaration \
    -c "$f" -o "build/obj/$(basename "$f" .m).o"
done
"$CLANG" $TGT -O2 -D_DARWIN_C_SOURCE -Wno-error=implicit-function-declaration -c src/patcher.c -o build/obj/patcher.o
"$CLANG" $TGT -O2 -D_DARWIN_C_SOURCE -Wno-error=implicit-function-declaration -c src/zip.c -o build/obj/zip.o

"$CLANGXX" $TGT -fobjc-arc -O2 -std=c++11 $CXXSTD $ZSINC -DZSIGN_VERSION=1.1.3 \
  -c src/zs_bridge.mm -o build/obj/zs_bridge.o
"$CLANGXX" $TGT -fobjc-arc -O2 -std=c++11 $CXXSTD $ZSINC \
  -c src/InstallServer.mm -o build/obj/InstallServer.o
"$CLANGXX" $TGT -fobjc-arc -O2 -std=c++11 $CXXSTD $ZSINC \
  -c src/ShareDomainConfig.mm -o build/obj/ShareDomainConfig.o

for f in vendor/zsign/src/*.cpp vendor/zsign/src/common/*.cpp; do
  "$CLANGXX" $TGT -O2 -std=c++11 -Wno-unused-result $CXXSTD $ZSINC -DZSIGN_VERSION=1.1.3 \
    -c "$f" -o "build/obj/zs_$(basename "$f" .cpp).o"
done
for f in vendor/zsign/src/third-party/zlib/*.c vendor/zsign/src/third-party/minizip/ioapi.c vendor/zsign/src/third-party/minizip/zip.c vendor/zsign/src/third-party/minizip/unzip.c; do
  "$CLANG" $TGT -O2 -Ivendor/zsign/src/third-party/zlib -Ivendor/zsign/src/third-party/minizip \
    -c "$f" -o "build/obj/zc_$(basename "$f" .c).o"
done

LDFLAGS=""
[ -x "$LD64" ] && LDFLAGS="-fuse-ld=$LD64"
"$CLANGXX" $TGT $LDFLAGS \
  -Wl,-platform_version,ios,$DEPLOYMENT_TARGET,$SDK_VERSION \
  -fobjc-arc -O2 \
  -framework Foundation -framework UIKit -framework UniformTypeIdentifiers -framework CoreGraphics -framework Security -framework CoreImage \
  -lcompression \
  -o "$APP/SDKPatcher" \
  build/obj/*.o \
  vendor/openssl/lib/legacyprov.o \
  vendor/openssl/lib/libssl.a vendor/openssl/lib/libcrypto.a \
  vendor/openssl/lib/liblegacy.a vendor/openssl/lib/libcommon.a

cp Info.plist "$APP/Info.plist"
cp -r Resources/*.lproj "$APP/"
cp Resources/icons/*.png "$APP/"
# 域名直达证书（可选，自备）：存在才打包；不存在则走本地 CA 信任流程
if [ -f Resources/install_fullchain.pem ] && [ -f Resources/install_key.pem ]; then
  cp Resources/install_fullchain.pem Resources/install_key.pem "$APP/"
fi
# LoadControl 本体（可选，第三方闭源二进制不随源码分发）：本地放入 Resources/ 后打包到 Bundled/
# 放根目录会被签名流程当插件注入主程序导致自身闪退，故放子目录
if [ -f Resources/LoadControl.dylib ]; then
  mkdir -p "$APP/Bundled" && cp Resources/LoadControl.dylib "$APP/Bundled/"
fi
rm -f SDKPatcher.ipa
cd build && zip -q -r ../SDKPatcher.ipa Payload && cd ..
ls -la SDKPatcher.ipa
