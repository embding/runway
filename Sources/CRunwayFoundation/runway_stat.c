#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <errno.h>
#include <io.h>
#include <stdlib.h>
#include "runway_stat.h"

// The one local user's ids, as getuid and getgid give (WindowsPOSIX.swift).
enum { uid = 501, gid = 20 };

static int fail(void) {
    switch (GetLastError()) {
    case ERROR_FILE_NOT_FOUND: case ERROR_PATH_NOT_FOUND: case ERROR_INVALID_NAME: case ERROR_BAD_NETPATH: errno = ENOENT; break;
    case ERROR_ACCESS_DENIED: errno = EACCES; break;
    default: errno = EIO;
    }
    return -1;
}

static struct timespec from_filetime(FILETIME t) {   // 100 ns ticks since 1601
    int64_t ticks = ((int64_t)t.dwHighDateTime << 32 | t.dwLowDateTime) - 116444736000000000LL;
    struct timespec s = { ticks / 10000000, (long)(ticks % 10000000) * 100 };
    return s;
}

static int status(HANDLE h, struct runway_file_status *out) {
    BY_HANDLE_FILE_INFORMATION i;
    if (!GetFileInformationByHandle(h, &i)) return fail();
    uint16_t write = i.dwFileAttributes & FILE_ATTRIBUTE_READONLY ? 0 : 0200;
    struct runway_file_status s = {0};
    s.st_dev = (int32_t)i.dwVolumeSerialNumber;
    s.st_ino = (uint64_t)i.nFileIndexHigh << 32 | i.nFileIndexLow;
    s.st_nlink = (uint16_t)min(i.nNumberOfLinks, 0xFFFF);
    s.st_uid = uid;
    s.st_gid = gid;
    s.st_mode = i.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT ? 0120755           // S_IFLNK
              : i.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY ? 0040500 | write       // S_IFDIR
              : 0100400 | write;                                                      // S_IFREG
    s.st_size = (int64_t)i.nFileSizeHigh << 32 | i.nFileSizeLow;
    s.st_blocks = (s.st_size + 511) / 512;
    s.st_blksize = 4096;
    s.st_atimespec = from_filetime(i.ftLastAccessTime);
    s.st_mtimespec = s.st_ctimespec = from_filetime(i.ftLastWriteTime);
    s.st_birthtimespec = from_filetime(i.ftCreationTime);
    *out = s;
    return 0;
}

// Opened for its attributes alone, which a file in use elsewhere allows;
// backup semantics are what opens folders.
static int status_of_path(const char *path, struct runway_file_status *out, DWORD flags) {
    int n = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
    wchar_t *wide = n > 0 ? malloc(n * sizeof *wide) : NULL;
    if (!wide) { errno = EINVAL; return -1; }
    MultiByteToWideChar(CP_UTF8, 0, path, -1, wide, n);
    HANDLE h = CreateFileW(wide, FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | flags, NULL);
    int r = h == INVALID_HANDLE_VALUE ? fail() : status(h, out);
    if (h != INVALID_HANDLE_VALUE) CloseHandle(h);
    free(wide);
    return r;
}

int runway_stat(const char *path, struct runway_file_status *out) { return status_of_path(path, out, 0); }
int runway_lstat(const char *path, struct runway_file_status *out) { return status_of_path(path, out, FILE_FLAG_OPEN_REPARSE_POINT); }

int runway_fstat(int fd, struct runway_file_status *out) {
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h == INVALID_HANDLE_VALUE || h == (HANDLE)-2) { errno = EBADF; return -1; }
    DWORD type = GetFileType(h);
    if (type == FILE_TYPE_DISK) return status(h, out);
    struct runway_file_status s = {0};
    s.st_mode = (type == FILE_TYPE_CHAR ? 0020000 : 0010000) | 0600;   // S_IFCHR, S_IFIFO
    *out = s;
    return 0;
}
#endif
