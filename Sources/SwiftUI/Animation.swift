// Animation: curves and springs, transactions, transitions, and the driver
// that moves widgets and values between what one render and the next say.
//
// Layout always settles at once. A widget that ends up somewhere else in an
// animated render is drawn where it was and moves to its new place; a view
// that appears or goes does so through its transition (a fade, unless it
// names one). Values that aren't a frame (opacity, scale, an animatable
// shape's data, a fill's colour) are interpolated and re-rendered.

import Foundation
import CoreGraphics
import RunwayCore

public struct Animation: Hashable, Sendable {
    enum Curve: Hashable, Sendable {
        case bezier(Double, Double, Double, Double)
        /// Response (seconds) and damping fraction.
        case spring(Double, Double)
    }
    var curve: Curve
    var duration: Double
    var delay: Double = 0
    var speed: Double = 1
    /// nil: forever.
    var repeats: Int? = 1
    var autoreverses = false

    init(_ curve: Curve, _ duration: Double) { self.curve = curve; self.duration = duration }

    public static let `default` = spring(response: 0.55, dampingFraction: 1)
    public static let linear = linear(duration: 0.35), easeIn = easeIn(duration: 0.35), easeOut = easeOut(duration: 0.35)
    public static let easeInOut = easeInOut(duration: 0.35)
    public static let spring = spring(duration: 0.5), bouncy = bouncy(duration: 0.5), smooth = smooth(duration: 0.5), snappy = snappy(duration: 0.5)
    public static let interactiveSpring = interactiveSpring()
    public static func linear(duration: Double) -> Animation { Animation(.bezier(0, 0, 1, 1), duration) }
    public static func easeIn(duration: Double) -> Animation { Animation(.bezier(0.42, 0, 1, 1), duration) }
    public static func easeOut(duration: Double) -> Animation { Animation(.bezier(0, 0, 0.58, 1), duration) }
    public static func easeInOut(duration: Double) -> Animation { Animation(.bezier(0.42, 0, 0.58, 1), duration) }
    public static func timingCurve(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, duration: Double = 0.35) -> Animation {
        Animation(.bezier(x1, y1, x2, y2), duration)
    }
    public static func spring(response: Double = 0.5, dampingFraction: Double = 0.825, blendDuration: Double = 0) -> Animation {
        let response = max(0.01, response), damping = max(0.05, dampingFraction)
        // Settled once the envelope is within a thousandth.
        let settle = damping < 1 ? 6.9 / damping : 9.2 * max(1, damping)
        return Animation(.spring(response, damping), settle * response / (2 * .pi))
    }
    @_disfavoredOverload
    public static func spring(duration: Double = 0.5, bounce: Double = 0, blendDuration: Double = 0) -> Animation {
        spring(response: duration, dampingFraction: bounce >= 0 ? 1 - bounce : 1 / (1 + bounce))
    }
    public static func interactiveSpring(response: Double = 0.15, dampingFraction: Double = 0.86, blendDuration: Double = 0.25) -> Animation {
        spring(response: response, dampingFraction: dampingFraction)
    }
    public static func interpolatingSpring(mass: Double = 1, stiffness: Double, damping: Double, initialVelocity: Double = 0) -> Animation {
        spring(response: 2 * .pi * (mass / max(0.001, stiffness)).squareRoot(), dampingFraction: damping / (2 * (stiffness * mass).squareRoot()))
    }
    public static func snappy(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { spring(duration: duration, bounce: 0.15 + extraBounce) }
    public static func smooth(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { spring(duration: duration, bounce: extraBounce) }
    public static func bouncy(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { spring(duration: duration, bounce: 0.3 + extraBounce) }

    public func delay(_ d: Double) -> Animation { var a = self; a.delay += d; return a }
    public func speed(_ s: Double) -> Animation { var a = self; a.speed *= max(0.001, s); return a }
    public func repeatForever(autoreverses: Bool = true) -> Animation { var a = self; a.repeats = nil; a.autoreverses = autoreverses; return a }
    public func repeatCount(_ n: Int, autoreverses: Bool = true) -> Animation { var a = self; a.repeats = max(1, n); a.autoreverses = autoreverses; return a }

    /// How long it runs; nil: forever.
    var totalDuration: Double? { repeats.map { delay + duration / speed * Double($0) } }

    /// How far along (0…1, past 1 for springs that overshoot) `time`
    /// seconds in, and whether it's over.
    func progress(at time: Double) -> (value: Double, done: Bool) {
        let t = (time - delay) * speed
        guard t > 0 else { return (0, false) }
        guard duration > 0 else { return (1, true) }
        let round = Int((t / duration).rounded(.down))
        if let repeats, round >= repeats { return (autoreverses && repeats % 2 == 0 ? 0 : 1, true) }
        let local = t - Double(round) * duration
        let backwards = autoreverses && round % 2 == 1
        return (value(at: backwards ? duration - local : local), false)
    }

    private func value(at t: Double) -> Double {
        switch curve {
        case let .spring(response, damping):
            let w = 2 * Double.pi / response
            if damping < 1 {
                let wd = w * (1 - damping * damping).squareRoot()
                return 1 - exp(-damping * w * t) * (cos(wd * t) + damping * w / wd * sin(wd * t))
            }
            if damping == 1 { return 1 - exp(-w * t) * (1 + w * t) }
            let r = w * (damping * damping - 1).squareRoot(), a = -damping * w + r, b = -damping * w - r
            return 1 - (b * exp(a * t) - a * exp(b * t)) / (b - a)
        case let .bezier(x1, y1, x2, y2):
            let x = t / duration
            if x1 == y1, x2 == y2 { return x }
            func at(_ s: Double, _ a: Double, _ b: Double) -> Double { let u = 1 - s; return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s }
            var lo = 0.0, hi = 1.0, s = x
            for _ in 0..<20 {
                if at(s, x1, x2) < x { lo = s } else { hi = s }
                s = (lo + hi) / 2
            }
            return at(s, y1, y2)
        }
    }
}

// MARK: Transactions

public struct Transaction: Sendable {
    public var animation: Animation?
    public var disablesAnimations = false
    public init() {}
    public init(animation: Animation?) { self.animation = animation }

    /// The innermost `withAnimation` or `withTransaction` running (main thread).
    nonisolated(unsafe) static var current: Transaction?
    var effectiveAnimation: Animation? { disablesAnimations ? nil : animation }
}

/// State changed in the body moves to its new look with the animation.
@discardableResult
public func withAnimation<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    try withTransaction(Transaction(animation: animation), body)
}

/// When an animation counts as complete.
public struct AnimationCompletionCriteria: Hashable, Sendable {
    let name: String
    public static let logicallyComplete = AnimationCompletionCriteria(name: "logicallyComplete")
    public static let removed = AnimationCompletionCriteria(name: "removed")
}

public func withAnimation<Result>(_ animation: Animation? = .default, completionCriteria: AnimationCompletionCriteria = .logicallyComplete,
                                  _ body: () throws -> Result, completion: @escaping () -> Void) rethrows -> Result {
    let result = try withAnimation(animation, body)
    let done = UncheckedCompletion(run: completion)
    let animates = Thread.isMainThread && MainActor.assumeIsolated { Runway.backend.animates }
    let wait = animates ? animation?.totalDuration ?? 0 : 0
    DispatchQueue.main.asyncAfter(deadline: .now() + wait) { done.run() }
    return result
}
private struct UncheckedCompletion: @unchecked Sendable { let run: () -> Void }

@discardableResult
public func withTransaction<Result>(_ transaction: Transaction, _ body: () throws -> Result) rethrows -> Result {
    guard Thread.isMainThread else { return try body() }
    let outer = Transaction.current
    Transaction.current = transaction
    defer { Transaction.current = outer }
    return try body()
}

// MARK: Transitions

public struct AnyTransition: Sendable {
    /// What a view looks like before it's in, or once it's out.
    struct Phase: Sendable, Hashable {
        var opacity = 1.0
        var scale: CGFloat = 1
        var anchor = CGPoint(x: 0.5, y: 0.5)
        var offset = CGSize.zero
        /// Moved by this much of its own size.
        var shift = CGSize.zero
        var isIdentity: Bool { self == Phase() }

        func combined(with o: Phase) -> Phase {
            var p = self
            p.opacity *= o.opacity
            if o.scale != 1 { p.scale *= o.scale; p.anchor = o.anchor }
            p.offset.width += o.offset.width; p.offset.height += o.offset.height
            p.shift.width += o.shift.width; p.shift.height += o.shift.height
            return p
        }
        /// For a widget at `frame` in a view at `group`, in the widget's coordinates.
        func transform(for frame: CGRect, in group: CGRect) -> CGAffineTransform {
            let ax = group.minX + anchor.x * group.width - frame.minX, ay = group.minY + anchor.y * group.height - frame.minY
            return CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                     tx: ax * (1 - scale) + offset.width + shift.width * group.width,
                                     ty: ay * (1 - scale) + offset.height + shift.height * group.height)
        }
    }
    var insertion = Phase(), removal = Phase()
    var animation: Animation?

    init(_ both: Phase = Phase()) { insertion = both; removal = both }
    init(insertion: Phase, removal: Phase) { self.insertion = insertion; self.removal = removal }

    public static let identity = AnyTransition()
    public static let opacity = AnyTransition(Phase(opacity: 0))
    public static let scale = scale(scale: 0.01)
    public static let slide = AnyTransition(insertion: Phase(shift: CGSize(width: -1, height: 0)), removal: Phase(shift: CGSize(width: 1, height: 0)))
    public static let blurReplace = AnyTransition(Phase(opacity: 0, scale: 0.96))
    private static func shift(_ edge: Edge) -> CGSize {
        switch edge {
        case .top: CGSize(width: 0, height: -1)
        case .bottom: CGSize(width: 0, height: 1)
        case .leading: CGSize(width: -1, height: 0)
        case .trailing: CGSize(width: 1, height: 0)
        }
    }
    public static func move(edge: Edge) -> AnyTransition { AnyTransition(Phase(shift: shift(edge))) }
    public static func push(from edge: Edge) -> AnyTransition {
        let s = shift(edge)
        return AnyTransition(insertion: Phase(opacity: 0, shift: s), removal: Phase(opacity: 0, shift: CGSize(width: -s.width, height: -s.height)))
    }
    public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> AnyTransition { offset(CGSize(width: x, height: y)) }
    public static func offset(_ o: CGSize) -> AnyTransition { AnyTransition(Phase(offset: o)) }
    public static func scale(scale: CGFloat, anchor: UnitPoint = .center) -> AnyTransition {
        AnyTransition(Phase(scale: max(0.01, scale), anchor: CGPoint(x: anchor.x, y: anchor.y)))
    }
    public static func asymmetric(insertion: AnyTransition, removal: AnyTransition) -> AnyTransition {
        AnyTransition(insertion: insertion.insertion, removal: removal.removal)
    }
    public func combined(with other: AnyTransition) -> AnyTransition {
        var t = self
        t.insertion = insertion.combined(with: other.insertion)
        t.removal = removal.combined(with: other.removal)
        t.animation = animation ?? other.animation
        return t
    }
    public func animation(_ a: Animation?) -> AnyTransition { var t = self; t.animation = a; return t }
}

extension View {
    public func transition(_ t: AnyTransition) -> some View { eachNode("transition") { n, _ in TransitionNode(n, t) } }
    /// Changes made while `value` changes move with the animation.
    public func animation<V: Equatable>(_ animation: Animation?, value: V) -> some View {
        AnimationModifierView(content: self, animation: animation, value: value)
    }
    @_disfavoredOverload
    public func animation(_ animation: Animation?) -> some View { AnimationModifierView(content: self, animation: animation, value: nil as Int?) }
    public func transaction(_ transform: @escaping (inout Transaction) -> Void) -> some View {
        nodes("transaction") { ns, ctx in
            var t = Transaction(animation: ctx.host.animator.current)
            transform(&t)
            return ns.map { AnimationNode($0, t.effectiveAnimation) }
        }
    }
}

struct AnimationModifierView<Content: View, Value: Equatable>: View, PrimitiveView {
    typealias Body = Never
    let content: Content
    let animation: Animation?
    /// nil: every change is animated.
    let value: Value?

