// Reading PDF files: the object model, page tree and boxes behind
// CGPDFDocument and PDFKit, and the text of a page.
//
// Objects are found by scanning the file for "N G obj" (the last definition
// wins, as incremental updates need) and then opening object streams, so
// damaged cross-reference tables don't matter. Encrypted files are reported
// as locked: decryption isn't implemented.

import Foundation
import RunwayFoundation

indirect enum PDFValue {
    case null, bool(Bool), number(Double), string([UInt8]), name(String), array([PDFValue]), dictionary([String: PDFValue])
    case stream([String: PDFValue], Range<Int>)
    case reference(Int)
    /// A content stream's operator.
    case keyword(String)

    var number: Double? { if case .number(let n) = self { n } else { nil } }
    var name: String? { if case .name(let n) = self { n } else { nil } }
    var bytes: [UInt8]? { if case .string(let s) = self { s } else { nil } }
}

struct PDFScanner {
    let b: [UInt8]
    var i: Int
    let end: Int
    init(_ b: [UInt8], at i: Int = 0, end: Int? = nil) { self.b = b; self.i = i; self.end = min(end ?? b.count, b.count) }

    static func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0 }
    static func isDelimiter(_ c: UInt8) -> Bool {
        switch c { case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "<"), UInt8(ascii: ">"), UInt8(ascii: "["), UInt8(ascii: "]"),
                        UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "/"), UInt8(ascii: "%"): true
                   default: false }
    }
    static func hex(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: c - 48
        case 65...70: c - 55
        case 97...102: c - 87
        default: nil
        }
    }

    mutating func skipSpace() {
        while i < end {
            if Self.isSpace(b[i]) { i += 1 } else if b[i] == UInt8(ascii: "%") {
                while i < end, b[i] != 10, b[i] != 13 { i += 1 }
            } else { break }
        }
    }

    func starts(with s: StaticString, at p: Int) -> Bool {
        let n = s.utf8CodeUnitCount
        guard p >= 0, p + n <= end else { return false }
        return s.withUTF8Buffer { u in (0..<n).allSatisfy { b[p + $0] == u[$0] } }
    }

    /// The next value; nil at the end or at a closing bracket.
    mutating func value(depth: Int = 0) -> PDFValue? {
        skipSpace()
        guard i < end, depth < 64 else { return nil }
        switch b[i] {
        case UInt8(ascii: "/"):
            i += 1
            var name: [UInt8] = []
            while i < end, !Self.isSpace(b[i]), !Self.isDelimiter(b[i]) {
                if b[i] == UInt8(ascii: "#"), i + 2 < end, let h = Self.hex(b[i + 1]), let l = Self.hex(b[i + 2]) {
                    name.append(h << 4 | l); i += 3
                } else { name.append(b[i]); i += 1 }
            }
            return .name(String(decoding: name, as: UTF8.self))
        case UInt8(ascii: "("): return .string(literal())
        case UInt8(ascii: "<"):
            if i + 1 < end, b[i + 1] == UInt8(ascii: "<") { i += 2; return dictionary(depth) }
            i += 1
            var out: [UInt8] = [], high: UInt8?
            while i < end, b[i] != UInt8(ascii: ">") {
                if let h = Self.hex(b[i]) {
                    if let hi = high { out.append(hi << 4 | h); high = nil } else { high = h }
                }
                i += 1
            }
            i += 1
            if let hi = high { out.append(hi << 4) }
            return .string(out)
        case UInt8(ascii: "["):
            i += 1
            var items: [PDFValue] = []
            while let v = value(depth: depth + 1) { items.append(v) }
            skipSpace()
            if i < end, b[i] == UInt8(ascii: "]") { i += 1 }
            return .array(items)
        case UInt8(ascii: "]"), UInt8(ascii: ">"): return nil
        case UInt8(ascii: ")"), UInt8(ascii: "{"), UInt8(ascii: "}"): i += 1; return .null
        default: return token()
        }
    }

    private mutating func token() -> PDFValue {
        let start = i
        while i < end, !Self.isSpace(b[i]), !Self.isDelimiter(b[i]) { i += 1 }
        let text = String(decoding: b[start..<i], as: UTF8.self)
        if let c = b[start..<i].first, (48...57).contains(c) || c == 43 || c == 45 || c == 46, let n = Double(text) {
            // "N G R" is a reference.
            if n >= 0, n == n.rounded() {
                var p = i
                while p < end, Self.isSpace(b[p]) { p += 1 }
                let g = p
                while p < end, (48...57).contains(b[p]) { p += 1 }
                if p > g, p - g <= 5 {
                    let q = p
                    while p < end, Self.isSpace(b[p]) { p += 1 }
                    if p > q, p < end, b[p] == UInt8(ascii: "R"), p + 1 >= end || Self.isSpace(b[p + 1]) || Self.isDelimiter(b[p + 1]) {
                        i = p + 1
                        return .reference(Int(n))
                    }
                }
            }
            return .number(n)
        }
        switch text {
        case "true": return .bool(true)
        case "false": return .bool(false)
        case "null": return .null
        default: return .keyword(text)
        }
    }

    private mutating func dictionary(_ depth: Int) -> PDFValue {
        var d: [String: PDFValue] = [:]
        while true {
            skipSpace()
            guard i < end else { break }
            if b[i] == UInt8(ascii: ">") { i += starts(with: ">>", at: i) ? 2 : 1; break }
            guard let k = value(depth: depth + 1) else { i += 1; continue }
            guard let key = k.name else { continue }
            if let v = value(depth: depth + 1) { d[key] = v }
        }
        return .dictionary(d)
    }

    private mutating func literal() -> [UInt8] {
        i += 1
        var out: [UInt8] = [], depth = 1
        while i < end {
            let c = b[i]
            i += 1
            switch c {
            case UInt8(ascii: "("): depth += 1; out.append(c)
            case UInt8(ascii: ")"):
                depth -= 1
                if depth == 0 { return out }
                out.append(c)
            case UInt8(ascii: "\\"):
                guard i < end else { return out }
                let e = b[i]
                i += 1
                switch e {
                case UInt8(ascii: "n"): out.append(10)
                case UInt8(ascii: "r"): out.append(13)
                case UInt8(ascii: "t"): out.append(9)
                case UInt8(ascii: "b"): out.append(8)
                case UInt8(ascii: "f"): out.append(12)
                case 13: if i < end, b[i] == 10 { i += 1 }
                case 10: break
                case 48...55:
                    var v = Int(e - 48), n = 1
                    while n < 3, i < end, (48...55).contains(b[i]) { v = v * 8 + Int(b[i] - 48); i += 1; n += 1 }
                    out.append(UInt8(truncatingIfNeeded: v))
                default: out.append(e)
                }
            default: out.append(c)
            }
        }
        return out
    }
}

