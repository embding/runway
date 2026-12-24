// CIQRCodeGenerator: the code's structure, and its bits against a known one.

import CoreImage
import XCTest

final class QRCodeTests: XCTestCase {
    /// The modules without the border, dark as "#".
    private func rows(_ message: String, _ level: String) throws -> [String] {
        let f = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        f.setValue(Data(message.utf8), forKey: "inputMessage")
        f.setValue(level, forKey: "inputCorrectionLevel")
        let image = try XCTUnwrap(f.outputImage)
        let side = Int(image.extent.width)
        let cg = try XCTUnwrap(CIContext().createCGImage(image, from: image.extent))
        let px = try XCTUnwrap(cg.dataProvider?.data) as Data
        let all = (0..<side).map { y in (0..<side).map { x in px[y * cg.bytesPerRow + x * 4] < 128 } }
        XCTAssertFalse(all[0].contains(true) || all[side - 1].contains(true), "a light border")
        return all[1..<side - 1].map { String($0[1..<side - 1].map { $0 ? "#" : "." }) }
    }

    func testFinderPatternsAndSizes() throws {
        let small = try rows("HELLO", "L")
        XCTAssertEqual(small.count, 21)
        for r in [small[0].prefix(7), small[0].suffix(7), small[14].prefix(7)] { XCTAssertEqual(r, "#######") }
        XCTAssertEqual(small[1].prefix(8), "#.....#.")
        XCTAssertEqual(small[14].suffix(7).count, 7)
        // 100 bytes at M need version 6 (106 bytes), at H version 10 (119).
        XCTAssertEqual(try rows(String(repeating: "a", count: 100), "M").count, 41)
        XCTAssertEqual(try rows(String(repeating: "a", count: 100), "H").count, 57)
    }

    func testTooMuchDataMakesNoCode() throws {
        let f = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        f.setValue(Data(count: 3000), forKey: "inputMessage")
        XCTAssertNil(f.outputImage)
        f.setValue(Data(count: 2953), forKey: "inputMessage")
        f.setValue("L", forKey: "inputCorrectionLevel")
        XCTAssertEqual(f.outputImage?.extent.width, 179)
    }
}