    func resolve(in ctx: ResolveContext) -> [LayoutNode] {
        let c = ctx.child("animation")
        let animator = ctx.host.animator
        guard animator.enabled, !ctx.dryRun else { return c.resolve(content, "c").map { AnimationNode($0, nil) } }
        var applies = value == nil
        if let value {
            let last: Last = ctx.host.stateBox(c.path + "$value") { Last(value) }.value
            applies = last.value != value
            last.value = value
        }
        let outer = animator.current
        if applies { animator.current = animation }
        defer { animator.current = outer }
        return c.resolve(content, "c").map { AnimationNode($0, applies ? .some(animation) : nil) }
    }
    final class Last { var value: Value; init(_ v: Value) { value = v } }
}

/// Passes everything through to its child.
class WrapperNode: LayoutNode {
    let child: LayoutNode
    init(_ child: LayoutNode) {
        self.child = child
        super.init()
        layoutPriority = child.layoutPriority
        tag = child.tag
        tagValue = child.tagValue
    }
    override var guideChild: LayoutNode? { child }
    override var children: [LayoutNode] { [child] }
    override var textContent: String? { child.textContent }
    override var menuItem: MenuItemSpec? { child.menuItem }
    override var isSpacer: Bool { child.isSpacer }
    override var isEmptyLayout: Bool { child.isEmptyLayout }
    override func sizeThatFits(_ p: ProposedSize) -> CGSize { child.size(p) }
    override func place(_ rect: CGRect, _ sink: PlacementSink) { child.place(rect, sink) }
}

/// Places what's inside with an animation of its own, once.
final class AnimationNode: WrapperNode {
    /// Outer nil: the enclosing one; inner nil: none.
    private var animation: Animation??
    init(_ child: LayoutNode, _ animation: Animation??) { self.animation = animation; super.init(child) }
    override func place(_ rect: CGRect, _ sink: PlacementSink) {
        guard let a = animation else { child.place(rect, sink); return }
        animation = nil
        let outer = sink.animation
        sink.animation = a
        if let a { sink.removalAnimation = a }
        child.place(rect, sink)
        sink.animation = outer
    }
}

final class TransitionNode: WrapperNode {
    private let transition: AnyTransition
    init(_ child: LayoutNode, _ transition: AnyTransition) { self.transition = transition; super.init(child) }
    override func place(_ rect: CGRect, _ sink: PlacementSink) {
        let outer = sink.transition
        sink.transition = (transition, rect.offsetBy(dx: -sink.offset.x, dy: -sink.offset.y))
        child.place(rect, sink)
        sink.transition = outer
    }
}

// MARK: The driver

/// How a widget was placed, for moving it to its place.
struct PlacementMotion {
    var animation: Animation?
    var transition: (AnyTransition, CGRect)?
}

/// A value on its way from one render's to the next's.
@MainActor private protocol MovingValue: AnyObject {
    var scope: _ViewScope? { get }
    func finished(at now: Double) -> Bool
}

@MainActor private final class Moving<V: VectorArithmetic>: MovingValue {
    var from: V, to: V
    var animation: Animation?
    var start = 0.0
    weak var scope: _ViewScope?
    init(_ v: V) { from = v; to = v }
    func value(at now: Double) -> V {
        guard let animation else { return to }
        let p = animation.progress(at: now - start)
        if p.done, p.value == 1 { return to }
        return from.interpolated(towards: to, amount: p.value)
    }
    func finished(at now: Double) -> Bool {
        guard let animation else { return true }
        return animation.progress(at: now - start).done
    }
}

/// One window's animations.
@MainActor final class Animator {
    unowned let host: ViewHost
    let enabled: Bool
    /// The animation the render under way applies to what it changes.
    var current: Animation?
    /// The one the next render will (captured when state changed).
    var pending: Animation?