final class PDFFile: @unchecked Sendable {
    let bytes: [UInt8]
    private var offsets: [Int: Int] = [:]
    /// Objects inside object streams: the decoded stream and where in it.
    private var packed: [Int: ([UInt8], Int)] = [:]
    private(set) var isEncrypted = false
    private(set) var info: [String: PDFValue] = [:]
    private(set) var pages: [[String: PDFValue]] = []

    init?(_ data: Data) {
        bytes = [UInt8](data)
        let head = PDFScanner(bytes, end: 1024)
        guard (0..<max(0, head.end - 4)).contains(where: { head.starts(with: "%PDF-", at: $0) }) else { return nil }
        let trailers = scan()
        isEncrypted = trailers.contains { if case .dictionary? = resolve($0["Encrypt"]) { true } else { false } }
        if let i = trailers.last(where: { $0["Info"] != nil })?["Info"], case .dictionary(let d)? = resolve(i) { info = d }
        let root = trailers.last { dictionary($0["Root"])?["Pages"] != nil }.flatMap { dictionary($0["Root"]) }
            ?? offsets.keys.sorted().lazy.compactMap { self.dictionary(.reference($0)) }.first { $0["Type"]?.name == "Catalog" }
        guard let root else { return nil }
        var seen = Set<Int>()
        collect(root["Pages"], inherited: [:], &seen)
        guard !pages.isEmpty else { return nil }
    }

    // MARK: Objects

