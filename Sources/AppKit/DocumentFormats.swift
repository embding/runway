// Rich text documents: Word (.docx), OpenDocument (.odt) and RTF read into
// attributed strings and written from them, through a small ZIP archive
// and XML reader. Text, paragraphs, bold, italic, underline, size and colour
// are kept; pictures, tables' borders and styles by name aren't. Legacy Word
// (.doc) gives its text.

import Foundation
import CoreGraphics
import RunwayCore
import RunwayFoundation
#if canImport(FoundationXML)
import FoundationXML
#endif

// MARK: ZIP

struct ZipArchive {
    private(set) var entries: [(name: String, data: Data)] = []

    init() {}
    mutating func add(_ name: String, _ text: String) { entries.append((name, Data(text.utf8))) }
    subscript(name: String) -> Data? { entries.first { $0.name == name }?.data }

    init?(_ data: Data) {
        let b = [UInt8](data)
        func u16(_ i: Int) -> Int { i + 2 <= b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        // The end of central directory, from the back.
        guard b.count >= 22, let end = stride(from: b.count - 22, through: max(0, b.count - 22 - 65535), by: -1).first(where: { u32($0) == 0x06054b50 }) else { return nil }
        var at = u32(end + 16)
        for _ in 0..<u16(end + 10) {
            guard at + 46 <= b.count, u32(at) == 0x02014b50 else { break }
            let method = u16(at + 10), packed = u32(at + 20), size = u32(at + 24), nameLength = u16(at + 28), local = u32(at + 42)
            guard at + 46 + nameLength <= b.count, local + 30 <= b.count else { break }
            let name = String(decoding: b[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            at += 46 + nameLength + u16(at + 30) + u16(at + 32)
            // A document's parts are small: an entry claiming more is a bomb.
            guard start + packed <= b.count, size < 256 << 20 else { continue }
            let raw = Data(b[start..<(start + packed)])
            if method == 0 { entries.append((name, raw)) }
            else if method == 8, let out = try? NSData(data: raw).decompressed(using: .zlib) { entries.append((name, out as Data)) }
        }
        if entries.isEmpty { return nil }
    }

    /// The archive, its entries stored uncompressed.
    var data: Data {
        var out = Data(), directory = Data()
        func put(_ v: Int, _ bytes: Int, _ d: inout Data) { for i in 0..<bytes { d.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
        for (name, body) in entries {
            let crc = Self.crc32(body), offset = out.count, n = Data(name.utf8)
            put(0x04034b50, 4, &out); put(20, 2, &out); put(0x0800, 2, &out); put(0, 2, &out); put(0, 2, &out); put(0x21, 2, &out)
            put(crc, 4, &out); put(body.count, 4, &out); put(body.count, 4, &out); put(n.count, 2, &out); put(0, 2, &out)
            out += n; out += body
            put(0x02014b50, 4, &directory); put(20, 2, &directory); put(20, 2, &directory); put(0x0800, 2, &directory); put(0, 2, &directory)
            put(0, 2, &directory); put(0x21, 2, &directory); put(crc, 4, &directory); put(body.count, 4, &directory); put(body.count, 4, &directory)
            put(n.count, 2, &directory); put(0, 2, &directory); put(0, 2, &directory); put(0, 2, &directory); put(0, 2, &directory); put(0, 4, &directory)
            put(offset, 4, &directory)
            directory += n
        }
        let start = out.count
        out += directory
        put(0x06054b50, 4, &out); put(0, 2, &out); put(0, 2, &out); put(entries.count, 2, &out); put(entries.count, 2, &out)
        put(directory.count, 4, &out); put(start, 4, &out); put(0, 2, &out)
        return out
    }

    private static let table: [UInt32] = (0..<256).map { i in
        (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
    }
    static func crc32(_ d: Data) -> Int {
        Int(~d.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xff)] ^ ($0 >> 8) })
    }
}

// MARK: Word and OpenDocument

private final class OfficeReader: NSObject, XMLParserDelegate {
    let out = NSMutableAttributedString(string: "")
    private var text = ""
    private var inText = false
    private var bold = false, italic = false, underline = false, size: CGFloat = 12, color: NSColor?
    private var inRunProperties = false
    private let openDocument: Bool
    private var paragraphs = 0
    init(openDocument: Bool) { self.openDocument = openDocument }

    private func flush() {
        guard !text.isEmpty else { return }
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont(spec: FontSpec(size: size, weight: bold ? .bold : .regular, italic: italic))]
        if underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let color { attributes[.foregroundColor] = color }
        out.append(NSAttributedString(string: text, attributes: attributes))
        text = ""
    }
    private func on(_ a: [String: String]) -> Bool { !["0", "false", "none"].contains(a["w:val"] ?? "1") }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        if openDocument {
            switch name {
            case "text:p", "text:h": inText = true
            case "text:tab": text += "\t"
            case "text:line-break": text += "\n"
            case "text:s": text += String(repeating: " ", count: min(1000, Int(a["text:c"] ?? "1") ?? 1))
            default: break
            }
            return
        }
        switch name {
        case "w:r": bold = false; italic = false; underline = false; size = 12; color = nil
        case "w:rPr": inRunProperties = true
        case "w:b" where inRunProperties: bold = on(a)
        case "w:i" where inRunProperties: italic = on(a)
        case "w:u" where inRunProperties: underline = on(a)
        case "w:sz" where inRunProperties: if let v = Double(a["w:val"] ?? "") { size = v / 2 }
        case "w:color" where inRunProperties:
            if let v = UInt32(a["w:val"] ?? "", radix: 16) {
                color = NSColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
            }
        case "w:t": inText = true
        case "w:tab" where !inRunProperties: text += "\t"
        case "w:br", "w:cr": text += "\n"
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { if inText { text += s } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "w:t": inText = false
        case "w:rPr": inRunProperties = false
        case "w:r": flush()
        case "w:tc", "table:table-cell": if out.string.hasSuffix("\n") || text.hasSuffix("\n") { break }; text += "\t"; flush()
        case "w:p", "text:p", "text:h":
            if openDocument { inText = false }
            text += "\n"
            flush()
        default: break
        }
    }

    static func read(_ xml: Data, openDocument: Bool) -> NSAttributedString? {
        let p = XMLParser(data: xml), r = OfficeReader(openDocument: openDocument)
        p.shouldResolveExternalEntities = false
        p.delegate = r
        guard p.parse() else { return nil }
        if r.out.string.hasSuffix("\n") { r.out.deleteCharacters(in: NSRange(location: r.out.length - 1, length: 1)) }
        return r.out
    }
}

private func escapeXML(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
}

/// Legacy Word: the text its piece table points at.
enum LegacyWord {
    static func text(_ data: Data) -> String? {
        let b = [UInt8](data)
        func u16(_ d: [UInt8], _ i: Int) -> Int { i >= 0 && i + 2 <= d.count ? Int(d[i]) | Int(d[i + 1]) << 8 : 0 }
        func u32(_ d: [UInt8], _ i: Int) -> Int { u16(d, i) | u16(d, i + 2) << 16 }
        guard b.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]), b.count > 1536 else { return nil }
        let sector = 1 << min(12, max(7, u16(b, 30))), mini = 1 << min(12, max(2, u16(b, 32)))
        func slice(_ s: Int) -> ArraySlice<UInt8> { let a = (s + 1) * sector; return a >= 0 && a < b.count ? b[a..<min(b.count, a + sector)] : [] }
        // The sector allocation table, through the header's list and its chain.
        var fatSectors = (0..<109).map { u32(b, 76 + 4 * $0) }.filter { $0 < 0xFFFFFFFA }
        var next = u32(b, 68), guardCount = 0
        while next < 0xFFFFFFFA, guardCount < 10_000 {
            let d = [UInt8](slice(next))
            guard d.count == sector else { break }
            fatSectors += (0..<(sector / 4 - 1)).map { u32(d, 4 * $0) }.filter { $0 < 0xFFFFFFFA }
            next = u32(d, sector - 4)
            guardCount += 1
        }
        var fat: [Int] = []
        for s in fatSectors { let d = [UInt8](slice(s)); fat += (0..<(d.count / 4)).map { u32(d, 4 * $0) } }
        func chain(_ start: Int) -> [UInt8] {
            var out: [UInt8] = [], s = start, n = 0
            while s < fat.count, n <= fat.count { out += slice(s); s = fat[s]; n += 1 }
            return out
        }
        let directory = chain(u32(b, 48))
        let miniFAT: [Int] = { let d = chain(u32(b, 60)); return (0..<(d.count / 4)).map { u32(d, 4 * $0) } }()
        var streams: [String: (start: Int, size: Int)] = [:]
        var miniStream: [UInt8] = []
        for i in 0..<(directory.count / 128) {
            let e = i * 128, length = min(64, u16(directory, e + 64))
            guard length >= 2 else { continue }
            let name = String(decoding: (0..<(length / 2 - 1)).map { UInt16(u16(directory, e + 2 * $0)) }, as: UTF16.self)
            if directory[e + 66] == 5 { miniStream = chain(u32(directory, e + 116)) } else { streams[name] = (u32(directory, e + 116), u32(directory, e + 120)) }
        }
        func stream(_ name: String) -> [UInt8]? {
            guard let s = streams[name] else { return nil }
            if s.size >= u32(b, 56) { return Array(chain(s.start).prefix(s.size)) }
            var out: [UInt8] = [], at = s.start, n = 0
            while at < miniFAT.count, n <= miniFAT.count {
                let a = at * mini
                if a < miniStream.count { out += miniStream[a..<min(miniStream.count, a + mini)] }
                at = miniFAT[at]; n += 1
            }
            return Array(out.prefix(s.size))
        }
        guard let word = stream("WordDocument"), u16(word, 0) == 0xA5EC, let table = stream(u16(word, 10) & 0x0200 != 0 ? "1Table" : "0Table") else { return nil }
        // An encrypted document's text can't be read.
        if u16(word, 10) & 0x0100 != 0 { return nil }
        var at = u32(word, 0x01A2)
        let end = min(table.count, at + u32(word, 0x01A6))
        while at < end, table[at] == 1 { at += 3 + u16(table, at + 1) }
        guard at + 5 <= end, table[at] == 2 else { return nil }
        let size = u32(table, at + 1), base = at + 5, count = (size - 4) / 12
        guard count > 0, base + size <= table.count else { return nil }
        var remaining = u32(word, 0x4C), text = ""
        for i in 0..<count where remaining > 0 {
            let characters = min(remaining, u32(table, base + 4 * (i + 1)) - u32(table, base + 4 * i))
            let fc = u32(table, base + 4 * (count + 1) + 8 * i + 2)
            guard characters > 0 else { continue }
            remaining -= characters
            if fc & 0x4000_0000 != 0 {
                let start = (fc & 0x3FFF_FFFF) / 2
                guard start < word.count else { continue }
                text += String(data: Data(word[start..<min(word.count, start + characters)]), encoding: .windowsCP1252) ?? ""
            } else {
                guard fc < word.count else { continue }
                text += String(decoding: stride(from: fc, to: min(word.count - 1, fc + 2 * characters), by: 2).map { UInt16(u16(word, $0)) }, as: UTF16.self)
            }
        }
        // Paragraph and cell marks; field codes (between 13h and 14h) are hidden.
        var out = "", hidden = false
        for c in text.unicodeScalars {
            switch c.value {
            case 0x13: hidden = true
            case 0x14, 0x15: hidden = false
            case _ where hidden: break
            case 0x0D, 0x0B, 0x0C: out += "\n"
            case 0x07: out += "\t"
            case 0..<0x09: break
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }
}

extension NSAttributedString {
    /// The document type a file's extension stands for.
    private static func documentType(of url: URL) -> DocumentType? {
        switch url.pathExtension.lowercased() {
        case "docx": .officeOpenXML
        case "doc": .docFormat
        case "odt": .openDocument
        case "rtf": .rtf
        case "rtfd": .rtfd
        case "html", "htm", "xhtml": .html
        case "txt", "text", "md": .plain
        default: nil
        }
    }

    /// Reads a document file: the type asked for, else by its extension and content.
    public convenience init(url: URL, options: [DocumentReadingOptionKey: Any] = [:],
                            documentAttributes dict: AutoreleasingUnsafeMutablePointer<NSDictionary?>?) throws {
        var options = options
        if options[.documentType] == nil { options[.documentType] = Self.documentType(of: url) }
        var isDirectory: ObjCBool = false
        var file = url
        // An RTFD is a folder with the text in TXT.rtf.
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            file = url.appendingPathComponent("TXT.rtf")
            options[.documentType] = DocumentType.rtf
        }
        try self.init(data: try Data(contentsOf: file), options: options, documentAttributes: dict)
    }

    /// `data`'s text for a type this reads; nil when it isn't that type.
    static func _read(_ data: Data, _ type: DocumentType) -> NSAttributedString? {
        switch type {
        case .officeOpenXML: ZipArchive(data)?["word/document.xml"].flatMap { OfficeReader.read($0, openDocument: false) }
        case .openDocument: ZipArchive(data)?["content.xml"].flatMap { OfficeReader.read($0, openDocument: true) }
        case .rtf, .rtfd: _plainText(fromRTF: data).map { NSAttributedString(string: $0) }
        case .docFormat: LegacyWord.text(data).map { NSAttributedString(string: $0) }
        default: nil
        }
    }

    /// The range as a document of the type asked for (`.documentType`; RTF without one).
    public func data(from range: NSRange, documentAttributes: [DocumentAttributeKey: Any] = [:]) throws -> Data {
        let part = attributedSubstring(from: range)
        switch documentAttributes[.documentType] as? DocumentType ?? .rtf {
        case .plain: return Data(part.string.utf8)
        case .rtf: return part._rtf
        case .html:
            var html = "<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"></head><body><p>"
            part.enumerateAttributes(in: NSRange(location: 0, length: part.length), options: []) { a, r, _ in
                var s = escapeXML((part.string as NSString).substring(with: r)).replacingOccurrences(of: "\n", with: "</p>\n<p>")
                let font = (a[.font] as? NSFont)?.spec
                if font?.weight ?? .regular >= .semibold { s = "<b>\(s)</b>" }
                if font?.italic == true { s = "<i>\(s)</i>" }
                if let link = a[.link] { s = "<a href=\"\(escapeXML("\(link)"))\">\(s)</a>" }
                html += s
            }
            return Data((html + "</p></body></html>\n").utf8)
        case .officeOpenXML: return part._docx
        default: throw CocoaError(.featureUnsupported)
        }
    }
    public func rtf(from range: NSRange, documentAttributes: [DocumentAttributeKey: Any] = [:]) -> Data? { attributedSubstring(from: range)._rtf }
    public func docFormat(from range: NSRange, documentAttributes: [DocumentAttributeKey: Any] = [:]) -> Data? { nil }

    private var _docx: Data {
        var body = "<w:p>"
        enumerateAttributes(in: NSRange(location: 0, length: length), options: []) { a, r, _ in
            let font = (a[.font] as? NSFont)?.spec
            var style = ""
            if font?.weight ?? .regular >= .semibold { style += "<w:b/>" }
            if font?.italic == true { style += "<w:i/>" }
            if let c = (a[.foregroundColor] as? NSColor)?.rgbaValue { style += "<w:color w:val=\"\(c.hexString.dropFirst().prefix(6))\"/>" }
            if let font { style += "<w:sz w:val=\"\(Int(font.size * 2))\"/>" }
            if a[.underlineStyle] != nil { style += "<w:u w:val=\"single\"/>" }
            for (i, line) in (string as NSString).substring(with: r).components(separatedBy: "\n").enumerated() {
                if i > 0 { body += "</w:p><w:p>" }
                if !line.isEmpty { body += "<w:r><w:rPr>\(style)</w:rPr><w:t xml:space=\"preserve\">\(escapeXML(line))</w:t></w:r>" }
            }
        }
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        var zip = ZipArchive()
        zip.add("[Content_Types].xml", head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>")
        zip.add("_rels/.rels", head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>")
        zip.add("word/document.xml", head + "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>\(body)</w:p></w:body></w:document>")
        return zip.data
    }

    var _rtf: Data {
        var out = "{\\rtf1\\ansi\\deff0{\\fonttbl{\\f0 Helvetica;}{\\f1 Menlo;}}\n"
        enumerateAttributes(in: NSRange(location: 0, length: length), options: []) { a, r, _ in
            let font = (a[.font] as? NSFont)?.spec ?? FontSpec(size: 12)
            out += "{\\f\(font.design == .monospaced ? 1 : 0)\\fs\(Int(font.size * 2))"
            if font.weight >= .semibold { out += "\\b" }
            if font.italic { out += "\\i" }
            if a[.underlineStyle] != nil { out += "\\ul" }
            if a[.strikethroughStyle] != nil { out += "\\strike" }
            out += " "
            for u in (string as NSString).substring(with: r).utf16 {
                switch u {
                case 0x5C, 0x7B, 0x7D: out += "\\" + String(UnicodeScalar(UInt8(u)))
                case 0x0A: out += "\\par\n"
                case 0x09: out += "\\tab "
                case 0x20..<0x7F: out += String(UnicodeScalar(UInt8(u)))
                default: out += "\\u\(Int16(bitPattern: u))?"
                }
            }
            out += "}"
        }
        return Data((out + "}").utf8)
    }
}

// MARK: Services

/// Views that give the selection to the Services menu (and to apps reading
/// it through a pasteboard).
@preconcurrency @MainActor
public protocol NSServicesMenuRequestor: AnyObject {
    func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool
    func readSelection(from pboard: NSPasteboard) -> Bool
}
extension NSServicesMenuRequestor {
    public func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }
    public func readSelection(from pboard: NSPasteboard) -> Bool { false }
    /// Objective-C's optional method as Swift calls it: `requestor.writeSelection?(to:types:)`.
    public var writeSelection: NSServicesSelectionWriter? { NSServicesSelectionWriter(requestor: self) }
}
@preconcurrency @MainActor
public struct NSServicesSelectionWriter {
    let requestor: any NSServicesMenuRequestor
    public func callAsFunction(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { requestor.writeSelection(to: pboard, types: types) }
}

extension NSTextView: NSServicesMenuRequestor {}

// MARK: The app's icon

extension Bundle {
    /// The icon the Info.plist names (an .icns file's largest PNG, or an image file).
    var appIcon: NSImage? {
        guard let name = object(forInfoDictionaryKey: "CFBundleIconFile") as? String ?? object(forInfoDictionaryKey: "CFBundleIconName") as? String else { return nil }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        for type in ext.isEmpty ? ["icns", "png"] : [ext] {
            guard let url = url(forResource: base, withExtension: type), let data = try? Data(contentsOf: url) else { continue }
            if let image = type == "icns" ? Self.largestPNG(inICNS: [UInt8](data)).flatMap({ NSImage(data: $0) }) : NSImage(data: data) { return image }
        }
        return nil
    }
    /// An .icns file is a list of (type, length, data); modern sizes are PNGs.
    static func largestPNG(inICNS b: [UInt8]) -> Data? {
        func u32(_ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) }
        guard b.count > 16, b.starts(with: Array("icns".utf8)) else { return nil }
        var at = 8, best: Range<Int>?
        while at + 16 < b.count {
            let length = u32(at + 4)
            guard length >= 8, at + length <= b.count else { break }
            let body = (at + 8)..<(at + length)
            if b[body].starts(with: [0x89, 0x50, 0x4E, 0x47]), body.count > best?.count ?? 0 { best = body }
            at += length
        }
        return best.map { Data(b[$0]) }
    }
}