    private struct Tween {
        let widget: NativeWidget
        var from: WidgetPresentation
        var to: WidgetPresentation
        var animation: Animation
        var start: Double
        var ghost = false
        func presentation(at now: Double) -> (WidgetPresentation, Bool) {
            let (p, done) = animation.progress(at: now - start)
            if done { return (to, true) }
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * CGFloat(p) }
            let a = from.transform, b = to.transform
            return (WidgetPresentation(opacity: min(1, max(0, from.opacity + (to.opacity - from.opacity) * p)),
                                       transform: CGAffineTransform(a: mix(a.a, b.a), b: mix(a.b, b.b), c: mix(a.c, b.c), d: mix(a.d, b.d),
                                                                    tx: mix(a.tx, b.tx), ty: mix(a.ty, b.ty)),
                                       interactive: to.interactive), false)
        }
    }
    private var tweens: [ObjectIdentifier: Tween] = [:]
    private var values: [ObjectIdentifier: MovingValue] = [:]
    private var ticking = false

    /// Views on their way out, still shown where they were.
    private struct Ghost {
        let widget: NativeWidget
        let frame: CGRect
        let container: ObjectIdentifier
        /// The sibling it's drawn above.
        let above: ObjectIdentifier?
    }
    private var ghosts: [ObjectIdentifier: Ghost] = [:]
    /// Widgets kept while a ghost shows them, by the ghost that does.
    private var held: [ObjectIdentifier: ObjectIdentifier] = [:]
    private var released: [ObjectIdentifier: [NativeWidget]] = [:]

