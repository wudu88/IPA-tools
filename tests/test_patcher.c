#include <stdio.h>
#include <string.h>
#include "patcher.h"

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "usage: %s <macho> <target-sdk>\n", argv[0]); return 2; }
    uint32_t sdk = 0, minos = 0;
    int rc = macho_query_sdk(argv[1], &sdk, &minos);
    char b1[32], b2[32], b3[32];
    if (rc == 0) {
        format_version(sdk, b1, sizeof(b1));
        format_version(minos, b2, sizeof(b2));
        printf("query: sdk=%s minos=%s\n", b1, b2);
    } else {
        printf("query failed rc=%d\n", rc);
        return 1;
    }
    uint32_t target = 0;
    if (parse_version(argv[2], &target) != 0) { printf("bad version\n"); return 2; }
    patch_result_t res;
    rc = macho_patch_sdk(argv[1], target, &res);
    format_version(res.old_sdk, b1, sizeof(b1));
    format_version(res.minos, b2, sizeof(b2));
    format_version(target, b3, sizeof(b3));
    printf("patch rc=%d found=%d patched=%d old_sdk=%s minos=%s target=%s\n",
           rc, res.found, res.patched, b1, b2, b3);
    rc = macho_query_sdk(argv[1], &sdk, &minos);
    format_version(sdk, b1, sizeof(b1));
    printf("after: sdk=%s (rc=%d)\n", b1, rc);
    return 0;
}
