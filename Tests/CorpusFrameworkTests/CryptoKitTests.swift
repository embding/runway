// CryptoKit against published test vectors.

import CryptoKit
import Foundation
import XCTest

final class CryptoKitTests: XCTestCase {
    private func hex(_ s: String) -> Data {
        var out = Data(), i = s.startIndex
        while i < s.endIndex { let j = s.index(i, offsetBy: 2); out.append(UInt8(s[i..<j], radix: 16)!); i = j }
        return out
    }
    private func data(_ k: SymmetricKey) -> Data { k.withUnsafeBytes { Data($0) } }

    /// RFC 7748, section 6.1.
    func testX25519() throws {
        let a = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"))
        let b = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hex("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb"))
        XCTAssertEqual(a.publicKey.rawRepresentation, hex("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a"))
        XCTAssertEqual(b.publicKey.rawRepresentation, hex("de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f"))
        let shared = hex("4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742")
        XCTAssertEqual(try a.sharedSecretFromKeyAgreement(with: b.publicKey).withUnsafeBytes { Data($0) }, shared)
        XCTAssertEqual(try b.sharedSecretFromKeyAgreement(with: a.publicKey).withUnsafeBytes { Data($0) }, shared)
    }

    func testLowOrderPointIsRefused() throws {
        let zero = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(count: 32))
        XCTAssertThrowsError(try Curve25519.KeyAgreement.PrivateKey().sharedSecretFromKeyAgreement(with: zero))
        XCTAssertThrowsError(try Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(count: 31)))
    }

    /// The GCM specification's test case 16 (AES-256, additional data).
    func testAESGCM() throws {
        let key = SymmetricKey(data: hex("feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308"))
        let plain = hex("d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39")
        let aad = hex("feedfacedeadbeeffeedfacedeadbeefabaddad2")
        let box = try AES.GCM.seal(plain, using: key, nonce: AES.GCM.Nonce(data: hex("cafebabefacedbaddecaf888")), authenticating: aad)
        XCTAssertEqual(box.ciphertext, hex("522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662"))
        XCTAssertEqual(box.tag, hex("76fc6ece0f4e1768cddf8853bb2d551b"))
        let again = try AES.GCM.SealedBox(combined: box.combined!)
        XCTAssertEqual(try AES.GCM.open(again, using: key, authenticating: aad), plain)
        XCTAssertThrowsError(try AES.GCM.open(again, using: key)) { XCTAssertEqual($0 as? CryptoKitError, .authenticationFailure) }
        XCTAssertThrowsError(try AES.GCM.open(again, using: SymmetricKey(size: .bits256), authenticating: aad))
        XCTAssertThrowsError(try AES.GCM.seal(plain, using: SymmetricKey(data: Data(count: 10))))
        // Nothing to encrypt is fine too.
        let empty = try AES.GCM.seal(Data(), using: key)
        XCTAssertEqual(try AES.GCM.open(empty, using: key), Data())
    }

    /// RFC 8439, section 2.8.2.
    func testChaChaPoly() throws {
        let key = SymmetricKey(data: Data((0x80...0x9f).map { UInt8($0) }))
        let plain = Data("Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.".utf8)
        let box = try ChaChaPoly.seal(plain, using: key, nonce: ChaChaPoly.Nonce(data: hex("070000004041424344454647")), authenticating: hex("50515253c0c1c2c3c4c5c6c7"))
        XCTAssertEqual(box.ciphertext.prefix(16), hex("d31a8d34648e60db7b86afbc53ef7ec2"))
        XCTAssertEqual(box.tag, hex("1ae10b594f09e26a7e902ecbd0600691"))
        XCTAssertEqual(try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: box.combined), using: key, authenticating: hex("50515253c0c1c2c3c4c5c6c7")), plain)
    }

    /// RFC 5869, test case 1.
    func testHKDF() {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(repeating: 0x0b, count: 22)), salt: hex("000102030405060708090a0b0c"),
                                         info: hex("f0f1f2f3f4f5f6f7f8f9"), outputByteCount: 42)
        XCTAssertEqual(data(key), hex("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"))
    }

    func testRandomKeysDiffer() {
        XCTAssertNotEqual(SymmetricKey(size: .bits256), SymmetricKey(size: .bits256))
        XCTAssertEqual(SymmetricKey(size: .bits192).bitCount, 192)
    }
}
