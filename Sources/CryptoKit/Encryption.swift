// Encryption, key derivation and key agreement: AES.GCM and ChaChaPoly over
// the system's crypto library (OpenSSL's libcrypto, Windows' CNG), HKDF over
// the HMAC here, X25519 in C (Sources/CRunwayCrypto). Signatures and the
// NIST curves aren't covered.

import CRunwayCrypto
import Foundation

public enum CryptoKitError: Error, Equatable {
    case incorrectKeySize
    case incorrectParameterSize
    case authenticationFailure
    case underlyingCoreCryptoError(error: Int32)
    case wrapFailure
    case unwrapFailure
    case invalidParameter
}

/// Equal in time that doesn't depend on where they differ.
func constantTimeEqual<A: Collection, B: Collection>(_ a: A, _ b: B) -> Bool where A.Element == UInt8, B.Element == UInt8 {
    guard a.count == b.count else { return false }
    return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
}

func secureRandomBytes(_ count: Int) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: count)
    precondition(runway_crypto_random(&out, count) == 0, "The system's random number generator failed")
    return out
}

private func seal(_ cipher: RunwayAEAD, _ message: [UInt8], key: SymmetricKey, nonce: [UInt8], aad: [UInt8]) throws -> (ciphertext: [UInt8], tag: [UInt8]) {
    var out = [UInt8](repeating: 0, count: message.count), tag = [UInt8](repeating: 0, count: 16)
    let status = runway_aead_seal(cipher, key.bytes, key.bytes.count, nonce, nonce.count, aad, aad.count, message, message.count, &out, &tag)
    guard status == 0 else { throw CryptoKitError.underlyingCoreCryptoError(error: status) }
    return (out, tag)
}

private func open(_ cipher: RunwayAEAD, _ ciphertext: [UInt8], tag: [UInt8], key: SymmetricKey, nonce: [UInt8], aad: [UInt8]) throws -> Data {
    var out = [UInt8](repeating: 0, count: ciphertext.count)
    let status = runway_aead_open(cipher, key.bytes, key.bytes.count, nonce, nonce.count, aad, aad.count, ciphertext, ciphertext.count, &out, tag)
    guard status != -1 else { throw CryptoKitError.authenticationFailure }
    guard status == 0 else { throw CryptoKitError.underlyingCoreCryptoError(error: status) }
    return Data(out)
}

public enum AES {
    public enum GCM {
        public struct Nonce: Sendable, ContiguousBytes, Sequence {
            let bytes: [UInt8]
            /// 96 random bits.
            public init() { bytes = secureRandomBytes(12) }
            public init<D: DataProtocol>(data: D) throws {
                guard data.count >= 12 else { throw CryptoKitError.incorrectParameterSize }
                bytes = Array(data)
            }
            public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R { try bytes.withUnsafeBytes(body) }
            public func makeIterator() -> IndexingIterator<[UInt8]> { bytes.makeIterator() }
        }

        public struct SealedBox: Sendable {
            public let nonce: Nonce
            public let ciphertext: Data
            public let tag: Data
            /// Nonce, ciphertext and tag in one; nil when the nonce isn't 96 bits.
            public var combined: Data? { nonce.bytes.count == 12 ? Data(nonce.bytes) + ciphertext + tag : nil }
            public init<C: DataProtocol, T: DataProtocol>(nonce: Nonce, ciphertext: C, tag: T) throws {
                guard tag.count == 16 else { throw CryptoKitError.incorrectParameterSize }
                (self.nonce, self.ciphertext, self.tag) = (nonce, Data(ciphertext), Data(tag))
            }
            public init<D: DataProtocol>(combined: D) throws {
                guard combined.count >= 28 else { throw CryptoKitError.incorrectParameterSize }
                let all = Array(combined)
                try self.init(nonce: Nonce(data: Array(all.prefix(12))), ciphertext: Array(all[12..<all.count - 16]), tag: Array(all.suffix(16)))
            }
        }

