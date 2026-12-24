// Lines laid out by a layout manager no text view shows: apps keep one to
// measure text (storage, manager and container of its own), or to find what
// is where in text they draw. A view's text is laid out by the toolkit; this
// breaks lines itself, on the backend's text measuring.

import Foundation
import RunwayCore

@MainActor final class FreeTextLayout {
    struct Line {
        /// Its characters, the line break included.
        var range: NSRange
        var x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat
        /// With the spacing after it.
        var bottom: CGFloat
        var baseline: CGFloat { top + (height * 0.79).rounded() }
    }
    private(set) var lines: [Line] = []
    private let text: NSAttributedString
    private let string: NSString

    /// The size of the text's lines, from the container's top-left.
    var usedSize: CGSize { CGSize(width: lines.map { $0.x + $0.width }.max() ?? 0, height: lines.last?.bottom ?? 0) }

    init(_ source: NSAttributedString, container: NSTextContainer) {
        // Read through its own methods: a text storage keeps its text itself.
        let copy = NSMutableAttributedString(string: source.string)
        source.enumerateAttributes(in: NSRange(location: 0, length: copy.length), options: []) { attributes, range, _ in copy.setAttributes(attributes, range: range) }
        text = copy
        string = text.string as NSString
        let padding = container.lineFragmentPadding
        let width = container.size.width > 0 && container.size.width < 1e7 ? max(1, container.size.width - padding * 2) : CGFloat.greatestFiniteMagnitude
        var y: CGFloat = 0, at = 0
        while at < string.length {
            let para = string.paragraphRange(for: NSRange(location: at, length: 0))
            let style = text.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle
            if at > 0 { y += style?.paragraphSpacingBefore ?? 0 }
            var end = NSMaxRange(para)
            while end > at, Self.isBreak(string.character(at: end - 1)) { end -= 1 }
            var start = at, isFirst = true
            repeat {
                if container.maximumNumberOfLines > 0, lines.count >= container.maximumNumberOfLines { return }
                let indent = (isFirst ? style?.firstLineHeadIndent : style?.headIndent) ?? 0
                let room = max(1, width - indent)
                let next = lineEnd(from: start, to: end, room: room)
                let isLast = next >= end
                let range = NSRange(location: start, length: (isLast ? NSMaxRange(para) : next) - start)
                var seen = isLast ? end : next
                while seen > start, Self.isSpace(string.character(at: seen - 1)) { seen -= 1 }
                let size = measure(NSRange(location: start, length: seen - start), or: start)
                var height = size.height
                if let m = style?.lineHeightMultiple, m > 0 { height *= m }
                height = max(height, style?.minimumLineHeight ?? 0)
                if let m = style?.maximumLineHeight, m > 0 { height = min(height, m) }
                let slack = width < 1e7 ? max(0, room - size.width) : 0
                let x = padding + indent + (style?.alignment == .center ? slack / 2 : style?.alignment == .right ? slack : 0)
                let after = (style?.lineSpacing ?? 0) + (isLast && NSMaxRange(para) < string.length ? style?.paragraphSpacing ?? 0 : 0)
                lines.append(Line(range: range, x: x, top: y, width: size.width, height: height, bottom: y + height + after))
                y += height + after
                start = next
                isFirst = false
            } while start < end
            at = NSMaxRange(para)
        }
        // Text ending in a line break has an empty line after it.
        if let last = lines.last, string.length > 0, Self.isBreak(string.character(at: string.length - 1)) {
            lines.append(Line(range: NSRange(location: string.length, length: 0), x: padding, top: last.bottom, width: 0, height: last.height,
                              bottom: last.bottom + last.height))
        }
    }

