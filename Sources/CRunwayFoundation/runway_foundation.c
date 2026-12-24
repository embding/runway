// A fix for swift-corelibs-foundation's Core Foundation, applied when the
// program loads.
//
// CFEqual and CFHash find an object's CF type in the word after its Swift
// header (CFRuntimeBase's `_cfinfo`). Foundation's own bridged classes keep
// their CF info there, but an app's NSObject subclass (NSFont, NSColor, a
// paragraph style, any custom attribute value) has no such field: the word
// is its first stored property, and when that happens to decode as type 0
// ("Not A Type"), CF calls that class's callbacks, which halt. So an
// NSMutableAttributedString with two adjacent runs holding different such
// objects crashes: inserting a run compares its attributes with its
// neighbour's to coalesce them (CFRunArrayInsert → CFBasicHashesAreEqual →
// CFEqual).
//
// Anything CF meets as "Not A Type" is a Swift object (real CF objects
// always have a registered type), so the fix gives that class equality and
// hashing by the Swift object's own `isEqual(_:)` and `hash`, through the
// bridge Foundation already installs for Swift objects. Nonzero garbage
// types already reach the bridge (their isa never matches the type's class).

#include "runway_foundation.h"

#if defined(__linux__)
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

// CFRuntimeClass (CFRuntime.h), up to the members patched here.
typedef struct {
    long version;
    const char *className;
    void (*init)(const void *);
    const void *(*copy)(const void *, const void *);
    void (*finalize)(const void *);
    unsigned char (*equal)(const void *, const void *);
    unsigned long (*hash)(const void *);
} RunwayCFRuntimeClass;

// The start of __CFSwiftBridge: its NSObject part (ForSwiftFoundationOnly.h).
typedef struct {
    unsigned long (*cfTypeID)(const void *);
    unsigned long (*hash)(const void *);
    bool (*isEqual)(const void *, const void *);
} RunwayNSObjectBridge;

static const RunwayNSObjectBridge *bridge;
static int installed;

static unsigned char swift_equal(const void *a, const void *b) {
    if (a == b) return 1;
    if (!a || !b || !bridge || !bridge->isEqual) return 0;
    return bridge->isEqual(a, b) ? 1 : 0;
}

static unsigned long swift_hash(const void *a) {
    if (!a || !bridge || !bridge->hash) return (unsigned long)(uintptr_t)a;
    return bridge->hash(a);
}

__attribute__((constructor)) static void runway_cf_install(void) {
    const RunwayCFRuntimeClass *(*get)(unsigned long) = (const RunwayCFRuntimeClass *(*)(unsigned long))dlsym(RTLD_DEFAULT, "_CFRuntimeGetClassWithTypeID");
    bridge = (const RunwayNSObjectBridge *)dlsym(RTLD_DEFAULT, "__CFSwiftBridge");
    if (!get || !bridge) return;
    RunwayCFRuntimeClass *cls = (RunwayCFRuntimeClass *)get(0);
    if (!cls || !cls->className || strcmp(cls->className, "Not A Type") != 0) return;
    // The class is constant data: make its page writable for the two pointers.
    long page = sysconf(_SC_PAGESIZE);
    uintptr_t start = (uintptr_t)&cls->equal & ~(uintptr_t)(page - 1);
    uintptr_t end = ((uintptr_t)(&cls->hash + 1) + page - 1) & ~(uintptr_t)(page - 1);
    if (mprotect((void *)start, end - start, PROT_READ | PROT_WRITE) != 0) return;
    cls->equal = swift_equal;
    cls->hash = swift_hash;
    mprotect((void *)start, end - start, PROT_READ);
    installed = 1;
}

int runway_cf_swift_equality_installed(void) { return installed; }

#elif defined(_WIN32)
// Foundation.dll exports neither the class nor the bridge, so the class is
// found by its name in the DLL's data, and Swift's equality comes from
// RunwayFoundation (CoreFoundationEquality.swift) where it's linked in.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <string.h>

typedef struct {
    int64_t version;
    const char *className;
    void *init, *copy, *finalize;
    unsigned char (*equal)(const void *, const void *);
    uint64_t (*hash)(const void *);
} RunwayCFRuntimeClass;

unsigned char runway_swift_equal(const void *a, const void *b);
uint64_t runway_swift_hash(const void *a);
unsigned char runway_plain_equal(const void *a, const void *b) { return a == b; }
uint64_t runway_plain_hash(const void *a) { return (uint64_t)a; }
#pragma comment(linker, "/alternatename:runway_swift_equal=runway_plain_equal")
#pragma comment(linker, "/alternatename:runway_swift_hash=runway_plain_hash")

static int installed;

__attribute__((constructor)) static void runway_cf_install(void) {
    const uint8_t *base = (const uint8_t *)GetModuleHandleW(L"Foundation.dll");
    if (!base) return;
    const IMAGE_NT_HEADERS *nt = (const IMAGE_NT_HEADERS *)(base + ((const IMAGE_DOS_HEADER *)base)->e_lfanew);
    const IMAGE_SECTION_HEADER *sections = IMAGE_FIRST_SECTION(nt);
    static const char name[] = "\0Not A Type";
    const char *found = NULL;
    for (int i = 0; i < nt->FileHeader.NumberOfSections && !found; i++) {
        if (memcmp(sections[i].Name, ".rdata", 7) != 0) continue;
        const char *p = (const char *)base + sections[i].VirtualAddress, *end = p + sections[i].Misc.VirtualSize - sizeof name;
        for (; p < end; p++) {
            p = memchr(p, 0, end - p);
            if (!p) break;
            if (memcmp(p, name, sizeof name) == 0) { found = p + 1; break; }
        }
    }
    if (!found) return;
    MEMORY_BASIC_INFORMATION page;
    for (int i = 0; i < nt->FileHeader.NumberOfSections; i++) {
        if (memcmp(sections[i].Name, ".rdata", 7) != 0 && memcmp(sections[i].Name, ".data", 6) != 0) continue;
        const uint8_t *start = base + sections[i].VirtualAddress, *end = start + sections[i].Misc.VirtualSize;
        for (const uint8_t *p = start; p + sizeof(RunwayCFRuntimeClass) <= end; p += 8) {
            RunwayCFRuntimeClass *cls = (RunwayCFRuntimeClass *)p;
            if (cls->className != found || cls->version != 0 || !cls->equal || !cls->hash) continue;
            // Both must be Foundation's code before they're replaced.
            if (!VirtualQuery((const void *)cls->equal, &page, sizeof page) || page.AllocationBase != (void *)base) continue;
            DWORD old;
            if (!VirtualProtect(cls, sizeof *cls, PAGE_READWRITE, &old)) return;
            cls->equal = runway_swift_equal;
            cls->hash = runway_swift_hash;
            VirtualProtect(cls, sizeof *cls, old, &old);
            installed = 1;
            return;
        }
    }
}

int runway_cf_swift_equality_installed(void) { return installed; }

#else
int runway_cf_swift_equality_installed(void) { return 0; }
#endif

#if defined(__GLIBC__)
#include <malloc.h>
void runway_release_free_memory(void) { malloc_trim(0); }
#else
void runway_release_free_memory(void) {}
#endif
