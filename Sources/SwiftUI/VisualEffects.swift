// Modifiers that change how a view is drawn without changing its layout:
// opacity, scale, shadow, clipping to a shape, blur and colour adjustments.

import Foundation
import CoreGraphics
import RunwayCore

/// A container around a view, drawn through an effect worked out for its size.
final class EffectNode: LayoutNode {
    let widget: NativeWidget?
    let backend: Backend
    let content: ContainerNode
    let effect: (CGSize) -> VisualEffect
    init(widget: NativeWidget?, backend: Backend, content: LayoutNode, effect: @escaping (CGSize) -> VisualEffect) {
        self.widget = widget
        self.backend = backend
        self.content = ContainerNode(widget: widget, backend: backend, content: content, sizing: .hug)
        self.effect = effect
        super.init()
        layoutPriority = content.layoutPriority
        tag = content.tag
        tagValue = content.tagValue
    }
    override var guideChild: LayoutNode? { content }
    override var children: [LayoutNode] { [content] }
    override var textContent: String? { content.textContent }
    override var menuItem: MenuItemSpec? { content.content.menuItem }
    override var isSpacer: Bool { content.content.isSpacer }
    override var isEmptyLayout: Bool { content.content.isEmptyLayout }
    override func sizeThatFits(_ p: ProposedSize) -> CGSize { content.size(p) }
    override func place(_ rect: CGRect, _ sink: PlacementSink) {
        content.place(rect, sink)
        if let widget { backend.setEffect(widget, effect(rect.integralRounded.size)) }
    }
}

extension View {
    /// Draws the view through an effect. `make` runs in the render (it may
    /// ask the context for animated values); what it returns, at placement.
    func effect(_ name: String, _ make: @escaping @MainActor (ResolveContext) -> (CGSize) -> VisualEffect) -> some View {
        nodes(name) { ns, ctx in
            guard !ns.isEmpty else { return ns }
            if ns.count == 1, ns[0].isEmptyLayout { return ns }
            let inner: LayoutNode = ns.count == 1 ? ns[0] : ZStackNode(alignment: .center, children: ns)
            return [EffectNode(widget: ctx.widget(.container, name), backend: ctx.host.backend, content: inner, effect: make(ctx))]
        }
    }

    public func opacity(_ opacity: Double) -> some View { OpacityView(content: self, opacity: opacity) }

    public func scaleEffect(_ s: CGSize, anchor: UnitPoint = .center) -> some View {
        effect("scale") { ctx in
            let v = ctx.animated("scale", AnimatablePair(s.width, s.height))
            return { size in
                var e = VisualEffect()
                e.transform = CGAffineTransform(a: v.first, b: 0, c: 0, d: v.second,
                                                tx: anchor.x * size.width * (1 - v.first), ty: anchor.y * size.height * (1 - v.second))
                return e
            }
        }
    }
    public func scaleEffect(_ s: CGFloat, anchor: UnitPoint = .center) -> some View { scaleEffect(CGSize(width: s, height: s), anchor: anchor) }
    public func scaleEffect(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> some View { scaleEffect(CGSize(width: x, height: y), anchor: anchor) }

    public func shadow(color: Color = Color(white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some View {
        effect("shadow") { ctx in
            let c = color.resolve(ctx.env)
            let v = ctx.animated("shadow", AnimatablePair(AnimatablePair(radius, c.a), AnimatablePair(x, y)))
            return { _ in
                var e = VisualEffect()
                if v.first.second > 0 {
                    e.shadow = .init(color: c.withAlpha(v.first.second), radius: max(0, v.first.first), x: v.second.first, y: v.second.second)
                }
                return e
            }
        }
    }

    public func clipShape<S: Shape>(_ shape: S, style: FillStyle = FillStyle()) -> some View {
        effect("clip") { _ in { size in
            var e = VisualEffect()
            e.clip = shape.path(in: CGRect(origin: .zero, size: size)).shapePath
            return e
        } }
    }
    public func cornerRadius(_ radius: CGFloat, antialiased: Bool = true) -> some View { clipShape(RoundedRectangle(cornerRadius: radius)) }

    public func blur(radius: CGFloat, opaque: Bool = false) -> some View {
        effect("blur") { ctx in
            let r = ctx.animated("blur", radius)
            return { _ in var e = VisualEffect(); e.blur = max(0, r); return e }
        }
    }
    public func brightness(_ amount: Double) -> some View {
        effect("brightness") { ctx in let v = ctx.animated("v", amount); return { _ in var e = VisualEffect(); e.brightness = v; return e } }
    }
    public func contrast(_ amount: Double) -> some View {
        effect("contrast") { ctx in let v = ctx.animated("v", amount); return { _ in var e = VisualEffect(); e.contrast = v; return e } }
    }
    public func saturation(_ amount: Double) -> some View {
        effect("saturation") { ctx in let v = ctx.animated("v", amount); return { _ in var e = VisualEffect(); e.saturation = v; return e } }
    }
    public func grayscale(_ amount: Double) -> some View { saturation(1 - amount) }
}

/// Opacity is handed down and multiplied into what each leaf draws.
struct OpacityView<Content: View>: View, PrimitiveView {
    typealias Body = Never
    let content: Content
    let opacity: Double
    func resolve(in ctx: ResolveContext) -> [LayoutNode] {
        let o = ctx.animated("opacity", opacity)
        return ctx.with { $0._opacity *= min(1, max(0, o)) }.resolve(content, "e")
    }
}

/// A solid colour as something to interpolate.
struct RGBAVector: VectorArithmetic {
    var c: SIMD4<Double>
    init(_ c: RGBA) { self.c = SIMD4(c.r, c.g, c.b, c.a) }
    private init(_ c: SIMD4<Double>) { self.c = c }
    var rgba: RGBA { RGBA(c.x, c.y, c.z, min(1, max(0, c.w))) }
    static var zero: Self { Self(SIMD4<Double>.zero) }
    static func + (a: Self, b: Self) -> Self { Self(a.c + b.c) }
    static func - (a: Self, b: Self) -> Self { Self(a.c - b.c) }
    mutating func scale(by rhs: Double) { c *= rhs }
    var magnitudeSquared: Double { (c * c).sum() }
}
