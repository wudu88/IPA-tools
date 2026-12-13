#include "patcher.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>

#define LC_VERSION_MIN_IPHONEOS 0x25
#define LC_BUILD_VERSION        0x32
#define LC_REQ_DYLD             0x80000000u

#define FAT_MAGIC    0xCAFEBABEu
#define FAT_MAGIC_64 0xCAFEBABFu
#define MH_MAGIC     0xFEEDFACEu
#define MH_MAGIC_64  0xFEEDFACFu

static uint32_t rd_be32(const unsigned char *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}
static uint32_t rd_le32(const unsigned char *p) {
    return ((uint32_t)p[3] << 24) | ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | p[0];
}
static uint64_t rd_be64(const unsigned char *p) {
    return ((uint64_t)rd_be32(p) << 32) | rd_be32(p + 4);
}
static uint32_t rd_x32(const unsigned char *p, int big_endian) {
    return big_endian ? rd_be32(p) : rd_le32(p);
}
static void wr_x32(unsigned char *p, uint32_t v, int big_endian) {
    if (big_endian) {
        p[0] = (v >> 24) & 0xFF; p[1] = (v >> 16) & 0xFF; p[2] = (v >> 8) & 0xFF; p[3] = v & 0xFF;
    } else {
        p[0] = v & 0xFF; p[1] = (v >> 8) & 0xFF; p[2] = (v >> 16) & 0xFF; p[3] = (v >> 24) & 0xFF;
    }
}

int parse_version(const char *s, uint32_t *out) {
    if (!s || !*s) return -1;
    unsigned long parts[3] = {0, 0, 0};
    int n = 0;
    const char *p = s;
    while (n < 3) {
        if (*p < '0' || *p > '9') return -1;
        unsigned long v = 0;
        while (*p >= '0' && *p <= '9') {
            v = v * 10 + (unsigned long)(*p - '0');
            if (v > 0xFFFF) return -1;
            p++;
        }
        parts[n++] = v;
        if (*p == '.') { p++; continue; }
        break;
    }
    if (*p != '\0') return -1;
    if (parts[0] > 255 || parts[1] > 255 || parts[2] > 255) return -1;
    *out = (uint32_t)((parts[0] << 16) | (parts[1] << 8) | parts[2]);
    return 0;
}

void format_version(uint32_t v, char *buf, size_t cap) {
    snprintf(buf, cap, "%u.%u.%u", (v >> 16) & 0xFFFF, (v >> 8) & 0xFF, v & 0xFF);
}

// 处理一个 thin 切片：fd 已打开，slice_off 是切片在文件中的偏移。
// do_patch=1 时把目标字段改成 target 并写回；which=0 改 sdk，which=1 改 minos。
// 同时把统计填进 res（res 可为 NULL）。
static int process_slice(int fd, uint64_t slice_off, int do_patch, int which,
                         uint32_t target, patch_result_t *res,
                         uint32_t *first_sdk, uint32_t *first_minos) {
    unsigned char hdr[32];
    if (pread(fd, hdr, sizeof(hdr), (off_t)slice_off) != (ssize_t)sizeof(hdr)) return -1;
    uint32_t magic_le = rd_le32(hdr);
    uint32_t magic_be = rd_be32(hdr);
    int big_endian, is64;
    if (magic_le == MH_MAGIC || magic_le == MH_MAGIC_64) {
        big_endian = 0; is64 = (magic_le == MH_MAGIC_64);
    } else if (magic_be == MH_MAGIC || magic_be == MH_MAGIC_64) {
        big_endian = 1; is64 = (magic_be == MH_MAGIC_64);
    } else {
        return -2; // 不是 Mach-O
    }
    uint32_t ncmds = rd_x32(hdr + 16, big_endian);
    uint32_t sizeofcmds = rd_x32(hdr + 20, big_endian);
    if (sizeofcmds > (64u << 20)) return -3;
    size_t hdrsize = is64 ? 32 : 28;
    size_t region = hdrsize + sizeofcmds;
    unsigned char *buf = (unsigned char *)malloc(region);
    if (!buf) return -4;
    if (pread(fd, buf, region, (off_t)slice_off) != (ssize_t)region) { free(buf); return -1; }

    size_t off = hdrsize;
    int found_here = 0;
    for (uint32_t i = 0; i < ncmds; i++) {
        if (off + 8 > region) break;
        uint32_t cmd = rd_x32(buf + off, big_endian);
        uint32_t cmdsize = rd_x32(buf + off + 4, big_endian);
        if (cmdsize < 8) break;
        uint32_t real_cmd = cmd & ~LC_REQ_DYLD;
        size_t patch_off = 0;
        uint32_t cur_minos = 0, cur_sdk = 0, cur_target = 0;
        if (real_cmd == LC_BUILD_VERSION && off + 20 <= region) {
            cur_minos = rd_x32(buf + off + 12, big_endian);
            cur_sdk = rd_x32(buf + off + 16, big_endian);
            patch_off = (which == 0) ? off + 16 : off + 12;
            cur_target = (which == 0) ? cur_sdk : cur_minos;
        } else if (real_cmd == LC_VERSION_MIN_IPHONEOS && off + 16 <= region) {
            cur_minos = rd_x32(buf + off + 8, big_endian);
            cur_sdk = rd_x32(buf + off + 12, big_endian);
            patch_off = (which == 0) ? off + 12 : off + 8;
            cur_target = (which == 0) ? cur_sdk : cur_minos;
        }
        if (patch_off) {
            found_here++;
            if (first_sdk && *first_sdk == 0xFFFFFFFFu) {
                *first_sdk = cur_sdk;
                if (first_minos) *first_minos = cur_minos;
            }
            if (do_patch && cur_target != target) {
                wr_x32(buf + patch_off, target, big_endian);
                uint64_t abs_off = slice_off + patch_off;
                unsigned char tmp[4];
                memcpy(tmp, buf + patch_off, 4);
                if (pwrite(fd, tmp, 4, (off_t)abs_off) != 4) { free(buf); return -1; }
                if (res) res->patched++;
            }
            if (res) res->found++;
        }
        off += cmdsize;
    }
    free(buf);
    return found_here > 0 ? 0 : -5;
}

