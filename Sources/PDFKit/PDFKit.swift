// PDFKit's document model over Core Graphics' CGPDFDocument: pages, their
// boxes, text and thumbnails. PDFView and annotations are not provided.

@_exported import AppKit
import CoreGraphics

public enum PDFDisplayBox: Int, Sendable { case mediaBox, cropBox, bleedBox, trimBox, artBox
    var cg: CGPDFBox { CGPDFBox(rawValue: Int32(rawValue))! }
}

public struct PDFDocumentAttribute: RawRepresentable, Hashable, Sendable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let titleAttribute = Self(rawValue: "Title")
    public static let authorAttribute = Self(rawValue: "Author")
    public static let subjectAttribute = Self(rawValue: "Subject")
    public static let creatorAttribute = Self(rawValue: "Creator")
    public static let producerAttribute = Self(rawValue: "Producer")
    public static let keywordsAttribute = Self(rawValue: "Keywords")
}

open class PDFDocument: NSObject, @unchecked Sendable {
    private let document: CGPDFDocument
    public private(set) var documentURL: URL?
    private let pages: [PDFPage]

    public init?(data: Data) {
        guard let d = CGPDFDocument(data: data) else { return nil }
        document = d
        pages = (1...max(1, d.numberOfPages)).compactMap { d.page(at: $0).map(PDFPage.init(page:)) }
        super.init()
        for p in pages { p.document = self }
    }
    public convenience init?(url: URL) {
        guard let d = try? Data(contentsOf: url) else { return nil }
        self.init(data: d)
        documentURL = url
    }

    open var pageCount: Int { pages.count }
    open func page(at index: Int) -> PDFPage? { pages.indices.contains(index) ? pages[index] : nil }
    open func index(for page: PDFPage) -> Int { pages.firstIndex { $0 === page } ?? NSNotFound }
    open var isEncrypted: Bool { document.isEncrypted }
    open var isLocked: Bool { !document.isUnlocked }
    /// Decryption isn't implemented: no password unlocks.
    open func unlock(withPassword password: String) -> Bool { !isLocked }
    open var string: String? { isLocked ? nil : pages.compactMap(\.string).joined(separator: "\n") }
    open var documentAttributes: [AnyHashable: Any]? {
        var out: [AnyHashable: Any] = [:]
        for k in [PDFDocumentAttribute.titleAttribute, .authorAttribute, .subjectAttribute, .creatorAttribute, .producerAttribute, .keywordsAttribute] {
            if let v = document.informationString(k.rawValue) { out[k] = v }
        }
        return out
    }
    open func dataRepresentation() -> Data? { document.data }
    @discardableResult open func write(to url: URL) -> Bool { (try? document.data.write(to: url)) != nil }
}

open class PDFPage: NSObject, @unchecked Sendable {
    public let pageRef: CGPDFPage?
    public internal(set) weak var document: PDFDocument?
    init(page: CGPDFPage) { pageRef = page; super.init() }

    open var label: String? { pageRef.map { "\($0.pageNumber)" } }
    open var rotation: Int { Int(pageRef?.rotationAngle ?? 0) }
    open func bounds(for box: PDFDisplayBox) -> NSRect { pageRef?.getBoxRect(box.cg) ?? .zero }
    open var string: String? { pageRef?.text }
    open var numberOfCharacters: Int { string?.utf16.count ?? 0 }

    /// Draws the page upright (its rotation applied) with the box's corner at its origin.
    open func draw(with box: PDFDisplayBox, to context: CGContext) {
        guard let page = pageRef else { return }
        guard rotation != 0 else { return context.drawPDFPage(page) }
        let b = bounds(for: box)
        let size = rotation % 180 == 0 ? b.size : NSSize(width: b.height, height: b.width)
        context.saveGState()
        context.concatenate(page.getDrawingTransform(box.cg, rect: CGRect(origin: b.origin, size: size), rotate: 0, preserveAspectRatio: false))
        context.drawPDFPage(page)
        context.restoreGState()
    }

    /// The page on white, fitted to `size`.
    open func thumbnail(of size: NSSize, for box: PDFDisplayBox) -> NSImage {
        let b = bounds(for: box)
        let shown = rotation % 180 == 0 ? b.size : NSSize(width: b.height, height: b.width)
        guard let page = pageRef, shown.width > 0, shown.height > 0, size.width > 0, size.height > 0 else { return NSImage(size: size) }
        let scale = min(size.width / shown.width, size.height / shown.height)
        let w = max(1, Int((shown.width * scale).rounded())), h = max(1, Int((shown.height * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return NSImage(size: size) }
        let r = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(r)
        ctx.scaleBy(x: CGFloat(w) / shown.width, y: CGFloat(h) / shown.height)
        ctx.concatenate(page.getDrawingTransform(box.cg, rect: CGRect(origin: .zero, size: shown), rotate: 0, preserveAspectRatio: false))
        ctx.drawPDFPage(page)
        guard let image = ctx.makeImage() else { return NSImage(size: size) }
        return NSImage(cgImage: image, size: NSSize(width: w, height: h))
    }
}