    init(host: ViewHost) {
        self.host = host
        enabled = host.backend.animates
    }

    private var now: Double { RunwayMetrics.monoMillis() / 1000 }

    // MARK: Values

    /// `target`, or a value on the way to it when the render is animated.
    func value<V: VectorArithmetic>(_ key: String, _ target: V) -> V {
        guard enabled else { return target }
        let box = host.stateBox(key) { Moving(target) }
        let m: Moving<V> = box.value
        let now = now
        if m.to != target {
            m.from = m.value(at: now)
            m.to = target
            m.animation = current
            m.start = now
            m.scope = host.resolvingScope
            values[ObjectIdentifier(m)] = m.animation == nil ? nil : m
            if m.animation != nil { startTicking() }
        }
        return m.value(at: now)
    }

    // MARK: Placements

    /// Whether committing `container` needs the driver at all.
    func concerns(_ motions: [PlacementMotion], removal: Animation?) -> Bool {
        enabled && (!ghosts.isEmpty || removal != nil || motions.contains { $0.animation != nil })
    }

    /// Sets off the moves from the children a container had to those it
    /// gets, and returns what to show: those, and the ones on their way out.
    func commit(_ container: NativeWidget, old: ViewHost.CommitRecord?, new: [(NativeWidget, CGRect)], motions: [PlacementMotion],
                removal: Animation?) -> [(NativeWidget, CGRect)] {
        let id = ObjectIdentifier(container)
        for (w, _) in new { if let g = ghosts[ObjectIdentifier(w)] { revive(g) } }
        guard let old else { return new }
        var before: [ObjectIdentifier: (CGRect, Int)] = [:]
        for (i, (w, f)) in old.children.enumerated() { before[ObjectIdentifier(w)] = (f, i) }
        let now = now
        for ((w, frame), motion) in zip(new, motions) {
            let key = ObjectIdentifier(w)
            if let (was, _) = before.removeValue(forKey: key) {
                guard was != frame, let a = motion.animation else { continue }
                let shown = tweens[key].map { $0.presentation(at: now).0 } ?? .settled
                var t = shown.transform
                if WidgetKinds.kind(of: w) == .canvas, frame.width > 0, frame.height > 0, was.width > 0, was.height > 0 {
                    t = CGAffineTransform(scaleX: was.width / frame.width, y: was.height / frame.height).concatenating(t)
                }
                t.tx += was.minX - frame.minX
                t.ty += was.minY - frame.minY
                start(w, from: WidgetPresentation(opacity: shown.opacity, transform: t), to: .settled, a, at: now)
            } else {
                let transition = motion.transition?.0 ?? .opacity
                guard let a = transition.animation ?? motion.animation, !transition.insertion.isIdentity else { continue }
                let phase = transition.insertion
                let group = motion.transition?.1 ?? frame
                start(w, from: WidgetPresentation(opacity: phase.opacity, transform: phase.transform(for: frame, in: group)), to: .settled, a, at: now)
            }
        }
        // What's left was removed (or moved to another container).
        for (key, (frame, index)) in before {
            guard index < old.motions.count, !host.isUsed(old.children[index].0) else { continue }
            let motion = old.motions[index]
            let transition = motion.transition?.0 ?? .opacity
            guard let a = transition.animation ?? removal, a.repeats != nil, !transition.removal.isIdentity else { continue }
            let w = old.children[index].0
            let phase = transition.removal
            let group = motion.transition?.1 ?? frame
            let above = old.children[..<index].last { c in new.contains { $0.0 === c.0 } }.map { ObjectIdentifier($0.0) }
            ghosts[key] = Ghost(widget: w, frame: frame, container: id, above: above)
            hold(w, for: key)
            start(w, from: tweens[key].map { $0.presentation(at: now).0 } ?? .settled,
                  to: WidgetPresentation(opacity: phase.opacity, transform: phase.transform(for: frame, in: group), interactive: false), a, at: now, ghost: true)
        }
        return withGhosts(id, new)
    }