    /// Finds every object, then those packed in object streams; returns the trailers.
    private func scan() -> [[String: PDFValue]] {
        var trailers: [[String: PDFValue]] = [], objectStreams: [Int] = []
        let n = bytes.count
        var i = 0
        while i + 3 <= n {
            if bytes[i] == UInt8(ascii: "o"), bytes[i + 1] == UInt8(ascii: "b"), bytes[i + 2] == UInt8(ascii: "j"),
               let number = objectNumber(endingAt: i) {
                let start = i + 3
                offsets[number] = start
                var s = PDFScanner(bytes, at: start)
                s.skipSpace()
                if s.starts(with: "<<", at: s.i), case .dictionary(let d)? = s.value() {
                    s.skipSpace()
                    if s.starts(with: "stream", at: s.i) {
                        // Past the data, so its bytes aren't read as objects.
                        if let r = streamRange(after: s.i, d, direct: true) { i = max(r.upperBound, start); } else { i = s.i }
                        if d["Type"]?.name == "ObjStm" { objectStreams.append(number) }
                        if d["Type"]?.name == "XRef" { trailers.append(d) }
                        continue
                    }
                    i = max(s.i, start)
                    continue
                }
                i = start
                continue
            }
            if bytes[i] == UInt8(ascii: "t"), PDFScanner(bytes).starts(with: "trailer", at: i) {
                var s = PDFScanner(bytes, at: i + 7)
                if case .dictionary(let d)? = s.value() { trailers.append(d); i = max(s.i, i + 7); continue }
            }
            i += 1
        }
        for number in objectStreams {
            guard case .stream(let d, _)? = object(number), let count = resolve(d["N"])?.number, let first = resolve(d["First"])?.number,
                  let body = decoded(.reference(number)) else { continue }
            var s = PDFScanner(body)
            for _ in 0..<Int(min(max(count, 0), 100_000)) {
                guard let id = s.value()?.number, let at = s.value()?.number else { break }
                // A later plain definition of the same object wins.
                let where_ = offsets[Int(id)]
                if where_ == nil || (where_! < (offsets[number] ?? 0)) { packed[Int(id)] = (body, Int(first) + Int(at)); offsets[Int(id)] = nil }
            }
        }
        return trailers
    }

    /// "12 0 obj": the 12, when `i` is at "obj".
    private func objectNumber(endingAt i: Int) -> Int? {
        var p = i - 1
        func spaces() -> Bool { let s = p; while p >= 0, PDFScanner.isSpace(bytes[p]) { p -= 1 }; return p < s }
        func digits() -> Int? {
            var v = 0, place = 1, n = 0
            while p >= 0, (48...57).contains(bytes[p]), n < 10 { v += Int(bytes[p] - 48) * place; place *= 10; p -= 1; n += 1 }
            return n > 0 ? v : nil
        }
        _ = spaces()
        guard digits() != nil, spaces() else { return nil }
        return digits()
    }

    private func streamRange(after p: Int, _ d: [String: PDFValue], direct: Bool = false) -> Range<Int>? {
        var start = p + 6
        if start < bytes.count, bytes[start] == 13 { start += 1 }
        if start < bytes.count, bytes[start] == 10 { start += 1 }
        let s = PDFScanner(bytes)
        let length: Double? = if case .number(let l)? = d["Length"] { l } else if direct { nil } else { resolve(d["Length"])?.number }
        if let length, length >= 0, start + Int(length) <= bytes.count {
            var e = start + Int(length)
            while e < bytes.count, PDFScanner.isSpace(bytes[e]) { e += 1 }
            if s.starts(with: "endstream", at: e) { return start..<(start + Int(length)) }
        }
        var e = start
        while e + 9 <= bytes.count {
            if bytes[e] == UInt8(ascii: "e"), s.starts(with: "endstream", at: e) { return start..<e }
            e += 1
        }
        return nil
    }

    func object(_ number: Int) -> PDFValue? {
        if let at = offsets[number] {
            var s = PDFScanner(bytes, at: at)
            guard let v = s.value() else { return nil }
            if case .dictionary(let d) = v {
                s.skipSpace()
                if s.starts(with: "stream", at: s.i), let r = streamRange(after: s.i, d) { return .stream(d, r) }
            }
            return v
        }
        if let (body, at) = packed[number] {
            var s = PDFScanner(body, at: at)
            return s.value()
        }
        return nil
    }

    func resolve(_ v: PDFValue?) -> PDFValue? {
        var v = v
        for _ in 0..<16 {
            guard case .reference(let n)? = v else { return v }
            v = object(n)
        }
        return nil
    }
    func dictionary(_ v: PDFValue?) -> [String: PDFValue]? {
        switch resolve(v) {
        case .dictionary(let d)?, .stream(let d, _)?: d
        default: nil
        }
    }
    func array(_ v: PDFValue?) -> [PDFValue]? { if case .array(let a)? = resolve(v) { a } else { nil } }

