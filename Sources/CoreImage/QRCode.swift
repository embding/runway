// QR codes (ISO/IEC 18004), for CIQRCodeGenerator: byte mode, versions 1 to
// 40, the four correction levels, and the mask that scores best.

import Foundation

struct QRCode {
    enum Level: Int { case l = 0, m, q, h
        /// The two bits a code says its level with.
        var bits: Int { [1, 0, 3, 2][rawValue] }
    }

    let size: Int
    private(set) var dark: [Bool]
    private var reserved: [Bool]
    private let version: Int
    private let level: Level

    subscript(x: Int, y: Int) -> Bool { dark[y * size + x] }

    /// Nil when the data doesn't fit the largest code.
    init?(_ data: [UInt8], level: Level) {
        guard let version = (1...40).first(where: { v in 4 + (v < 10 ? 8 : 16) + data.count * 8 <= Self.dataCodewords(v, level) * 8 }) else { return nil }
        self.version = version
        self.level = level
        size = version * 4 + 17
        dark = [Bool](repeating: false, count: size * size)
        reserved = dark
        drawFunctionPatterns()
        drawCodewords(Self.codewords(data, version, level))

        var best = 0, bestPenalty = Int.max
        for mask in 0..<8 {
            applyMask(mask)
            drawFormat(mask)
            let p = penalty()
            if p < bestPenalty { best = mask; bestPenalty = p }
            applyMask(mask)  // off again
        }
        applyMask(best)
        drawFormat(best)
    }

    // MARK: Capacity

