#pragma once

/// Whether the Core Foundation fix-up below took (for tests).
int runway_cf_swift_equality_installed(void);

/// Returns freed heap memory to the system where the C library can (glibc).
void runway_release_free_memory(void);