    // MARK: Streams

    func decoded(_ v: PDFValue?) -> [UInt8]? {
        guard case .stream(let d, let range)? = resolve(v) else { return nil }
        var data = Array(bytes[range])
        let filters: [String] = switch resolve(d["Filter"] ?? d["F"]) {
        case .name(let n)?: [n]
        case .array(let a)?: a.compactMap { resolve($0)?.name }
        default: []
        }
        let params = array(d["DecodeParms"]) ?? [d["DecodeParms"] ?? .null]
        for (k, f) in filters.enumerated() {
            let p = k < params.count ? dictionary(params[k]) ?? [:] : [:]
            switch f {
            case "FlateDecode", "Fl":
                guard data.count > 2 else { return nil }
                guard let out = try? NSData(data: Data(data[2...])).decompressed(using: .zlib) else { return nil }
                data = unpredicted([UInt8](Data(referencing: out)), p)
            case "LZWDecode", "LZW":
                data = unpredicted(Self.lzw(data, early: resolve(p["EarlyChange"])?.number != 0), p)
            case "ASCIIHexDecode", "AHx":
                var s = PDFScanner([UInt8(ascii: "<")] + data + [UInt8(ascii: ">")])
                data = s.value()?.bytes ?? []
            case "ASCII85Decode", "A85": data = Self.ascii85(data)
            default: return nil // Images (DCT, JPX, CCITT…) are the renderer's business.
            }
        }
        return data
    }

    private func unpredicted(_ d: [UInt8], _ p: [String: PDFValue]) -> [UInt8] {
        let predictor = Int(resolve(p["Predictor"])?.number ?? 1)
        guard predictor > 1 else { return d }
        let colors = max(1, Int(resolve(p["Colors"])?.number ?? 1)), bits = max(1, Int(resolve(p["BitsPerComponent"])?.number ?? 8))
        let columns = max(1, Int(resolve(p["Columns"])?.number ?? 1))
        let bpp = max(1, colors * bits / 8), row = (columns * colors * bits + 7) / 8
        var out: [UInt8] = []
        out.reserveCapacity(d.count)
        if predictor == 2 {
            out = d
            guard bits == 8 else { return out }
            for start in stride(from: 0, to: out.count, by: row) {
                for x in stride(from: start + bpp, to: min(start + row, out.count), by: 1) { out[x] = out[x] &+ out[x - bpp] }
            }
            return out
        }
        var previous = [UInt8](repeating: 0, count: row), i = 0
        while i < d.count {
            let type = d[i]
            i += 1
            var line = Array(d[i..<min(i + row, d.count)])
            i += row
            if line.count < row { line += [UInt8](repeating: 0, count: row - line.count) }
            for x in 0..<row {
                let a = x >= bpp ? Int(line[x - bpp]) : 0, b = Int(previous[x]), c = x >= bpp ? Int(previous[x - bpp]) : 0
                let add: Int
                switch type {
                case 1: add = a
                case 2: add = b
                case 3: add = (a + b) / 2
                case 4:
                    let q = a + b - c, pa = abs(q - a), pb = abs(q - b), pc = abs(q - c)
                    add = pa <= pb && pa <= pc ? a : pb <= pc ? b : c
                default: add = 0
                }
                line[x] = line[x] &+ UInt8(truncatingIfNeeded: add)
            }
            out += line
            previous = line
        }
        return out
    }

