// 模拟 App 内的完整流水线：解包 -> 改主程序 -> 改 DTSDKName(由调用方做，这里略) -> 重打包 -> 修权限
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <dirent.h>
#include <sys/stat.h>
#include "patcher.h"
#include "zip.h"

static int add_dir(struct zip_t *zip, const char *root, const char *rel) {
    char full[4096];
    snprintf(full, sizeof(full), "%s/%s", root, rel);
    DIR *d = opendir(full);
    if (!d) return -1;
    struct dirent *e;
    while ((e = readdir(d))) {
        if (e->d_name[0] == '.') continue;
        char child_rel[4096], child_full[4096];
        snprintf(child_rel, sizeof(child_rel), "%s/%s", rel, e->d_name);
        snprintf(child_full, sizeof(child_full), "%s/%s", root, child_rel);
        struct stat st;
        if (stat(child_full, &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) {
            if (add_dir(zip, root, child_rel) != 0) { closedir(d); return -1; }
        } else if (S_ISREG(st.st_mode)) {
            if (zip_entry_open(zip, child_rel) < 0 || zip_entry_fwrite(zip, child_full) < 0) {
                closedir(d); return -1;
            }
            zip_entry_close(zip);
        }
    }
    closedir(d);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: %s <in.ipa> <out.ipa> <sdk>\n", argv[0]); return 2; }
    const char *work = "/tmp/pipe_work";
    char cmd[512];
    snprintf(cmd, sizeof(cmd), "rm -rf %s && mkdir -p %s", work, work);
    if (system(cmd) != 0) return 1;
    int rc = zip_extract(argv[1], work, NULL, NULL);
    printf("extract rc=%d\n", rc);
    if (rc != 0) return 1;

    char exe[4096];
    snprintf(exe, sizeof(exe), "%s/Payload/Test.app/Test", work);
    uint32_t target = 0;
    if (parse_version(argv[3], &target) != 0) return 2;
    patch_result_t res;
    rc = macho_patch_sdk(exe, target, &res);
    char ob[32];
    format_version(res.old_sdk, ob, sizeof(ob));
    printf("patch rc=%d found=%d patched=%d old=%s\n", rc, res.found, res.patched, ob);
    if (rc != 0) return 1;

    struct zip_t *zip = zip_open(argv[2], 0, 'w');
    if (!zip) return 1;
    rc = add_dir(zip, work, "Payload");
    zip_close(zip);
    printf("repack rc=%d\n", rc);
    if (rc != 0) return 1;
    rc = zip_fix_permissions(argv[2], "Payload/Test.app/Test");
    printf("fixperm rc=%d\n", rc);
    return rc != 0;
}