    /// Where a character is.
    func character(at i: Int) -> TextCharacterLayout? {
        guard let line = lines.last(where: { $0.range.location <= i }) else { return nil }
        let start = line.range.location, end = min(i + 1, string.length)
        let x0 = min(line.width, i > start ? width(NSRange(location: start, length: i - start)) : 0)
        let x1 = min(line.width, end > start ? width(NSRange(location: start, length: end - start)) : 0)
        return TextCharacterLayout(rect: CGRect(x: line.x + x0, y: line.top, width: max(0, x1 - x0), height: line.height),
                                   lineTop: line.top, lineBottom: line.bottom, baseline: line.baseline)
    }
    /// The character nearest a point.
    func characterIndex(at p: CGPoint) -> Int {
        guard let line = lines.first(where: { p.y < $0.bottom }) ?? lines.last else { return 0 }
        let start = line.range.location
        var lo = 0, hi = max(0, line.range.length - 1)
        while lo < hi {
            let mid = (lo + hi) / 2
            if line.x + width(NSRange(location: start, length: mid + 1)) > p.x { hi = mid } else { lo = mid + 1 }
        }
        return start + lo
    }

    // MARK: Breaking and measuring

    /// Where the line starting at `start` ends: after the last word that fits
    /// (its trailing spaces hang), or within a word too long for a line.
    private func lineEnd(from start: Int, to end: Int, room: CGFloat) -> Int {
        guard start < end, room < 1e7, width(NSRange(location: start, length: end - start)) > room else { return end }
        var stops: [Int] = []
        for i in (start + 1)..<end where breaks(before: i) {
            stops.append(i)
            // Enough to fill any line: nothing is thinner than a point.
            if CGFloat(i - start) > room { break }
        }
        func fits(_ stop: Int) -> Bool {
            var e = stop
            while e > start, Self.isSpace(string.character(at: e - 1)) { e -= 1 }
            return width(NSRange(location: start, length: e - start)) <= room
        }
        if let first = stops.first, fits(first) {
            var lo = 0, hi = stops.count - 1
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if fits(stops[mid]) { lo = mid } else { hi = mid - 1 }
            }
            return stops[lo]
        }
        var lo = start + 1, hi = min(end, start + Int(min(room, 1e5)) + 1)
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if width(NSRange(location: start, length: mid - start)) <= room { lo = mid } else { hi = mid - 1 }
        }
        // Not within a character of several units.
        guard lo < string.length else { return lo }
        let whole = string.rangeOfComposedCharacterSequence(at: lo)
        return whole.location > start ? whole.location : NSMaxRange(whole)
    }
    /// After spaces, hyphens and slashes, and between ideographs.
    private func breaks(before i: Int) -> Bool {
        let a = string.character(at: i - 1), b = string.character(at: i)
        if Self.isSpace(b) { return false }
        if Self.isSpace(a) || Self.isIdeograph(a) || Self.isIdeograph(b) { return true }
        let isWord = (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b > 127
        return isWord && (a == 0x2D || a == 0x2F || a == 0x2013 || a == 0x2014)
    }
    private static func isSpace(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 0x3000 || (0x2000...0x200a).contains(c) }
    private static func isBreak(_ c: UInt16) -> Bool { c == 10 || c == 13 || c == 0x2029 }
    private static func isIdeograph(_ c: UInt16) -> Bool { (0x3040...0x30ff).contains(c) || (0x3400...0x9fff).contains(c) }

    private func width(_ r: NSRange) -> CGFloat { r.length > 0 ? measure(r, or: r.location).width : 0 }
    /// A range's size; an empty one has the height of the text at `place`.
    private func measure(_ r: NSRange, or place: Int) -> CGSize {
        if r.length > 0 { return TextDrawing.measure(TextDrawing.layout(text.attributedSubstring(from: r), width: nil, height: nil)) }
        let attributes = string.length > 0 ? text.attributes(at: min(place, string.length - 1), effectiveRange: nil) : [:]
        return CGSize(width: 0, height: TextDrawing.measure(TextDrawing.layout([TextDrawing.runs(" ", attributes)], paragraph: nil, width: nil, height: nil)).height)
    }
}