static int macho_run(const char *path, int do_patch, int which, uint32_t target,
                     patch_result_t *res, uint32_t *sdk_out, uint32_t *minos_out) {
    int fd = open(path, do_patch ? O_RDWR : O_RDONLY);
    if (fd < 0) return -10;
    unsigned char head[8];
    if (pread(fd, head, sizeof(head), 0) != (ssize_t)sizeof(head)) { close(fd); return -1; }
    uint32_t magic_be = rd_be32(head);
    uint32_t first_sdk = 0xFFFFFFFFu, first_minos = 0;
    int rc = 0;
    if (magic_be == FAT_MAGIC || magic_be == FAT_MAGIC_64) {
        int is64 = (magic_be == FAT_MAGIC_64);
        uint32_t nfat = rd_be32(head + 4);
        size_t entry = is64 ? 32 : 20;
        size_t table_size = 8 + (size_t)nfat * entry;
        unsigned char *table = (unsigned char *)malloc(table_size);
        if (!table) { close(fd); return -4; }
        if (pread(fd, table, table_size, 0) != (ssize_t)table_size) { free(table); close(fd); return -1; }
        for (uint32_t i = 0; i < nfat; i++) {
            unsigned char *e = table + 8 + (size_t)i * entry;
            uint64_t slice_off = is64 ? rd_be64(e + 8) : rd_be32(e + 8);
            rc = process_slice(fd, slice_off, do_patch, which, target, res, &first_sdk, &first_minos);
            if (rc != 0) { free(table); close(fd); return rc; }
        }
        free(table);
    } else {
        rc = process_slice(fd, 0, do_patch, which, target, res, &first_sdk, &first_minos);
        if (rc != 0) { close(fd); return rc; }
    }
    if (res && first_sdk != 0xFFFFFFFFu) {
        res->old_sdk = first_sdk;
        res->minos = first_minos;
    }
    if (sdk_out && first_sdk != 0xFFFFFFFFu) *sdk_out = first_sdk;
    if (minos_out && first_sdk != 0xFFFFFFFFu) *minos_out = first_minos;
    close(fd);
    return 0;
}

int macho_query_sdk(const char *path, uint32_t *sdk_out, uint32_t *minos_out) {
    return macho_run(path, 0, 0, 0, NULL, sdk_out, minos_out);
}

int macho_patch_sdk(const char *path, uint32_t target_sdk, patch_result_t *res) {
    if (res) { res->found = 0; res->patched = 0; res->old_sdk = 0; res->minos = 0; }
    return macho_run(path, 1, 0, target_sdk, res, NULL, NULL);
}

int macho_patch_minos(const char *path, uint32_t target_minos, patch_result_t *res) {
    if (res) { res->found = 0; res->patched = 0; res->old_sdk = 0; res->minos = 0; }
    return macho_run(path, 1, 1, target_minos, res, NULL, NULL);
}