    static func ascii85(_ d: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [], group: [UInt32] = []
        func flush(_ g: [UInt32]) {
            guard g.count > 1 else { return }
            let full = g + [UInt32](repeating: 84, count: 5 - g.count)
            let v = full.reduce(UInt32(0)) { $0 &* 85 &+ $1 }
            out += [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)].prefix(g.count - 1)
        }
        for c in d {
            if c == UInt8(ascii: "~") { break }
            if c == UInt8(ascii: "z"), group.isEmpty { out += [0, 0, 0, 0]; continue }
            guard (33...117).contains(c) else { continue }
            group.append(UInt32(c - 33))
            if group.count == 5 { flush(group); group = [] }
        }
        flush(group)
        return out
    }

    static func lzw(_ d: [UInt8], early: Bool) -> [UInt8] {
        var out: [UInt8] = [], table: [[UInt8]] = [], width = 9, buffer = 0, count = 0
        var last: [UInt8]?
        func reset() { table = (0..<256).map { [UInt8($0)] } + [[], []]; width = 9; last = nil }
        reset()
        for byte in d {
            buffer = buffer << 8 | Int(byte)
            count += 8
            while count >= width {
                let code = buffer >> (count - width) & (1 << width - 1)
                count -= width
                buffer &= 1 << count - 1
                if code == 256 { reset(); continue }
                if code == 257 { return out }
                let entry: [UInt8]
                if code < table.count { entry = table[code] } else if let l = last { entry = l + [l[0]] } else { return out }
                out += entry
                if let l = last, let f = entry.first { table.append(l + [f]) }
                last = entry
                let size = table.count + (early ? 1 : 0)
                width = size >= 2048 ? 12 : size >= 1024 ? 11 : size >= 512 ? 10 : 9
            }
        }
        return out
    }

    // MARK: Pages

    private func collect(_ v: PDFValue?, inherited: [String: PDFValue], _ seen: inout Set<Int>) {
        if case .reference(let n)? = v { guard seen.insert(n).inserted else { return } }
        guard var d = dictionary(v) else { return }
        for key in ["MediaBox", "CropBox", "Rotate", "Resources"] where d[key] == nil { d[key] = inherited[key] }
        if let kids = array(d["Kids"]) {
            for k in kids { collect(k, inherited: d, &seen) }
        } else {
            pages.append(d)
        }
    }

    func box(_ page: Int, _ key: String) -> CGRect? {
        guard let a = array(pages[page][key])?.compactMap({ resolve($0)?.number }), a.count == 4 else { return nil }
        let r = CGRect(x: min(a[0], a[2]), y: min(a[1], a[3]), width: abs(a[2] - a[0]), height: abs(a[3] - a[1]))
        return r.width > 0 && r.height > 0 ? r : nil
    }

    func rotation(_ page: Int) -> Int {
        let r = Int(resolve(pages[page]["Rotate"])?.number ?? 0) % 360
        return r < 0 ? r + 360 : r
    }

    // MARK: Text

    func text(_ page: Int) -> String {
        let p = pages[page]
        let streams = array(p["Contents"]) ?? [p["Contents"] ?? .null]
        let content = streams.compactMap { decoded($0) }.joined(separator: [10])
        var reader = PDFTextReader(file: self)
        reader.run(Array(content), resources: dictionary(p["Resources"]) ?? [:], base: .identity, depth: 0)
        return reader.output
    }
}

// MARK: - Page text

/// Runs a content stream for its text only: which characters, and where each
/// run lands, so lines and word gaps come out as they look.
struct PDFTextReader {
    let file: PDFFile
    var output = ""
    private var fonts: [String: PDFFont] = [:]
    /// Where the last run ended, and its size, on the page.
    private var last: (end: CGPoint, size: Double)?

    init(file: PDFFile) { self.file = file }

