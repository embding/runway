// X25519 after TweetNaCl (Bernstein, van Gastel, Janssen, Lange, Schwabe,
// Smetsers; public domain): small, and free of secret-dependent branches and
// memory accesses. CNG has no way to derive a raw key's public half, so both
// platforms use this one.

#include "CRunwayCrypto.h"

typedef int64_t gf[16];
static const gf k121665 = {0xDB41, 1};

static void carry(gf o) {
    for (int i = 0; i < 16; i++) {
        o[i] += (int64_t)1 << 16;
        int64_t c = o[i] >> 16;
        o[(i + 1) * (i < 15)] += c - 1 + 37 * (c - 1) * (i == 15);
        o[i] -= c * 65536;
    }
}

/// Swaps p and q when b is 1, without branching on it.
static void cswap(gf p, gf q, int b) {
    int64_t mask = ~((int64_t)b - 1);
    for (int i = 0; i < 16; i++) {
        int64_t t = mask & (p[i] ^ q[i]);
        p[i] ^= t;
        q[i] ^= t;
    }
}

static void pack(uint8_t *o, const gf n) {
    gf m, t;
    for (int i = 0; i < 16; i++) t[i] = n[i];
    carry(t); carry(t); carry(t);
    for (int j = 0; j < 2; j++) {
        m[0] = t[0] - 0xffed;
        for (int i = 1; i < 15; i++) {
            m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
            m[i - 1] &= 0xffff;
        }
        m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
        int b = (int)((m[15] >> 16) & 1);
        m[14] &= 0xffff;
        cswap(t, m, 1 - b);
    }
    for (int i = 0; i < 16; i++) { o[2 * i] = (uint8_t)(t[i] & 0xff); o[2 * i + 1] = (uint8_t)(t[i] >> 8); }
}

static void unpack(gf o, const uint8_t *n) {
    for (int i = 0; i < 16; i++) o[i] = n[2 * i] + ((int64_t)n[2 * i + 1] << 8);
    o[15] &= 0x7fff;
}

static void add(gf o, const gf a, const gf b) { for (int i = 0; i < 16; i++) o[i] = a[i] + b[i]; }
static void sub(gf o, const gf a, const gf b) { for (int i = 0; i < 16; i++) o[i] = a[i] - b[i]; }
static void mul(gf o, const gf a, const gf b) {
    int64_t t[31] = {0};
    for (int i = 0; i < 16; i++) for (int j = 0; j < 16; j++) t[i + j] += a[i] * b[j];
    for (int i = 0; i < 15; i++) t[i] += 38 * t[i + 16];
    for (int i = 0; i < 16; i++) o[i] = t[i];
    carry(o);
    carry(o);
}

static void invert(gf o, const gf in) {
    gf c;
    for (int i = 0; i < 16; i++) c[i] = in[i];
    for (int i = 253; i >= 0; i--) {
        mul(c, c, c);
        if (i != 2 && i != 4) mul(c, c, in);
    }
    for (int i = 0; i < 16; i++) o[i] = c[i];
}

int runway_x25519(uint8_t out[32], const uint8_t scalar[32], const uint8_t point[32]) {
    uint8_t z[32];
    gf x, a, b, c, d, e, f;
    for (int i = 0; i < 32; i++) z[i] = scalar[i];
    z[31] = (uint8_t)((scalar[31] & 127) | 64);
    z[0] &= 248;
    unpack(x, point);
    for (int i = 0; i < 16; i++) { b[i] = x[i]; d[i] = a[i] = c[i] = 0; }
    a[0] = d[0] = 1;
    for (int i = 254; i >= 0; i--) {
        int r = (z[i >> 3] >> (i & 7)) & 1;
        cswap(a, b, r);
        cswap(c, d, r);
        add(e, a, c); sub(a, a, c); add(c, b, d); sub(b, b, d);
        mul(d, e, e); mul(f, a, a); mul(a, c, a); mul(c, b, e);
        add(e, a, c); sub(a, a, c); mul(b, a, a); sub(c, d, f);
        mul(a, c, k121665); add(a, a, d); mul(c, c, a); mul(a, d, f);
        mul(d, b, x); mul(b, e, e);
        cswap(a, b, r);
        cswap(c, d, r);
    }
    invert(c, c);
    mul(a, a, c);
    pack(out, a);
    volatile uint8_t *wipe = z;
    for (int i = 0; i < 32; i++) wipe[i] = 0;
    uint8_t any = 0;
    for (int i = 0; i < 32; i++) any |= out[i];
    return any ? 0 : -1;
}

void runway_x25519_public(uint8_t out[32], const uint8_t scalar[32]) {
    static const uint8_t base[32] = {9};
    runway_x25519(out, scalar, base);
}
