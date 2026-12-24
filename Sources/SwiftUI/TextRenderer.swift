// Text renderers and attributes: `TextRenderer` gets a text's laid-out
// lines and runs, measured by the toolkit's own text widget, and draws
// them into a GraphicsContext.

import Foundation
import RunwayCore

/// A value attached to a run of text for a `TextRenderer` to read.
public protocol TextAttribute {}

public struct TextProxy {
    let measure: @MainActor (ProposedViewSize) -> CGSize
    @MainActor public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { measure(proposal) }
}

@MainActor @preconcurrency
public protocol TextRenderer {
    @MainActor func draw(layout: Text.Layout, in context: inout GraphicsContext)
    @MainActor func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize
    var displayPadding: EdgeInsets { get }
}
extension TextRenderer {
    public func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize { text.sizeThatFits(proposal) }
    public var displayPadding: EdgeInsets { EdgeInsets() }
}

extension Text {
    public func customAttribute<T: TextAttribute>(_ value: T) -> Text {
        var t = self
        for i in t.segments.indices { t.segments[i].attributes[ObjectIdentifier(T.self)] = value }
        return t
    }

    /// Lines of runs, in the text's coordinates.
    public struct Layout: RandomAccessCollection {
        let lines: [Line]
        public var isTruncated = false
        public var startIndex: Int { 0 }
        public var endIndex: Int { lines.count }
        public subscript(i: Int) -> Line { lines[i] }

        public struct TypographicBounds: Equatable {
            public var origin: CGPoint = .zero
            public var width: CGFloat = 0, ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            public init() {}
            init(_ r: TextRunRect) {
                origin = CGPoint(x: r.rect.minX, y: r.baseline)
                width = r.rect.width
                ascent = r.baseline - r.rect.minY
                descent = r.rect.maxY - r.baseline
            }
            public var rect: CGRect { CGRect(x: origin.x, y: origin.y - ascent, width: width, height: ascent + descent) }
        }

        public struct Line: RandomAccessCollection {
            let runs: [Run]
            public var startIndex: Int { 0 }
            public var endIndex: Int { runs.count }
            public subscript(i: Int) -> Run { runs[i] }
            public var origin: CGPoint { runs.first?.typographicBounds.origin ?? .zero }
            public var typographicBounds: TypographicBounds {
                guard let first = runs.first?.typographicBounds else { return TypographicBounds() }
                var b = first
                let rects = runs.map(\.typographicBounds)
                let minX = rects.map(\.origin.x).min() ?? 0, maxX = rects.map { $0.origin.x + $0.width }.max() ?? 0
                b.origin.x = minX
                b.width = maxX - minX
                b.ascent = rects.map(\.ascent).max() ?? 0
                b.descent = rects.map(\.descent).max() ?? 0
                return b
            }
        }

        /// One run on one line. A run isn't split into glyphs here: it has
        /// one slice, itself.
        public struct Run: RandomAccessCollection {
            public let typographicBounds: TypographicBounds
            let attributes: [ObjectIdentifier: any TextAttribute]
            let text: StyledText
            public var startIndex: Int { 0 }
            public var endIndex: Int { 1 }
            public subscript(i: Int) -> RunSlice { RunSlice(run: self) }
            public subscript<T: TextAttribute>(key: T.Type) -> T? { attributes[ObjectIdentifier(key)] as? T }
        }
        public struct RunSlice {
            public let run: Run
            public var typographicBounds: TypographicBounds { run.typographicBounds }
            public subscript<T: TextAttribute>(key: T.Type) -> T? { run[key] }
        }
    }
}

extension GraphicsContext {
    public struct TextDrawingOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let disablesSubpixelQuantization = Self(rawValue: 1)
    }
    @MainActor public func draw(_ line: Text.Layout.Line, options: TextDrawingOptions = []) { for run in line { draw(run) } }
    @MainActor public func draw(_ slice: Text.Layout.RunSlice, options: TextDrawingOptions = []) { draw(slice.run) }
    @MainActor public func draw(_ run: Text.Layout.Run, options: TextDrawingOptions = []) {
        var text = run.text
        for i in text.runs.indices { text.runs[i].color = text.runs[i].color?.multiplyingAlpha(opacity) }
        // A hair wider than measured, so rounding never truncates it.
        var r = run.typographicBounds.rect
        r.size.width = r.width.rounded(.up) + 1
        recorder.commands.append(.text(text, r.applying(transform)))
    }
}

struct AnyTextRenderer {
    let draw: @MainActor (Text.Layout, inout GraphicsContext) -> Void
    let size: @MainActor (ProposedViewSize, TextProxy) -> CGSize
}
private struct TextRendererKey: EnvironmentKey { static var defaultValue: AnyTextRenderer? { nil } }
extension EnvironmentValues {
    var _textRenderer: AnyTextRenderer? { get { self[TextRendererKey.self] } set { self[TextRendererKey.self] = newValue } }
}
extension View {
    public func textRenderer<T: TextRenderer>(_ renderer: T) -> some View {
        environment { $0._textRenderer = AnyTextRenderer(draw: { renderer.draw(layout: $0, in: &$1) }, size: { renderer.sizeThatFits(proposal: $0, text: $1) }) }
    }
}

/// Text drawn by a renderer: a text widget only measures, a canvas shows
/// what the renderer draws.
final class RenderedTextNode: LayoutNode {
    let measuring: NativeWidget, canvas: NativeWidget
    let backend: Backend
    let text: Text
    let styled: StyledText
    let env: EnvironmentValues
    let renderer: AnyTextRenderer
    init(measuring: NativeWidget, canvas: NativeWidget, backend: Backend, text: Text, styled: StyledText, env: EnvironmentValues, renderer: AnyTextRenderer) {
        self.measuring = measuring; self.canvas = canvas; self.backend = backend
        self.text = text; self.styled = styled; self.env = env; self.renderer = renderer
    }
    override var textContent: String? { styled.plain }
    override func sizeThatFits(_ p: ProposedSize) -> CGSize {
        renderer.size(ProposedViewSize(width: p.width, height: p.height), TextProxy { [backend, measuring] in
            backend.measure(measuring, proposal: ProposedSize(width: $0.width, height: $0.height))
        })
    }
    override func place(_ rect: CGRect, _ sink: PlacementSink) {
        var lines: [[Text.Layout.Run]] = []
        for r in backend.textRunRects(measuring, width: rect.width) where styled.runs.indices.contains(r.run) {
            while lines.count <= r.line { lines.append([]) }
            var piece = styled
            piece.runs = [styled.runs[r.run]]
            piece.lineLimit = 1
            piece.alignment = .leading
            if let range = r.range { piece.runs[0].string = String(piece.runs[0].string.unicodeScalars.dropFirst(range.lowerBound).prefix(range.count)) }
            let attributes = text.segments.indices.contains(r.run) ? text.segments[r.run].attributes : [:]
            lines[r.line].append(Text.Layout.Run(typographicBounds: .init(r), attributes: attributes, text: piece))
        }
        var g = GraphicsContext(env: env)
        g.opacity = env._opacity
        renderer.draw(Text.Layout(lines: lines.map { Text.Layout.Line(runs: $0) }), &g)
        var p = WidgetProps()
        p.drawing = g.recorder.commands
        backend.update(canvas, props: p, events: WidgetEvents())
        sink.add(canvas, rect)
    }
}