    mutating func run(_ content: [UInt8], resources: [String: PDFValue], base: CGAffineTransform, depth: Int) {
        guard depth < 8 else { return }
        struct State { var ctm: CGAffineTransform; var font: PDFFont?; var size = 1.0, charSpace = 0.0, wordSpace = 0.0, scale = 1.0, leading = 0.0, rise = 0.0 }
        var s = State(ctm: base), stack: [State] = [], args: [PDFValue] = []
        var tm = CGAffineTransform.identity, line = CGAffineTransform.identity
        let fontResources = file.dictionary(resources["Font"]) ?? [:]
        var scanner = PDFScanner(content)

        func n(_ i: Int) -> Double { i < args.count ? args[i].number ?? 0 : 0 }
        func matrix() -> CGAffineTransform { CGAffineTransform(a: n(0), b: n(1), c: n(2), d: n(3), tx: n(4), ty: n(5)) }
        func move(_ x: Double, _ y: Double) { line = CGAffineTransform(translationX: x, y: y).concatenating(line); tm = line }
        func show(_ bytes: [UInt8], _ out: inout PDFTextReader) {
            guard let font = s.font else { return }
            for glyph in font.glyphs(bytes) {
                let at = tm.concatenating(s.ctm)
                let size = s.size * Double(hypot(at.c, at.d))
                out.place(glyph.text, at: CGPoint(x: at.tx, y: at.ty), size: size)
                let advance = (glyph.width * s.size + s.charSpace + (glyph.isSpace ? s.wordSpace : 0)) * s.scale
                tm = CGAffineTransform(translationX: advance, y: 0).concatenating(tm)
                let next = tm.concatenating(s.ctm)
                out.last = (CGPoint(x: next.tx, y: next.ty), size)
            }
        }

        while true {
            guard let v = scanner.value() else {
                if scanner.i >= scanner.end { break }
                scanner.i += 1
                continue
            }
            guard case .keyword(let op) = v else { args.append(v); if args.count > 256 { args.removeFirst(128) }; continue }
            switch op {
            case "q": stack.append(s)
            case "Q": if let o = stack.popLast() { s = o }
            case "cm": s.ctm = matrix().concatenating(s.ctm)
            case "BT": tm = .identity; line = .identity
            case "Tf":
                if let name = args.first?.name {
                    let key: String = if case .reference(let r)? = fontResources[name] { "#\(r)" } else { "\(depth)/\(name)" }
                    if fonts[key] == nil { fonts[key] = PDFFont(file, file.dictionary(fontResources[name]) ?? [:]) }
                    s.font = fonts[key]
                }
                s.size = n(1)
            case "Tc": s.charSpace = n(0)
            case "Tw": s.wordSpace = n(0)
            case "Tz": s.scale = n(0) / 100
            case "TL": s.leading = n(0)
            case "Ts": s.rise = n(0)
            case "Td": move(n(0), n(1))
            case "TD": s.leading = -n(1); move(n(0), n(1))
            case "Tm": tm = matrix(); line = tm
            case "T*": move(0, -s.leading)
            case "Tj": if let b = args.last?.bytes { show(b, &self) }
            case "'": move(0, -s.leading); if let b = args.last?.bytes { show(b, &self) }
            case "\"": s.wordSpace = n(0); s.charSpace = n(1); move(0, -s.leading); if let b = args.last?.bytes { show(b, &self) }
            case "TJ":
                if case .array(let items)? = args.last {
                    for item in items {
                        if let b = item.bytes { show(b, &self) } else if let k = item.number {
                            tm = CGAffineTransform(translationX: -k / 1000 * s.size * s.scale, y: 0).concatenating(tm)
                        }
                    }
                }
            case "Do":
                if let name = args.last?.name, let x = file.dictionary(resources["XObject"])?[name], let d = file.dictionary(x),
                   file.resolve(d["Subtype"])?.name == "Form", let body = file.decoded(x) {
                    let m = file.array(d["Matrix"])?.compactMap { file.resolve($0)?.number } ?? []
                    let form = m.count == 6 ? CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5]) : .identity
                    run(body, resources: file.dictionary(d["Resources"]) ?? resources, base: form.concatenating(s.ctm), depth: depth + 1)
                }
            case "ID":
                // Inline image data, up to its EI.
                var p = scanner.i
                while p + 3 < content.count, !(PDFScanner.isSpace(content[p]) && content[p + 1] == 69 && content[p + 2] == 73 && PDFScanner.isSpace(content[p + 3])) { p += 1 }
                scanner.i = min(p + 3, content.count)
            default: break
            }
            args.removeAll(keepingCapacity: true)
        }
    }

    private mutating func place(_ text: String, at p: CGPoint, size: Double) {
        guard !text.isEmpty else { return }
        if let last {
            let em = max(size, last.size, 1)
            if abs(p.y - last.end.y) > em * 0.5 {
                if !output.hasSuffix("\n") { output += "\n" }
            } else if (p.x - last.end.x > em * 0.17 || p.x < last.end.x - em), !output.hasSuffix(" "), !output.hasSuffix("\n"), text != " " {
                output += " "
            }
        }
        output += text
    }
}

/// A font as text extraction needs it: codes to Unicode, and widths.
final class PDFFont {
    struct Glyph { var text: String; var width: Double; var isSpace: Bool }
    private var unicode: [Int: String] = [:]
    private var widths: [Int: Double] = [:]
    private var defaultWidth = 0.5
    private var twoByte = false
    /// Code lengths the ToUnicode map declares (1 and/or 2 bytes).
    private var oneByteCodes: Set<Int> = []