        private static func check(_ key: SymmetricKey) throws {
            guard [128, 192, 256].contains(key.bitCount) else { throw CryptoKitError.incorrectKeySize }
        }
        public static func seal<P: DataProtocol, A: DataProtocol>(_ message: P, using key: SymmetricKey, nonce: Nonce? = nil, authenticating data: A) throws -> SealedBox {
            try check(key)
            let nonce = nonce ?? Nonce()
            let r = try CryptoKit.seal(RUNWAY_AES_GCM, Array(message), key: key, nonce: nonce.bytes, aad: Array(data))
            return try SealedBox(nonce: nonce, ciphertext: r.ciphertext, tag: r.tag)
        }
        public static func seal<P: DataProtocol>(_ message: P, using key: SymmetricKey, nonce: Nonce? = nil) throws -> SealedBox {
            try seal(message, using: key, nonce: nonce, authenticating: Data())
        }
        public static func open<A: DataProtocol>(_ box: SealedBox, using key: SymmetricKey, authenticating data: A) throws -> Data {
            try check(key)
            return try CryptoKit.open(RUNWAY_AES_GCM, Array(box.ciphertext), tag: Array(box.tag), key: key, nonce: box.nonce.bytes, aad: Array(data))
        }
        public static func open(_ box: SealedBox, using key: SymmetricKey) throws -> Data { try open(box, using: key, authenticating: Data()) }
    }
}

/// ChaCha20-Poly1305 (on Windows, from Windows 11 on: it throws before).
public enum ChaChaPoly {
    public struct Nonce: Sendable, ContiguousBytes, Sequence {
        let bytes: [UInt8]
        public init() { bytes = secureRandomBytes(12) }
        public init<D: DataProtocol>(data: D) throws {
            guard data.count == 12 else { throw CryptoKitError.incorrectParameterSize }
            bytes = Array(data)
        }
        public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R { try bytes.withUnsafeBytes(body) }
        public func makeIterator() -> IndexingIterator<[UInt8]> { bytes.makeIterator() }
    }

    public struct SealedBox: Sendable {
        public let nonce: Nonce
        public let ciphertext: Data
        public let tag: Data
        public var combined: Data { Data(nonce.bytes) + ciphertext + tag }
        public init<C: DataProtocol, T: DataProtocol>(nonce: Nonce, ciphertext: C, tag: T) throws {
            guard tag.count == 16 else { throw CryptoKitError.incorrectParameterSize }
            (self.nonce, self.ciphertext, self.tag) = (nonce, Data(ciphertext), Data(tag))
        }
        public init<D: DataProtocol>(combined: D) throws {
            guard combined.count >= 28 else { throw CryptoKitError.incorrectParameterSize }
            let all = Array(combined)
            try self.init(nonce: Nonce(data: Array(all.prefix(12))), ciphertext: Array(all[12..<all.count - 16]), tag: Array(all.suffix(16)))
        }
    }

    public static func seal<P: DataProtocol, A: DataProtocol>(_ message: P, using key: SymmetricKey, nonce: Nonce? = nil, authenticating data: A) throws -> SealedBox {
        guard key.bitCount == 256 else { throw CryptoKitError.incorrectKeySize }
        let nonce = nonce ?? Nonce()
        let r = try CryptoKit.seal(RUNWAY_CHACHA20_POLY1305, Array(message), key: key, nonce: nonce.bytes, aad: Array(data))
        return try SealedBox(nonce: nonce, ciphertext: r.ciphertext, tag: r.tag)
    }
    public static func seal<P: DataProtocol>(_ message: P, using key: SymmetricKey, nonce: Nonce? = nil) throws -> SealedBox {
        try seal(message, using: key, nonce: nonce, authenticating: Data())
    }
    public static func open<A: DataProtocol>(_ box: SealedBox, using key: SymmetricKey, authenticating data: A) throws -> Data {
        guard key.bitCount == 256 else { throw CryptoKitError.incorrectKeySize }
        return try CryptoKit.open(RUNWAY_CHACHA20_POLY1305, Array(box.ciphertext), tag: Array(box.tag), key: key, nonce: box.nonce.bytes, aad: Array(data))
    }
    public static func open(_ box: SealedBox, using key: SymmetricKey) throws -> Data { try open(box, using: key, authenticating: Data()) }
}

