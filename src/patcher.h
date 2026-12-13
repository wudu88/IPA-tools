#ifndef PATCHER_H
#define PATCHER_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int found;          // 找到的 LC_BUILD_VERSION / LC_VERSION_MIN_IPHONEOS 数量
    int patched;        // 实际改动的 sdk 字段数量
    uint32_t old_sdk;   // 第一个命令里原来的 sdk
    uint32_t minos;     // 第一个命令里的最低系统版本
} patch_result_t;

// 把 "27.2.1" / "27.3" 解析成 Mach-O 版本整数。成功返回 0。
int parse_version(const char *s, uint32_t *out);

// 把版本整数格式化成 "27.2.1"。
void format_version(uint32_t v, char *buf, size_t cap);

// 只读：查询一个 Mach-O（可 fat）第一个切片的当前 sdk / minos。成功返回 0。
int macho_query_sdk(const char *path, uint32_t *sdk_out, uint32_t *minos_out);

// 就地修改一个 Mach-O 文件里所有切片的 sdk 字段（不改 minos）。
// 只读写文件头部的加载命令区域，不整文件载入内存。
int macho_patch_sdk(const char *path, uint32_t target_sdk, patch_result_t *res);

// 就地修改一个 Mach-O 文件里所有切片的 minos 字段（不改 sdk）。
// res->patched 为改动的 minos 字段数，res->minos 为第一个切片原来的 minos。
int macho_patch_minos(const char *path, uint32_t target_minos, patch_result_t *res);

// 后处理：把 zip 里各条目的 unix 权限补上（主程序 0755，其余文件 0644，目录 0755）。
// exe_rel_path 是主程序在 zip 内的相对路径，如 "Payload/X.app/X"。
int zip_fix_permissions(const char *zip_path, const char *exe_rel_path);

#endif
