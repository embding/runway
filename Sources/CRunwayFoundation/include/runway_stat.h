// Darwin's stat, lstat and fstat for Windows. Its C runtime has a stat too,
// but with times in whole seconds, sizes up to 2 GB, no file number and no
// lstat; this one has Darwin's fields, filled from the file's handle.
// In C because Swift lets one name be a type and a function only there.
#pragma once
#ifdef _WIN32
#include <stdint.h>
#include <time.h>

#ifdef __cplusplus
extern "C" {
#endif

struct runway_file_status {
    int32_t st_dev;
    uint16_t st_mode, st_nlink;
    uint64_t st_ino;
    uint32_t st_uid, st_gid;
    int32_t st_rdev;
    struct timespec st_atimespec, st_mtimespec, st_ctimespec, st_birthtimespec;
    int64_t st_size, st_blocks;
    int32_t st_blksize;
};

int runway_stat(const char *path, struct runway_file_status *out) __attribute__((swift_name("stat(_:_:)")));
int runway_lstat(const char *path, struct runway_file_status *out) __attribute__((swift_name("lstat(_:_:)")));
int runway_fstat(int fd, struct runway_file_status *out) __attribute__((swift_name("fstat(_:_:)")));

#ifdef __cplusplus
}
#endif
#endif