    init(_ file: PDFFile, _ d: [String: PDFValue]) {
        twoByte = file.resolve(d["Subtype"])?.name == "Type0"
        if twoByte {
            defaultWidth = 1
            if let c = file.array(d["DescendantFonts"])?.first, let cid = file.dictionary(c) {
                if let dw = file.resolve(cid["DW"])?.number { defaultWidth = dw / 1000 }
                let w = file.array(cid["W"]) ?? []
                var i = 0
                while i + 1 < w.count {
                    guard let first = file.resolve(w[i])?.number else { break }
                    if let list = file.array(w[i + 1]) {
                        for (k, x) in list.enumerated() { if let x = file.resolve(x)?.number { widths[Int(first) + k] = x / 1000 } }
                        i += 2
                    } else if i + 2 < w.count, let to = file.resolve(w[i + 1])?.number, let x = file.resolve(w[i + 2])?.number {
                        if to >= first, to - first < 65536 { for c in Int(first)...Int(to) { widths[c] = x / 1000 } }
                        i += 3
                    } else { break }
                }
            }
        } else {
            // Type 3 fonts measure in their own space.
            let unit = file.array(d["FontMatrix"])?.first.flatMap { file.resolve($0)?.number } ?? 0.001
            let first = Int(file.resolve(d["FirstChar"])?.number ?? 0)
            for (k, w) in (file.array(d["Widths"]) ?? []).enumerated() { if let w = file.resolve(w)?.number { widths[first + k] = w * unit } }
            encode(file, file.resolve(d["Encoding"]))
        }
        if let map = file.decoded(d["ToUnicode"]) { read(cmap: map) }
    }

    func glyphs(_ b: [UInt8]) -> [Glyph] {
        var out: [Glyph] = [], i = 0
        while i < b.count {
            var code = Int(b[i])
            if twoByte, i + 1 < b.count, !oneByteCodes.contains(code) { code = code << 8 | Int(b[i + 1]); i += 1 }
            i += 1
            out.append(Glyph(text: unicode[code] ?? "", width: widths[code] ?? defaultWidth, isSpace: !twoByte && code == 32))
        }
        return out
    }

    private func encode(_ file: PDFFile, _ encoding: PDFValue?) {
        var base = encoding?.name
        var differences: [PDFValue] = []
        if case .dictionary(let e)? = encoding {
            base = file.resolve(e["BaseEncoding"])?.name
            differences = file.array(e["Differences"]) ?? []
        }
        let table: String.Encoding = base == "MacRomanEncoding" ? .macOSRoman : .windowsCP1252
        for c in 32..<256 { if let s = String(bytes: [UInt8(c)], encoding: table) { unicode[c] = s } }
        var code = 0
        for v in differences {
            if let n = v.number { code = Int(n) } else if let name = v.name {
                if let s = Self.character(named: name) { unicode[code] = s }
                code += 1
            }
        }
    }