// ---- zip 权限后处理：遍历中央目录，补 unix 外部属性 ----
int zip_fix_permissions(const char *zip_path, const char *exe_rel_path) {
    FILE *f = fopen(zip_path, "r+b");
    if (!f) return -1;
    if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return -1; }
    long fsize = ftell(f);
    if (fsize < 22) { fclose(f); return -1; }
    // 从尾部找 EOCD (PK\x05\x06)，注释最长 65535
    long scan = fsize < (22 + 65536) ? fsize : (22 + 65536);
    unsigned char *tail = (unsigned char *)malloc((size_t)scan);
    if (!tail) { fclose(f); return -4; }
    if (fseek(f, fsize - scan, SEEK_SET) != 0 || fread(tail, 1, (size_t)scan, f) != (size_t)scan) {
        free(tail); fclose(f); return -1;
    }
    long eocd_rel = -1;
    for (long i = scan - 22; i >= 0; i--) {
        if (tail[i] == 0x50 && tail[i + 1] == 0x4B && tail[i + 2] == 0x05 && tail[i + 3] == 0x06) {
            eocd_rel = i; break;
        }
    }
    if (eocd_rel < 0) { free(tail); fclose(f); return -2; }
    unsigned char *eocd = tail + eocd_rel;
    uint32_t cd_count = (uint32_t)eocd[10] | ((uint32_t)eocd[11] << 8); // 总条目数（16 位）
    uint32_t cd_off = rd_le32(eocd + 16);
    free(tail);
    // 遍历中央目录头 (PK\x01\x02, 46 字节固定部分)
    long pos = (long)cd_off;
    for (uint32_t i = 0; i < cd_count; i++) {
        unsigned char ch[46];
        if (fseek(f, pos, SEEK_SET) != 0 || fread(ch, 1, 46, f) != 46) { fclose(f); return -1; }
        if (!(ch[0] == 0x50 && ch[1] == 0x4B && ch[2] == 0x01 && ch[3] == 0x02)) { fclose(f); return -3; }
        uint32_t name_len = (uint32_t)ch[28] | ((uint32_t)ch[29] << 8);
        uint32_t extra_len = (uint32_t)ch[30] | ((uint32_t)ch[31] << 8);
        uint32_t comment_len = (uint32_t)ch[32] | ((uint32_t)ch[33] << 8);
        char *name = (char *)malloc(name_len + 1);
        if (!name) { fclose(f); return -4; }
        if (fread(name, 1, name_len, f) != name_len) { free(name); fclose(f); return -1; }
        name[name_len] = '\0';
        int is_dir = (name_len > 0 && name[name_len - 1] == '/');
        int is_exe = (exe_rel_path && strcmp(name, exe_rel_path) == 0);
        if (!is_exe && !is_dir) {
            // 扩展/框架的可执行文件（父目录 .appex/.framework/.xctest 且文件名与
            // 包名相同）和所有 dylib 也要执行位，只给主程序会让扩展起不来
            const char *slash = strrchr(name, '/');
            const char *base = slash ? slash + 1 : name;
            size_t blen = strlen(base);
            if (blen > 6 && strcmp(base + blen - 6, ".dylib") == 0) {
                is_exe = 1;
            } else if (slash && !strchr(base, '.')) {
                const char *exts[] = {".appex/", ".framework/", ".xctest/", ".app/"};
                for (int e = 0; e < 4 && !is_exe; e++) {
                    const char *hit = strstr(name, exts[e]);
                    if (hit && hit + strlen(exts[e]) == base) {
                        size_t stem = (size_t)(hit - name);
                        const char *prev = name + stem;
                        while (prev > name && prev[-1] != '/') prev--;
                        if ((size_t)(hit - prev) == blen && strncmp(prev, base, blen) == 0)
                            is_exe = 1;
                    }
                }
            }
        }
        uint32_t mode = is_dir ? 0755u : (is_exe ? 0755u : 0644u);
        uint32_t ext_attr = (mode << 16);
        unsigned char ab[4];
        ab[0] = ext_attr & 0xFF; ab[1] = (ext_attr >> 8) & 0xFF;
        ab[2] = (ext_attr >> 16) & 0xFF; ab[3] = (ext_attr >> 24) & 0xFF;
        // 外部属性在中央目录头偏移 38 处；version made by 高字节设为 unix(3)
        if (fseek(f, pos + 38, SEEK_SET) != 0 || fwrite(ab, 1, 4, f) != 4) { free(name); fclose(f); return -1; }
        unsigned char vb = 0x03;
        // version made by 在偏移 4，低字节是 zip 版本，高字节是宿主系统；只改高字节
        if (fseek(f, pos + 5, SEEK_SET) != 0 || fwrite(&vb, 1, 1, f) != 1) { free(name); fclose(f); return -1; }
        free(name);
        pos += 46 + (long)name_len + (long)extra_len + (long)comment_len;
    }
    fclose(f);
    return 0;
}