    private func withGhosts(_ container: ObjectIdentifier, _ children: [(NativeWidget, CGRect)]) -> [(NativeWidget, CGRect)] {
        var out = children
        for g in ghosts.values where g.container == container {
            let at = g.above.flatMap { a in out.firstIndex { ObjectIdentifier($0.0) == a } }.map { $0 + 1 } ?? 0
            out.insert((g.widget, g.frame), at: at)
        }
        return out
    }

    private func start(_ w: NativeWidget, from: WidgetPresentation, to: WidgetPresentation, _ a: Animation, at now: Double, ghost: Bool = false) {
        tweens[ObjectIdentifier(w)] = Tween(widget: w, from: from, to: to, animation: a, start: now, ghost: ghost)
        var first = from
        first.interactive = to.interactive
        host.backend.setPresentation(w, first)
        startTicking()
    }

    // MARK: Views on their way out

    private func hold(_ w: NativeWidget, for ghost: ObjectIdentifier) {
        held[ObjectIdentifier(w)] = ghost
        for c in host.committedChildren(of: w) { hold(c, for: ghost) }
    }

    /// Whether the widget is still showing in a view on its way out: it's
    /// destroyed when that's done.
    func keeps(_ w: NativeWidget) -> Bool {
        let key = ObjectIdentifier(w)
        guard let ghost = held[key] else {
            tweens[key] = nil
            return false
        }
        released[ghost, default: []].append(w)
        return true
    }

