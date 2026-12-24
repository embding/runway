// CGPDFDocument and CGPDFPage over PDFFile. Pages are drawn by the platform:
// Poppler's pdftoppm on Linux (run as a program, when installed), and the
// renderer a Windows module installs in CGPDFRendering. With none, pages
// measure and give their text but draw nothing.

import Foundation
import RunwayFoundation

public enum CGPDFBox: Int32, Sendable {
    case mediaBox = 0, cropBox, bleedBox, trimBox, artBox
    var key: String { ["MediaBox", "CropBox", "BleedBox", "TrimBox", "ArtBox"][Int(rawValue)] }
}

public enum CGPDFRendering {
    /// Draws one page (from 1) of a PDF into an upright RGBA image `width` pixels wide.
    nonisolated(unsafe) public static var renderer: (@Sendable (_ pdf: Data, _ page: Int, _ width: Int) -> CGImage?)?
}

public final class CGPDFDocument: @unchecked Sendable {
    let file: PDFFile
    public let data: Data

    public init?(data: Data) {
        guard let f = PDFFile(data) else { return nil }
        file = f
        self.data = data
    }
    public convenience init?(_ url: CFURL) {
        guard let d = try? Data(contentsOf: url as URL) else { return nil }
        self.init(data: d)
    }
    public convenience init?(_ provider: CGDataProvider) {
        guard let d = provider.data else { return nil }
        self.init(data: Data(referencing: d))
    }

    public var numberOfPages: Int { file.pages.count }
    public func page(at pageNumber: Int) -> CGPDFPage? {
        file.pages.indices.contains(pageNumber - 1) ? CGPDFPage(document: self, index: pageNumber - 1) : nil
    }
    public var isEncrypted: Bool { file.isEncrypted }
    public var isUnlocked: Bool { !file.isEncrypted }
    /// A document information entry (Title, Author…).
    public func informationString(_ key: String) -> String? {
        guard let b = file.resolve(file.info[key])?.bytes else { return nil }
        if b.starts(with: [0xFE, 0xFF]) { return String(bytes: b, encoding: .utf16) }
        return String(bytes: b, encoding: .windowsCP1252)
    }
}

public final class CGPDFPage: @unchecked Sendable {
    public let document: CGPDFDocument?
    private let index: Int
    private let lock = NSLock()
    private var rendered: (width: Int, image: CGImage)?

    init(document: CGPDFDocument, index: Int) { self.document = document; self.index = index }

    public var pageNumber: Int { index + 1 }
    public var rotationAngle: Int32 { Int32(document?.file.rotation(index) ?? 0) }

    public func getBoxRect(_ box: CGPDFBox) -> CGRect {
        guard let f = document?.file else { return .zero }
        let media = f.box(index, "MediaBox") ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        if box == .mediaBox { return media }
        let crop = f.box(index, "CropBox").map { $0.intersection(media) } ?? media
        return box == .cropBox ? crop : f.box(index, box.key)?.intersection(media) ?? crop
    }

    /// The page's text, in the order it is drawn, one line per line on the page.
    public var text: String { document.map { $0.isUnlocked ? $0.file.text(index) : "" } ?? "" }

    public func getDrawingTransform(_ box: CGPDFBox, rect: CGRect, rotate: Int32, preserveAspectRatio: Bool) -> CGAffineTransform {
        let b = getBoxRect(box)
        let angle = ((Int(rotationAngle) + Int(rotate)) % 360 + 360) % 360
        let size = angle % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
        guard size.width > 0, size.height > 0 else { return .identity }
        var sx = rect.width / size.width, sy = rect.height / size.height
        // Core Graphics never enlarges a page here.
        if preserveAspectRatio { sx = min(sx, sy, 1); sy = sx }
        let upright = CGAffineTransform(translationX: -b.midX, y: -b.midY)
            .concatenating(CGAffineTransform(rotationAngle: -CGFloat(angle) * .pi / 180))
        return upright.concatenating(CGAffineTransform(scaleX: sx, y: sy)).concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))
    }

    /// The media box as drawn, rotation applied, at least `width` pixels wide.
    public func image(width: Int) -> CGImage? {
        guard let document, document.isUnlocked else { return nil }
        let width = max(16, min(width, 6000))
        if let r = lock.withLock({ rendered }), r.width >= width { return r.image }
        guard let image = CGPDFRendering.renderer?(document.data, pageNumber, width) ?? Self.poppler(document.data, pageNumber, width) else { return nil }
        lock.withLock { rendered = (width, image) }
        return image
    }

    #if os(Linux)
    private static func poppler(_ pdf: Data, _ page: Int, _ width: Int) -> CGImage? {
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin").split(separator: ":").map { "\($0)/pdftoppm" }
        guard let tool = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("runway-pdf-\(UUID().uuidString)")
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("in.pdf"), stem = folder.appendingPathComponent("out")
        guard (try? pdf.write(to: source)) != nil else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["-f", "\(page)", "-l", "\(page)", "-singlefile", "-scale-to-x", "\(width)", "-scale-to-y", "-1", source.path, stem.path]
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        guard p.terminationStatus == 0, let ppm = try? Data(contentsOf: stem.appendingPathExtension("ppm")) else { return nil }
        return portablePixmap([UInt8](ppm))
    }
    #else
    private static func poppler(_ pdf: Data, _ page: Int, _ width: Int) -> CGImage? { nil }
    #endif

    /// A binary PPM (P6, 8-bit).
    static func portablePixmap(_ b: [UInt8]) -> CGImage? {
        guard b.starts(with: Array("P6".utf8)) else { return nil }
        var s = PDFScanner(b, at: 2)
        var header: [Int] = []
        while header.count < 3 {
            while s.i < b.count, PDFScanner.isSpace(b[s.i]) { s.i += 1 }
            let start = s.i
            while s.i < b.count, (48...57).contains(b[s.i]) { s.i += 1 }
            guard s.i > start, let n = Int(String(decoding: b[start..<s.i], as: UTF8.self)) else { return nil }
            header.append(n)
        }
        let at = s.i + 1, w = header[0], h = header[1]
        guard header[2] == 255, w > 0, h > 0, at + w * h * 3 <= b.count else { return nil }
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for k in 0..<(w * h) { rgba[k * 4] = b[at + k * 3]; rgba[k * 4 + 1] = b[at + k * 3 + 1]; rgba[k * 4 + 2] = b[at + k * 3 + 2] }
        return CGImage(width: w, height: h, rgba: rgba, hasAlpha: false)
    }
}

extension CGContext {
    /// Draws the page's crop box in its own coordinates, unrotated, as Core Graphics does.
    public func drawPDFPage(_ page: CGPDFPage) {
        let media = page.getBoxRect(.mediaBox)
        let angle = Int(page.rotationAngle)
        let t = ctm
        let scale = max(hypot(t.a, t.b), hypot(t.c, t.d))
        let shown = angle % 180 == 0 ? media.size : CGSize(width: media.height, height: media.width)
        guard let image = page.image(width: Int((shown.width * scale).rounded(.up))) else { return }
        saveGState()
        clip(to: page.getBoxRect(.cropBox))
        // The renderer turned the page upright; turn it back.
        translateBy(x: media.midX, y: media.midY)
        rotate(by: CGFloat(angle) * .pi / 180)
        draw(image, in: CGRect(x: -shown.width / 2, y: -shown.height / 2, width: shown.width, height: shown.height))
        restoreGState()
    }
}