    private static let eccPerBlock: [[Int]] = [
        [7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
        [10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28],
        [13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
        [17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
    ]
    private static let blocks: [[Int]] = [
        [1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25],
        [1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49],
        [1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68],
        [1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81],
    ]

    /// Modules left for codewords once the patterns are drawn.
    private static func rawModules(_ v: Int) -> Int {
        var n = (16 * v + 128) * v + 64
        if v >= 2 {
            let a = v / 7 + 2
            n -= (25 * a - 10) * a - 55
            if v >= 7 { n -= 36 }
        }
        return n
    }
    private static func dataCodewords(_ v: Int, _ l: Level) -> Int {
        rawModules(v) / 8 - eccPerBlock[l.rawValue][v - 1] * blocks[l.rawValue][v - 1]
    }

    // MARK: Codewords

    private static func codewords(_ data: [UInt8], _ v: Int, _ l: Level) -> [UInt8] {
        var bits: [Bool] = []
        func put(_ value: Int, _ count: Int) { for i in (0..<count).reversed() { bits.append(value >> i & 1 == 1) } }
        put(4, 4)
        put(data.count, v < 10 ? 8 : 16)
        for b in data { put(Int(b), 8) }
        let capacity = dataCodewords(v, l) * 8
        put(0, min(4, capacity - bits.count))
        put(0, (8 - bits.count % 8) % 8)
        var bytes = stride(from: 0, to: bits.count, by: 8).map { i in (0..<8).reduce(UInt8(0)) { $0 << 1 | (bits[i + $1] ? 1 : 0) } }
        var pad: UInt8 = 0xEC
        while bytes.count < capacity / 8 { bytes.append(pad); pad ^= 0xEC ^ 0x11 }

        // Blocks, the later ones a codeword longer, each with its correction codewords; then interleaved.
        let count = blocks[l.rawValue][v - 1], ecc = eccPerBlock[l.rawValue][v - 1], raw = rawModules(v) / 8
        let short = count - raw % count, shortLength = raw / count - ecc
        let divisor = ReedSolomon.divisor(ecc)
        var parts: [[UInt8]] = [], checks: [[UInt8]] = [], k = 0
        for i in 0..<count {
            let n = shortLength + (i < short ? 0 : 1)
            let part = Array(bytes[k..<k + n])
            k += n
            parts.append(part)
            checks.append(ReedSolomon.remainder(part, divisor))
        }
        var out: [UInt8] = []
        for i in 0...shortLength { for p in parts where i < p.count { out.append(p[i]) } }
        for i in 0..<ecc { for c in checks { out.append(c[i]) } }
        return out
    }

    private enum ReedSolomon {
        static func multiply(_ x: UInt8, _ y: UInt8) -> UInt8 {
            var z = 0
            for i in (0..<8).reversed() {
                z = z << 1 ^ (z >> 7) * 0x11D
                z ^= Int(y >> UInt8(i) & 1) * Int(x)
            }
            return UInt8(z)
        }
        static func divisor(_ degree: Int) -> [UInt8] {
            var r = [UInt8](repeating: 0, count: degree - 1) + [1], root: UInt8 = 1
            for _ in 0..<degree {
                for j in 0..<degree {
                    r[j] = multiply(r[j], root)
                    if j + 1 < degree { r[j] ^= r[j + 1] }
                }
                root = multiply(root, 2)
            }
            return r
        }
        static func remainder(_ data: [UInt8], _ divisor: [UInt8]) -> [UInt8] {
            var r = [UInt8](repeating: 0, count: divisor.count)
            for b in data {
                let f = b ^ r.removeFirst()
                r.append(0)
                for i in divisor.indices { r[i] ^= multiply(divisor[i], f) }
            }
            return r
        }
    }

    // MARK: Drawing

    private mutating func set(_ x: Int, _ y: Int, _ on: Bool) {
        dark[y * size + x] = on
        reserved[y * size + x] = true
    }

    private mutating func drawFunctionPatterns() {
        for i in 0..<size { set(6, i, i % 2 == 0); set(i, 6, i % 2 == 0) }
        for (cx, cy) in [(3, 3), (size - 4, 3), (3, size - 4)] {
            for dy in -4...4 {
                for dx in -4...4 where (0..<size).contains(cx + dx) && (0..<size).contains(cy + dy) {
                    let d = max(abs(dx), abs(dy))
                    set(cx + dx, cy + dy, d != 2 && d != 4)
                }
            }
        }
        if version >= 2 {
            let n = version / 7 + 2
            let step = (version * 8 + n * 3 + 5) / (n * 4 - 4) * 2
            let at = [6] + (0..<n - 1).reversed().map { size - 7 - $0 * step }
            for (i, cy) in at.enumerated() {
                for (j, cx) in at.enumerated() where !((i == 0 && j == 0) || (i == 0 && j == n - 1) || (i == n - 1 && j == 0)) {
                    for dy in -2...2 { for dx in -2...2 { set(cx + dx, cy + dy, max(abs(dx), abs(dy)) != 1) } }
                }
            }
        }
        drawFormat(0)
        if version >= 7 {
            var r = version
            for _ in 0..<12 { r = r << 1 ^ (r >> 11) * 0x1F25 }
            let bits = version << 12 | r
            for i in 0..<18 {
                let a = size - 11 + i % 3, b = i / 3
                set(a, b, bits >> i & 1 == 1)
                set(b, a, bits >> i & 1 == 1)
            }
        }
    }

    private mutating func drawFormat(_ mask: Int) {
        let data = level.bits << 3 | mask
        var r = data
        for _ in 0..<10 { r = r << 1 ^ (r >> 9) * 0x537 }
        let bits = (data << 10 | r) ^ 0x5412
        func bit(_ i: Int) -> Bool { bits >> i & 1 == 1 }
        for i in 0...5 { set(8, i, bit(i)) }
        set(8, 7, bit(6)); set(8, 8, bit(7)); set(7, 8, bit(8))
        for i in 9..<15 { set(14 - i, 8, bit(i)) }
        for i in 0..<8 { set(size - 1 - i, 8, bit(i)) }
        for i in 8..<15 { set(8, size - 15 + i, bit(i)) }
        set(8, size - 8, true)
    }

    /// In two-module columns from the right, up and down in turn.
    private mutating func drawCodewords(_ bytes: [UInt8]) {
        var i = 0
        var right = size - 1
        while right >= 1 {
            if right == 6 { right = 5 }
            for v in 0..<size {
                for j in 0..<2 {
                    let x = right - j, y = (right + 1) & 2 == 0 ? size - 1 - v : v
                    guard !reserved[y * size + x], i < bytes.count * 8 else { continue }
                    dark[y * size + x] = bytes[i >> 3] >> UInt8(7 - i & 7) & 1 == 1
                    i += 1
                }
            }
            right -= 2
        }
    }

    private mutating func applyMask(_ mask: Int) {
        for y in 0..<size {
            for x in 0..<size where !reserved[y * size + x] {
                let flips = switch mask {
                case 0: (x + y) % 2 == 0
                case 1: y % 2 == 0
                case 2: x % 3 == 0
                case 3: (x + y) % 3 == 0
                case 4: (x / 3 + y / 2) % 2 == 0
                case 5: x * y % 2 + x * y % 3 == 0
                case 6: (x * y % 2 + x * y % 3) % 2 == 0
                default: ((x + y) % 2 + x * y % 3) % 2 == 0
                }
                if flips { dark[y * size + x].toggle() }
            }
        }
    }

    /// How hard the code is to read, by the standard's rules.
    private func penalty() -> Int {
        var total = 0
        let finder = [true, false, true, true, true, false, true]
        for vertical in [false, true] {
            for a in 0..<size {
                let line = (0..<size).map { vertical ? self[a, $0] : self[$0, a] }
                var run = 1
                for i in 1...size {
                    if i < size, line[i] == line[i - 1] { run += 1; continue }
                    if run >= 5 { total += run - 2 }
                    run = 1
                }
                // A finder pattern's proportions with four light modules beside it.
                for i in 0...(size - 7) where Array(line[i..<i + 7]) == finder {
                    func light(_ r: Range<Int>) -> Bool { r.allSatisfy { !line.indices.contains($0) || !line[$0] } }
                    if light(i - 4..<i) { total += 40 }
                    if light(i + 7..<i + 11) { total += 40 }
                }
            }
        }
        for y in 0..<size - 1 {
            for x in 0..<size - 1 where self[x, y] == self[x + 1, y] && self[x, y] == self[x, y + 1] && self[x, y] == self[x + 1, y + 1] { total += 3 }
        }
        let count = dark.lazy.filter { $0 }.count
        total += abs(count * 20 - size * size * 10) / (size * size) * 10
        return total
    }
}
