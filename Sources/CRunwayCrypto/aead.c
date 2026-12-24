// AES-GCM and ChaCha20-Poly1305 by the system's own crypto library.

#include "CRunwayCrypto.h"

#if defined(_WIN32)

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <bcrypt.h>
#include <limits.h>
#pragma comment(lib, "bcrypt.lib")
#define OK(s) ((s) >= 0)
#define TAG_MISMATCH ((NTSTATUS)0xC000A002L)

int runway_crypto_random(uint8_t *out, size_t length) {
    return length <= ULONG_MAX && OK(BCryptGenRandom(NULL, out, (ULONG)length, BCRYPT_USE_SYSTEM_PREFERRED_RNG)) ? 0 : -2;
}

static int aead(int seal, RunwayAEAD cipher, const uint8_t *key, size_t keyLength, const uint8_t *nonce, size_t nonceLength,
                const uint8_t *aad, size_t aadLength, const uint8_t *in, size_t length, uint8_t *out, uint8_t *tag) {
    if (length > ULONG_MAX || aadLength > ULONG_MAX) return -2;
    BCRYPT_ALG_HANDLE algorithm = NULL;
    BCRYPT_KEY_HANDLE k = NULL;
    int result = -2;
    // CNG has ChaCha20-Poly1305 from Windows 11 on.
    if (!OK(BCryptOpenAlgorithmProvider(&algorithm, cipher == RUNWAY_AES_GCM ? L"AES" : L"CHACHA20_POLY1305", NULL, 0))) return -2;
    if (cipher == RUNWAY_AES_GCM && !OK(BCryptSetProperty(algorithm, BCRYPT_CHAINING_MODE, (PUCHAR)BCRYPT_CHAIN_MODE_GCM, sizeof(BCRYPT_CHAIN_MODE_GCM), 0))) goto done;
    if (!OK(BCryptGenerateSymmetricKey(algorithm, &k, NULL, 0, (PUCHAR)key, (ULONG)keyLength, 0))) goto done;
    BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO info;
    BCRYPT_INIT_AUTH_MODE_INFO(info);
    info.pbNonce = (PUCHAR)nonce;
    info.cbNonce = (ULONG)nonceLength;
    info.pbAuthData = (PUCHAR)aad;
    info.cbAuthData = (ULONG)aadLength;
    info.pbTag = tag;
    info.cbTag = 16;
    ULONG written = 0;
    NTSTATUS s = seal ? BCryptEncrypt(k, (PUCHAR)in, (ULONG)length, &info, NULL, 0, out, (ULONG)length, &written, 0)
                      : BCryptDecrypt(k, (PUCHAR)in, (ULONG)length, &info, NULL, 0, out, (ULONG)length, &written, 0);
    result = OK(s) ? 0 : (s == TAG_MISMATCH ? -1 : -2);
done:
    if (k) BCryptDestroyKey(k);
    BCryptCloseAlgorithmProvider(algorithm, 0);
    return result;
}

#else

#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <sys/random.h>

int runway_crypto_random(uint8_t *out, size_t length) {
    while (length > 0) {
        size_t n = length < 256 ? length : 256;
        if (getentropy(out, n) != 0) return -2;
        out += n;
        length -= n;
    }
    return 0;
}

// libcrypto's EVP interface, found at run time: no build dependency, and
// either OpenSSL 3 or 1.1 will do.
typedef struct {
    void *(*ctx_new)(void);
    void (*ctx_free)(void *);
    int (*ctx_ctrl)(void *, int, int, void *);
    int (*init)(void *, const void *, void *, const uint8_t *, const uint8_t *, int);
    int (*update)(void *, uint8_t *, int *, const uint8_t *, int);
    int (*final)(void *, uint8_t *, int *);
    const void *(*aes128)(void), *(*aes192)(void), *(*aes256)(void), *(*chacha)(void);
    int loaded;
} EVP;
static EVP evp;
static pthread_once_t once = PTHREAD_ONCE_INIT;

