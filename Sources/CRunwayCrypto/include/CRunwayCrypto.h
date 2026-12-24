// CryptoKit's encryption and key agreement below Swift.
#ifndef RUNWAY_CRYPTO_H
#define RUNWAY_CRYPTO_H
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Fills `out` with cryptographically secure random bytes from the system. 0 on success.
int runway_crypto_random(uint8_t *out, size_t length);

/// Curve25519 Diffie-Hellman (RFC 7748), constant time. 0 on success, -1
/// when the result is all zeros (the peer sent a low-order point).
int runway_x25519(uint8_t out[32], const uint8_t scalar[32], const uint8_t point[32]);
/// The public key of a private one.
void runway_x25519_public(uint8_t out[32], const uint8_t scalar[32]);

typedef enum { RUNWAY_AES_GCM = 0, RUNWAY_CHACHA20_POLY1305 = 1 } RunwayAEAD;

/// Authenticated encryption by the system's library (OpenSSL's libcrypto on
/// Linux, CNG on Windows). `out` takes `length` bytes, `tag` 16.
/// 0 on success, -1 when the tag doesn't match, -2 when the system has no
/// such cipher (or takes no such key or nonce).
int runway_aead_seal(RunwayAEAD cipher, const uint8_t *key, size_t keyLength, const uint8_t *nonce, size_t nonceLength,
                     const uint8_t *aad, size_t aadLength, const uint8_t *in, size_t length, uint8_t *out, uint8_t tag[16]);
int runway_aead_open(RunwayAEAD cipher, const uint8_t *key, size_t keyLength, const uint8_t *nonce, size_t nonceLength,
                     const uint8_t *aad, size_t aadLength, const uint8_t *in, size_t length, uint8_t *out, const uint8_t tag[16]);

#ifdef __cplusplus
}
#endif
#endif