/// RFC 5869.
public struct HKDF<H: HashFunction>: Sendable {
    public static func extract<S: DataProtocol>(inputKeyMaterial: SymmetricKey, salt: S?) -> HashedAuthenticationCode<H> {
        let salt = salt.map { Array($0) } ?? []
        return HMAC<H>.authenticationCode(for: inputKeyMaterial.bytes, using: SymmetricKey(data: salt.isEmpty ? [UInt8](repeating: 0, count: H.byteCount) : salt))
    }
    public static func expand<P: ContiguousBytes, I: DataProtocol>(pseudoRandomKey prk: P, info: I?, outputByteCount: Int) -> SymmetricKey {
        precondition(outputByteCount <= 255 * H.byteCount, "HKDF makes at most 255 blocks")
        let key = SymmetricKey(data: prk), info = info.map { Array($0) } ?? []
        var out: [UInt8] = [], block: [UInt8] = [], counter: UInt8 = 1
        while out.count < outputByteCount {
            block = Array(HMAC<H>.authenticationCode(for: block + info + [counter], using: key))
            out += block
            counter &+= 1
        }
        return SymmetricKey(data: Array(out.prefix(outputByteCount)))
    }
    public static func deriveKey<S: DataProtocol, I: DataProtocol>(inputKeyMaterial: SymmetricKey, salt: S, info: I, outputByteCount: Int) -> SymmetricKey {
        expand(pseudoRandomKey: extract(inputKeyMaterial: inputKeyMaterial, salt: salt), info: info, outputByteCount: outputByteCount)
    }
    public static func deriveKey<I: DataProtocol>(inputKeyMaterial: SymmetricKey, info: I, outputByteCount: Int) -> SymmetricKey {
        deriveKey(inputKeyMaterial: inputKeyMaterial, salt: Data(), info: info, outputByteCount: outputByteCount)
    }
    public static func deriveKey<S: DataProtocol>(inputKeyMaterial: SymmetricKey, salt: S, outputByteCount: Int) -> SymmetricKey {
        deriveKey(inputKeyMaterial: inputKeyMaterial, salt: salt, info: Data(), outputByteCount: outputByteCount)
    }
    public static func deriveKey(inputKeyMaterial: SymmetricKey, outputByteCount: Int) -> SymmetricKey {
        deriveKey(inputKeyMaterial: inputKeyMaterial, salt: Data(), info: Data(), outputByteCount: outputByteCount)
    }
}

public struct SharedSecret: Sendable, ContiguousBytes, Hashable, CustomStringConvertible {
    let bytes: [UInt8]
    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R { try bytes.withUnsafeBytes(body) }
    public static func == (a: Self, b: Self) -> Bool { constantTimeEqual(a.bytes, b.bytes) }
    /// Never the secret itself.
    public var description: String { "SharedSecret: \(bytes.count) bytes" }

    public func hkdfDerivedSymmetricKey<H: HashFunction, S: DataProtocol, I: DataProtocol>(using hashFunction: H.Type, salt: S, sharedInfo: I, outputByteCount: Int) -> SymmetricKey {
        HKDF<H>.deriveKey(inputKeyMaterial: SymmetricKey(data: bytes), salt: salt, info: sharedInfo, outputByteCount: outputByteCount)
    }
    public func x963DerivedSymmetricKey<H: HashFunction, I: DataProtocol>(using hashFunction: H.Type, sharedInfo: I, outputByteCount: Int) -> SymmetricKey {
        var out: [UInt8] = [], counter: UInt32 = 1
        while out.count < outputByteCount {
            var h = H()
            h.update(data: bytes)
            h.update(data: Swift.withUnsafeBytes(of: counter.bigEndian) { Array($0) })
            h.update(data: sharedInfo)
            out += Array(h.finalize())
            counter += 1
        }
        return SymmetricKey(data: Array(out.prefix(outputByteCount)))
    }
}

public enum Curve25519 {
    /// X25519 (RFC 7748).
    public enum KeyAgreement {
        public struct PublicKey: Sendable {
            let bytes: [UInt8]
            public var rawRepresentation: Data { Data(bytes) }
            public init<D: ContiguousBytes>(rawRepresentation: D) throws {
                bytes = rawRepresentation.withUnsafeBytes { Array($0) }
                guard bytes.count == 32 else { throw CryptoKitError.incorrectKeySize }
            }
            init(bytes: [UInt8]) { self.bytes = bytes }
        }

        public struct PrivateKey: Sendable {
            let bytes: [UInt8]
            public let publicKey: PublicKey
            public var rawRepresentation: Data { Data(bytes) }
            public init() { self.init(bytes: secureRandomBytes(32)) }
            public init<D: ContiguousBytes>(rawRepresentation: D) throws {
                let bytes = rawRepresentation.withUnsafeBytes { Array($0) }
                guard bytes.count == 32 else { throw CryptoKitError.incorrectKeySize }
                self.init(bytes: bytes)
            }
            private init(bytes: [UInt8]) {
                self.bytes = bytes
                var pub = [UInt8](repeating: 0, count: 32)
                runway_x25519_public(&pub, bytes)
                publicKey = PublicKey(bytes: pub)
            }
            public func sharedSecretFromKeyAgreement(with publicKeyShare: PublicKey) throws -> SharedSecret {
                var out = [UInt8](repeating: 0, count: 32)
                guard runway_x25519(&out, bytes, publicKeyShare.bytes) == 0 else { throw CryptoKitError.invalidParameter }
                return SharedSecret(bytes: out)
            }
        }
    }
}