static void load(void) {
    static const char *names[] = {"libcrypto.so.3", "libcrypto.so.1.1", "libcrypto.so"};
    void *h = NULL;
    for (int i = 0; i < 3 && !h; i++) h = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
    if (!h) return;
#define SYM(field, name) if (!(*(void **)&evp.field = dlsym(h, name))) return
    SYM(ctx_new, "EVP_CIPHER_CTX_new");
    SYM(ctx_free, "EVP_CIPHER_CTX_free");
    SYM(ctx_ctrl, "EVP_CIPHER_CTX_ctrl");
    SYM(init, "EVP_CipherInit_ex");
    SYM(update, "EVP_CipherUpdate");
    SYM(final, "EVP_CipherFinal_ex");
    SYM(aes128, "EVP_aes_128_gcm");
    SYM(aes192, "EVP_aes_192_gcm");
    SYM(aes256, "EVP_aes_256_gcm");
    SYM(chacha, "EVP_chacha20_poly1305");
    evp.loaded = 1;
}

enum { SET_NONCE_LENGTH = 0x9, GET_TAG = 0x10, SET_TAG = 0x11 };

static int aead(int seal, RunwayAEAD cipher, const uint8_t *key, size_t keyLength, const uint8_t *nonce, size_t nonceLength,
                const uint8_t *aad, size_t aadLength, const uint8_t *in, size_t length, uint8_t *out, uint8_t *tag) {
    pthread_once(&once, load);
    if (!evp.loaded || length > INT_MAX || aadLength > INT_MAX || nonceLength > 1024) return -2;
    const void *type = cipher == RUNWAY_CHACHA20_POLY1305 ? (keyLength == 32 ? evp.chacha() : NULL)
        : keyLength == 16 ? evp.aes128() : keyLength == 24 ? evp.aes192() : keyLength == 32 ? evp.aes256() : NULL;
    if (!type) return -2;
    void *c = evp.ctx_new();
    if (!c) return -2;
    int n = 0, result = -2;
    uint8_t none[16];
    if (evp.init(c, type, NULL, NULL, NULL, seal) != 1) goto done;
    if (evp.ctx_ctrl(c, SET_NONCE_LENGTH, (int)nonceLength, NULL) != 1) goto done;
    if (evp.init(c, NULL, NULL, key, nonce, seal) != 1) goto done;
    if (!seal && evp.ctx_ctrl(c, SET_TAG, 16, tag) != 1) goto done;
    if (aadLength && evp.update(c, NULL, &n, aad, (int)aadLength) != 1) goto done;
    if (length && evp.update(c, out, &n, in, (int)length) != 1) goto done;
    if (evp.final(c, none, &n) != 1) { result = seal ? -2 : -1; goto done; }
    if (seal && evp.ctx_ctrl(c, GET_TAG, 16, tag) != 1) goto done;
    result = 0;
done:
    evp.ctx_free(c);
    return result;
}

#endif

int runway_aead_seal(RunwayAEAD cipher, const uint8_t *key, size_t keyLength, const uint8_t *nonce, size_t nonceLength,
                     const uint8_t *aad, size_t aadLength, const uint8_t *in, size_t length, uint8_t *out, uint8_t tag[16]) {
    return aead(1, cipher, key, keyLength, nonce, nonceLength, aad, aadLength, in, length, out, tag);
}

int runway_aead_open(RunwayAEAD cipher, const uint8_t *key, size_t keyLength, const uint8_t *nonce, size_t nonceLength,
                     const uint8_t *aad, size_t aadLength, const uint8_t *in, size_t length, uint8_t *out, const uint8_t tag[16]) {
    uint8_t t[16];
    for (int i = 0; i < 16; i++) t[i] = tag[i];
    return aead(0, cipher, key, keyLength, nonce, nonceLength, aad, aadLength, in, length, out, t);
}
