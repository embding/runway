/* The system's SQLite: libsqlite3 on Linux, the winsqlite3 that's part of Windows. */
#pragma once
#ifdef _WIN32
#include <winsqlite/winsqlite3.h>
#else
#include <sqlite3.h>
#endif
