// ImageRenderer: a view laid out off screen, its drawing (shapes, canvases,
// text, images, symbols) painted into a bitmap. Native controls have no
// off-screen look, so they're left out, as AppKit-backed views are on a Mac.

import Foundation
@_spi(Runway) import AppKit
import CoreGraphics
import RunwayCore

@MainActor @preconcurrency
public final class ImageRenderer<Content: View>: ObservableObject {
    public var content: Content
    public var proposedSize = ProposedViewSize.unspecified
    public var scale: CGFloat = 1
    public var isOpaque = false
    public var colorMode: ColorRenderingMode = .nonLinear

    public init(content: Content) { self.content = content }

    public var nsImage: NSImage? {
        guard let cgImage else { return nil }
        return NSImage(cgImage: cgImage, size: CGSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale))
    }

    public var cgImage: CGImage? {
        var image: CGImage?
        render(rasterizationScale: scale) { size, draw in
            let w = Int((size.width * self.scale).rounded(.up)), h = Int((size.height * self.scale).rounded(.up))
            guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            if self.isOpaque { c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
            c.scaleBy(x: self.scale, y: self.scale)
            draw(c)
            image = c.makeImage()
        }
        return image
    }

    /// Hands over the view's size and a closure that draws it into a Core
    /// Graphics context (its origin at the bottom left, as Apple's).
    public func render(rasterizationScale: CGFloat = 1, renderer: (CGSize, (CGContext) -> Void) -> Void) {
        let recorder = RecordingBackend(Runway.backend)
        let host = ViewHost(content, backend: recorder)
        // The first render measures, the second lays out at that size.
        host.render()
        guard let root = host.lastRoot else { return }
        let size = root.size(ProposedSize(width: proposedSize.width, height: proposedSize.height))
        guard size.width.isFinite, size.height.isFinite else { return }
        host.setSize(size)
        host.render()
        renderer(size) { c in
            c.saveGState()
            c.translateBy(x: 0, y: size.height)
            c.scaleBy(x: 1, y: -1)
            recorder.draw(host.container, opacity: 1, into: c)
            c.restoreGState()
        }
        recorder.destroyAll()
    }
}

/// The app's backend, remembering what each widget shows and where.
@MainActor final class RecordingBackend: Backend {
    let base: Backend
    private var props: [ObjectIdentifier: (WidgetKind, NativeWidget, WidgetProps)] = [:]
    private var children: [ObjectIdentifier: [(NativeWidget, CGRect)]] = [:]
    init(_ base: Backend) { self.base = base }

    var name: String { base.name }
    func makeWidget(_ kind: WidgetKind) -> NativeWidget {
        let w = base.makeWidget(kind)
        props[ObjectIdentifier(w)] = (kind, w, WidgetProps())
        return w
    }
    func update(_ widget: NativeWidget, props p: WidgetProps, events: WidgetEvents) {
        props[ObjectIdentifier(widget)]?.2 = p
        base.update(widget, props: p, events: events)
    }
    func measure(_ widget: NativeWidget, proposal: ProposedSize) -> CGSize { base.measure(widget, proposal: proposal) }
    func textBaselines(_ widget: NativeWidget, width: CGFloat?) -> (first: CGFloat, last: CGFloat)? { base.textBaselines(widget, width: width) }
    func textRunRects(_ widget: NativeWidget, width: CGFloat?) -> [TextRunRect] { base.textRunRects(widget, width: width) }
    func contentInsets(_ widget: NativeWidget) -> EdgeInsetsValue { base.contentInsets(widget) }
    func childContainer(_ widget: NativeWidget) -> NativeWidget { widget }
    func setChildren(_ container: NativeWidget, _ new: [(NativeWidget, CGRect)], contentSize: CGSize) { children[ObjectIdentifier(container)] = new }
    func destroy(_ widget: NativeWidget) {
        props[ObjectIdentifier(widget)] = nil
        children[ObjectIdentifier(widget)] = nil
        base.destroy(widget)
    }
    func destroyAll() { for (_, w, _) in props.values { base.destroy(w) }; props = [:]; children = [:] }
    func makeWindow(_ options: WindowOptions, parent: NativeWindow?) -> NativeWindow { base.makeWindow(options, parent: parent) }
    func run(_ start: @escaping @MainActor () -> Void) { base.run(start) }
    func quit() { base.quit() }
    func schedule(_ work: @escaping @MainActor () -> Void) { base.schedule(work) }
    var colorScheme: ColorSchemeValue { base.colorScheme }
    var onColorSchemeChange: (() -> Void)? { get { nil } set {} }
    var services: PlatformServices { base.services }