    /// The text of a glyph name (the names simple encodings use, plus uniXXXX).
    static func character(named name: String) -> String? {
        let stem = name.split(separator: ".").first.map(String.init) ?? name
        if stem.unicodeScalars.count == 1 { return stem }
        if stem.hasPrefix("uni"), stem.count >= 7, let v = UInt32(stem.dropFirst(3).prefix(4), radix: 16), let u = Unicode.Scalar(v) { return String(u) }
        if stem.hasPrefix("u"), (5...7).contains(stem.count), let v = UInt32(stem.dropFirst(), radix: 16), let u = Unicode.Scalar(v) { return String(u) }
        if let s = names[stem] { return s }
        // Accented letters: "eacute" is e + the acute accent.
        for (suffix, mark) in accents where stem.hasSuffix(suffix) {
            let letter = stem.dropLast(suffix.count)
            if letter.count == 1 { return (String(letter) + mark).precomposedStringWithCanonicalMapping }
        }
        return nil
    }
    private static let accents = [("acute", "\u{301}"), ("grave", "\u{300}"), ("circumflex", "\u{302}"), ("dieresis", "\u{308}"), ("tilde", "\u{303}"),
                                  ("ring", "\u{30A}"), ("cedilla", "\u{327}"), ("caron", "\u{30C}"), ("macron", "\u{304}"), ("ogonek", "\u{328}")]
    private static let names: [String: String] = [
        "space": " ", "nbspace": " ", "exclam": "!", "quotedbl": "\"", "numbersign": "#", "dollar": "$", "percent": "%", "ampersand": "&", "quotesingle": "'",
        "parenleft": "(", "parenright": ")", "asterisk": "*", "plus": "+", "comma": ",", "hyphen": "-", "minus": "−", "period": ".", "slash": "/",
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9",
        "colon": ":", "semicolon": ";", "less": "<", "equal": "=", "greater": ">", "question": "?", "at": "@", "bracketleft": "[", "backslash": "\\",
        "bracketright": "]", "asciicircum": "^", "underscore": "_", "grave": "`", "braceleft": "{", "bar": "|", "braceright": "}", "asciitilde": "~",
        "quoteleft": "‘", "quoteright": "’", "quotedblleft": "“", "quotedblright": "”", "quotesinglbase": "‚", "quotedblbase": "„", "endash": "–", "emdash": "—",
        "bullet": "•", "ellipsis": "…", "dagger": "†", "daggerdbl": "‡", "trademark": "™", "copyright": "©", "registered": "®", "degree": "°", "section": "§",
        "paragraph": "¶", "Euro": "€", "sterling": "£", "yen": "¥", "cent": "¢", "currency": "¤", "florin": "ƒ", "multiply": "×", "divide": "÷", "plusminus": "±",
        "fi": "fi", "fl": "fl", "ff": "ff", "ffi": "ffi", "ffl": "ffl", "germandbls": "ß", "ae": "æ", "AE": "Æ", "oe": "œ", "OE": "Œ", "oslash": "ø", "Oslash": "Ø",
        "dotlessi": "ı", "lslash": "ł", "Lslash": "Ł", "eth": "ð", "Eth": "Ð", "thorn": "þ", "Thorn": "Þ", "guillemotleft": "«", "guillemotright": "»",
        "guilsinglleft": "‹", "guilsinglright": "›", "exclamdown": "¡", "questiondown": "¿", "periodcentered": "·", "logicalnot": "¬", "mu": "µ",
        "onehalf": "½", "onequarter": "¼", "threequarters": "¾", "onesuperior": "¹", "twosuperior": "²", "threesuperior": "³", "ordfeminine": "ª", "ordmasculine": "º",
    ]

    private func read(cmap: [UInt8]) {
        var s = PDFScanner(cmap), args: [PDFValue] = []
        func code(_ v: PDFValue) -> Int? { v.bytes.map { $0.reduce(0) { $0 << 8 | Int($1) } } }
        func text(_ b: [UInt8]) -> String {
            if b.count == 1 { return String(Unicode.Scalar(b[0])) }
            var units: [UInt16] = []
            for k in stride(from: 0, to: b.count - 1, by: 2) { units.append(UInt16(b[k]) << 8 | UInt16(b[k + 1])) }
            return String(decoding: units, as: UTF16.self)
        }
        while true {
            guard let v = s.value() else { if s.i >= s.end { break }; s.i += 1; continue }
            guard case .keyword(let op) = v else { args.append(v); continue }
            switch op {
            case "endcodespacerange":
                if twoByte {
                    for k in stride(from: 0, to: args.count - 1, by: 2) {
                        guard let lo = args[k].bytes, let hi = args[k + 1].bytes, lo.count == 1, hi.count == 1, lo[0] <= hi[0] else { continue }
                        oneByteCodes.formUnion(Int(lo[0])...Int(hi[0]))
                    }
                }
            case "endbfchar":
                for k in stride(from: 0, to: args.count - 1, by: 2) { if let c = code(args[k]), let t = args[k + 1].bytes { unicode[c] = text(t) } }
            case "endbfrange":
                for k in stride(from: 0, to: args.count - 2, by: 3) {
                    guard let lo = code(args[k]), let hi = code(args[k + 1]), lo <= hi, hi - lo < 65536 else { continue }
                    if case .array(let list) = args[k + 2] {
                        for (n, t) in list.enumerated() where lo + n <= hi { if let t = t.bytes { unicode[lo + n] = text(t) } }
                    } else if var t = args[k + 2].bytes, !t.isEmpty {
                        for c in lo...hi {
                            unicode[c] = text(t)
                            var p = t.count - 1
                            while p >= 0 { t[p] = t[p] &+ 1; if t[p] != 0 { break }; p -= 1 }
                        }
                    }
                }
            default: break
            }
            args.removeAll(keepingCapacity: true)
        }
    }
}
