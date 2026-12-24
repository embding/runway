/*
 * The SQLite3 module: SQLite itself (public domain, sqlite.org), compiled in,
 * since Windows has no system copy and Linux's varies by distribution.
 *
 * Its symbols stay private to the app: WebKitGTK and GStreamer load the
 * system's libsqlite3 into the same process and must keep using that one.
 */
#if defined(_WIN32)
#define SQLITE_API
#else
#define SQLITE_API __attribute__((visibility("hidden")))
#define HAVE_USLEEP 1
#endif

#define SQLITE_ENABLE_FTS3 1
#define SQLITE_ENABLE_FTS3_PARENTHESIS 1
#define SQLITE_ENABLE_FTS4 1
#define SQLITE_ENABLE_FTS5 1
#define SQLITE_ENABLE_RTREE 1
#define SQLITE_ENABLE_COLUMN_METADATA 1
#define SQLITE_ENABLE_MATH_FUNCTIONS 1
/* What Apple's build enables: sqlite3_db_release_memory gives pages back. */
#define SQLITE_ENABLE_MEMORY_MANAGEMENT 1
#define SQLITE_THREADSAFE 1

#include "amalgamation/sqlite3.c"