    private func revive(_ g: Ghost) {
        let key = ObjectIdentifier(g.widget)
        ghosts[key] = nil
        tweens[key] = nil
        host.backend.setPresentation(g.widget, .settled)
        for (w, by) in held where by == key { held[w] = nil }
        for w in released.removeValue(forKey: key) ?? [] where w !== g.widget { host.backend.destroy(w) }
    }

    private func finish(_ g: Ghost) {
        let key = ObjectIdentifier(g.widget)
        ghosts[key] = nil
        for (w, by) in held where by == key { held[w] = nil; tweens[w] = nil }
        host.recommit(g.container) { withGhosts(g.container, $0) }
        for w in released.removeValue(forKey: key) ?? [] { host.backend.destroy(w) }
    }

    /// Ends everything (the window is going away).
    func stop() {
        for g in Array(ghosts.values) { finish(g) }
        tweens.removeAll()
        values.removeAll()
    }

    // MARK: Time

    private func startTicking() {
        guard !ticking else { return }
        ticking = true
        Task { @MainActor [weak self] in
            while let self, self.tick() { try? await Task.sleep(nanoseconds: 15_000_000) }
        }
    }

    /// Moves everything to where it is now; false when nothing's left.
    private func tick() -> Bool {
        let now = now
        for (key, t) in tweens {
            let (p, done) = t.presentation(at: now)
            if done {
                tweens[key] = nil
                if t.ghost, let g = ghosts[key] { finish(g); continue }
                host.backend.setPresentation(t.widget, .settled)
            } else {
                host.backend.setPresentation(t.widget, p)
            }
        }
        for (key, v) in values {
            if v.finished(at: now) { values[key] = nil }
            host.invalidate(scope: v.scope)
        }
        if !tweens.isEmpty || !values.isEmpty { return true }
        ticking = false
        return false
    }
}

extension ResolveContext {
    /// `target`, or a value on the way to it when the render is animated.
    @MainActor func animated<V: VectorArithmetic>(_ name: String, _ target: V) -> V {
        dryRun ? target : host.animator.value(path + "$" + name, target)
    }
}