    /// Draws a widget and what's in it at the context's origin (top-left, y down).
    func draw(_ widget: NativeWidget, opacity: Double, into c: CGContext) {
        guard let (kind, _, p) = props[ObjectIdentifier(widget)] else { return }
        let size = widgetSizes[ObjectIdentifier(widget)] ?? .zero
        let bounds = CGRect(origin: .zero, size: size)
        c.saveGState()
        defer { c.restoreGState() }
        if p.clips { c.clip(to: bounds) }
        c.setAlpha(kind == .container ? opacity * p.opacity : opacity)
        switch kind {
        case .canvas: for d in p.drawing { c.draw(d) }
        case .text: if let t = p.text { c.draw(.text(t, bounds)) }
        case .image: c.draw(p.image, tint: p.imageTint, in: bounds)
        case .divider: c.setFillColor(gray: colorScheme == .dark ? 1 : 0, alpha: 0.12); c.fill(bounds)
        default: break
        }
        for (child, frame) in children[ObjectIdentifier(widget)] ?? [] {
            c.saveGState()
            c.translateBy(x: frame.minX, y: frame.minY)
            widgetSizes[ObjectIdentifier(child)] = frame.size
            draw(child, opacity: kind == .container ? opacity * p.opacity : opacity, into: c)
            c.restoreGState()
        }
    }
    private var widgetSizes: [ObjectIdentifier: CGSize] = [:]
}

extension RGBA { var components: [CGFloat] { [r, g, b, a].map { CGFloat($0) } } }

extension CGContext {
    /// A draw command into a context whose y axis points down.
    func draw(_ command: DrawCommand) {
        switch command {
        case let .fill(path, paint):
            let p = path.cgPath
            saveGState()
            switch paint {
            case let .color(c):
                setFillColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
                addPath(p)
                fillPath()
            default:
                addPath(p)
                clip()
                gradient(paint, in: path.bounds)
            }
            restoreGState()
        case let .stroke(path, paint, style):
            saveGState()
            let c = paint.averageColor
            setStrokeColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
            setLineWidth(style.lineWidth); setLineCap(style.lineCap); setLineJoin(style.lineJoin); setMiterLimit(style.miterLimit)
            setLineDash(phase: style.dashPhase, lengths: style.dashLengths)
            addPath(path.cgPath)
            strokePath()
            restoreGState()
        case let .image(source, rect): draw(source, tint: nil, in: rect)
        case let .text(text, rect):
            var l = CGTextLayout(runs: text.runs.map { r in
                CGTextRun(string: r.string, family: r.font.family, size: r.font.size, weight: r.font.weight.rawValue, italic: r.font.italic,
                          monospaced: r.font.design == .monospaced, color: (r.color ?? .black).components, backgroundColor: r.background?.components,
                          underline: r.underline, strikethrough: r.strikethrough, kern: r.tracking)
            }, width: rect.width + 1, height: nil)
            l.alignment = text.alignment == .center ? .center : text.alignment == .trailing ? .right : .left
            l.lineSpacing = text.lineSpacing
            l.maximumLines = text.lineLimit ?? 0
            drawText(l, at: rect.origin, flipped: true)
        case let .displayList(list): draw(list)
        }
    }

    private func gradient(_ paint: Paint, in b: CGRect) {
        func make(_ stops: [GradientStop]) -> CGGradient? {
            CGGradient(colorsSpace: nil, colors: stops.map { CGColor(red: $0.color.r, green: $0.color.g, blue: $0.color.b, alpha: $0.color.a) },
                       locations: stops.map { CGFloat($0.location) })
        }
        func at(_ p: CGPoint) -> CGPoint { CGPoint(x: b.minX + p.x * b.width, y: b.minY + p.y * b.height) }
        let options: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        switch paint {
        case .color: break
        case let .linearGradient(stops, s, e): if let g = make(stops) { drawLinearGradient(g, start: at(s), end: at(e), options: options) }
        case let .radialGradient(stops, center, r0, r1):
            if let g = make(stops) { drawRadialGradient(g, startCenter: at(center), startRadius: r0, endCenter: at(center), endRadius: r1, options: options) }
        }
    }

    func draw(_ source: ImageSource, tint: RGBA?, in rect: CGRect) {
        switch source {
        case .none: return
        case let .symbol(name):
            guard let shapes = SymbolPaths.shapes(name) else { return }
            let ink = tint ?? .black, k = min(rect.width, rect.height) / 24
            saveGState()
            translateBy(x: rect.midX - 12 * k, y: rect.midY - 12 * k)
            scaleBy(x: k, y: k)
            beginTransparencyLayer(auxiliaryInfo: nil)
            setLineCap(.round); setLineJoin(.round)
            setFillColor(red: ink.r, green: ink.g, blue: ink.b, alpha: ink.a)
            setStrokeColor(red: ink.r, green: ink.g, blue: ink.b, alpha: ink.a)
            for s in shapes {
                let path = ShapePath.path(s.elements).cgPath
                setBlendMode(s.knockout ? .clear : .normal)
                setLineWidth(s.strokeWidth)
                if s.fill { addPath(path); fillPath() }
                if s.stroke { addPath(path); strokePath() }
            }
            endTransparencyLayer()
            restoreGState()
        case let .file(path):
            guard let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            drawUpright(image, in: rect)
        case let .pixels(w, h, rgba): drawUpright(CGImage(width: w, height: h, rgba: rgba), in: rect)
        }
    }
    /// Core Graphics draws images bottom-up: turned over for a y-down context.
    private func drawUpright(_ image: CGImage, in rect: CGRect) {
        saveGState()
        translateBy(x: rect.minX, y: rect.maxY)
        scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(origin: .zero, size: rect.size))
        restoreGState()
    }
}
