# 第三方组件说明

本仓库包含以下第三方组件，各自遵循其原始许可证；使用/再分发前请核对上游许可证文本。

| 组件 | 位置 | 许可证（上游声明） |
|---|---|---|
| zsign（签名核心，不含命令行 main） | `vendor/zsign/` | MIT（以上游仓库声明为准） |
| OpenSSL（头文件 + 预编译静态库） | `vendor/openssl/` | Apache License 2.0 |
| zlib / minizip（zsign 自带） | `vendor/zsign/src/third-party/` | zlib License |
| miniz | `src/miniz.h` | Public domain / Unlicense（见文件头） |
| zip（kuba--/zip 风格单文件库） | `src/zip.c`、`src/zip.h` | MIT（见文件头） |
| nlohmann/json（zsign 自带） | `vendor/zsign/src/common/json.*` | MIT |

未包含：LoadControl 插件宿主为第三方闭源二进制，不随本仓库分发；如需使用请自行合法获取。
