// Animation (moves, transitions, interpolated values), visual effects and
// the shapes' geometry, on the headless backend.

import XCTest
import RunwayCore
@testable import SwiftUI

@MainActor @Observable private final class Model {
    var open = false
    var faded = false
    var completed = false
}

private struct Panel: View {
    let model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.open { Text("Detail").frame(height: 40).transition(.move(edge: .leading).combined(with: .opacity)) }
            Text("Footer").opacity(model.faded ? 0.2 : 1)
        }
    }
}

private struct ByValue: View {
    let model: Model
    var body: some View {
        Text("Row").frame(height: 20).padding(.top, model.open ? 100 : 0).animation(.linear(duration: 0.2), value: model.open)
    }
}

@MainActor
final class AnimationTests: XCTestCase {
    private var backend: HeadlessBackend!
    override func setUp() async throws {
        backend = HeadlessBackend()
        backend.animates = true
        Runway.install(backend)
    }

    private func host<V: View>(_ view: V) -> (ViewHost, HeadlessWidget) {
        let root = backend.makeWidget(.container) as! HeadlessWidget
        let host = ViewHost(view, backend: backend, container: root)
        host.setSize(CGSize(width: 300, height: 300))
        host.render()
        return (host, root)
    }
    private func text(_ s: String, in root: HeadlessWidget) -> HeadlessWidget? { root.all.first { $0.props.text?.plain == s } }

    /// Lets the main actor's timers run, delivering scheduled renders.
    private func wait(_ seconds: Double) async throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            backend.drain()
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        backend.drain()
    }

    func testCurvesStartAtZeroAndEndAtOne() {
        for a in [Animation.linear(duration: 0.3), .easeIn(duration: 0.3), .easeOut, .easeInOut, .spring, .bouncy, .snappy(duration: 0.2), .default] {
            XCTAssertEqual(a.progress(at: 0).value, 0, accuracy: 0.001)
            let end = a.progress(at: a.totalDuration! + 0.001)
            XCTAssertEqual(end.value, 1)
            XCTAssertTrue(end.done)
            // Nothing jumps when it stops.
            XCTAssertEqual(a.progress(at: a.totalDuration! * 0.999).value, 1, accuracy: 0.01)
        }
        XCTAssertEqual(Animation.linear(duration: 2).progress(at: 0.5).value, 0.25, accuracy: 1e-9)
        XCTAssertLessThan(Animation.easeIn(duration: 1).progress(at: 0.25).value, 0.25)
        XCTAssertGreaterThan(Animation.easeOut(duration: 1).progress(at: 0.25).value, 0.25)
        XCTAssertTrue((1..<100).contains { Animation.bouncy.progress(at: Double($0) / 100).value > 1 }, "a bouncy spring overshoots")
    }

    func testDelaySpeedAndRepeats() {
        let delayed = Animation.linear(duration: 1).delay(1)
        XCTAssertEqual(delayed.progress(at: 0.5).value, 0)
        XCTAssertEqual(delayed.progress(at: 1.5).value, 0.5, accuracy: 1e-9)
        XCTAssertEqual(Animation.linear(duration: 1).speed(2).progress(at: 0.25).value, 0.5, accuracy: 1e-9)
        let forever = Animation.linear(duration: 1).repeatForever()
        XCTAssertNil(forever.totalDuration)
        XCTAssertEqual(forever.progress(at: 1.25).value, 0.75, accuracy: 1e-9)
        XCTAssertFalse(forever.progress(at: 100.5).done)
        XCTAssertEqual(Animation.linear(duration: 1).repeatForever(autoreverses: false).progress(at: 1.25).value, 0.25, accuracy: 1e-9)
    }

    func testMoveIsDrawnFromWhereItWas() async throws {
        let model = Model()
        let (host, root) = host(Panel(model: model))
        let footer = text("Footer", in: root)!
        let before = footer.frame.minY
        withAnimation(.linear(duration: 0.15)) { model.open = true }
        backend.drain()
        // Laid out in its new place at once, drawn in its old one.
        XCTAssertNotEqual(footer.frame.minY, before)
        XCTAssertEqual(footer.frame.minY + footer.presentation.transform.ty, before, accuracy: 8)
        let detail = text("Detail", in: root)!
        XCTAssertLessThan(detail.presentation.opacity, 0.5)
        XCTAssertLessThan(detail.presentation.transform.tx, 0)
        try await wait(0.3)
        XCTAssertEqual(footer.presentation, .settled)
        XCTAssertEqual(detail.presentation, .settled)
        host.tearDown()
    }

    func testRemovedViewLeavesThroughItsTransition() async throws {
        let model = Model()
        model.open = true
        let (host, root) = host(Panel(model: model))
        let detail = text("Detail", in: root)!
        withAnimation(.linear(duration: 0.15)) { model.open = false }
        backend.drain()
        XCTAssertTrue(root.all.contains { $0 === detail }, "still shown on its way out")
        XCTAssertFalse(detail.destroyed)
        XCTAssertFalse(detail.presentation.interactive)
        try await wait(0.3)
        XCTAssertFalse(root.all.contains { $0 === detail })
        XCTAssertTrue(detail.destroyed)
        host.tearDown()
    }

    func testChangesWithoutAnimationApplyAtOnce() {
        let model = Model()
        let (host, root) = host(Panel(model: model))
        model.open = true
        backend.drain()
        XCTAssertEqual(text("Detail", in: root)!.presentation, .settled)
        XCTAssertEqual(text("Footer", in: root)!.presentation, .settled)
        let detail = text("Detail", in: root)!
        model.open = false
        backend.drain()
        XCTAssertTrue(detail.destroyed)
        host.tearDown()
    }

    func testOpacityIsInterpolated() async throws {
        let model = Model()
        let (host, root) = host(Panel(model: model))
        withAnimation(.linear(duration: 0.2)) { model.faded = true }
        backend.drain()
        XCTAssertGreaterThan(text("Footer", in: root)!.props.opacity, 0.6)
        try await wait(0.35)
        XCTAssertEqual(text("Footer", in: root)!.props.opacity, 0.2, accuracy: 1e-6)
        host.tearDown()
    }

    func testAnimationForAValue() async throws {
        let model = Model()
        let (host, root) = host(ByValue(model: model))
        let row = text("Row", in: root)!
        model.open = true
        backend.drain()
        XCTAssertNotEqual(row.presentation.transform.ty, 0)
        try await wait(0.35)
        XCTAssertEqual(row.presentation, .settled)
        host.tearDown()
    }

    func testCompletionRunsAfterTheAnimation() async throws {
        let model = Model()
        withAnimation(.linear(duration: 0.1), { model.open = true }, completion: { model.completed = true })
        try await wait(0.03)
        XCTAssertFalse(model.completed)
        try await wait(0.2)
        XCTAssertTrue(model.completed)
    }

    func testReducedMotionSettlesAtOnce() {
        backend.animates = false
        let model = Model()
        let (host, root) = host(Panel(model: model))
        withAnimation { model.open = true }
        backend.drain()
        XCTAssertEqual(text("Footer", in: root)!.presentation, .settled)
        host.tearDown()
    }

    // MARK: Effects

    func testEffectsReachTheirContainer() {
        let (host, root) = host(Text("Card").frame(width: 100, height: 50).clipShape(RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2).scaleEffect(0.5))
        let effects = root.all.map(\.effect).filter { $0 != .none }
        XCTAssertEqual(effects.count, 3)
        XCTAssertEqual(effects.first { $0.clip != nil }?.clip, .roundedRect(CGRect(x: 0, y: 0, width: 100, height: 50), radius: 8))
        let shadow = effects.compactMap(\.shadow).first
        XCTAssertEqual(shadow?.radius, 6)
        XCTAssertEqual(shadow?.color.a ?? 0, 0.25, accuracy: 1e-6)
        // About the centre: the middle stays put.
        let t = effects.first { !$0.transform.isIdentity }!.transform
        XCTAssertEqual(CGPoint(x: 50, y: 25).applying(t).x, 50, accuracy: 1e-6)
        XCTAssertEqual(t.a, 0.5)
        host.tearDown()
    }

    func testInsetAndUnevenShapes() {
        let r = CGRect(x: 0, y: 0, width: 40, height: 20)
        XCTAssertEqual(RoundedRectangle(cornerRadius: 6).inset(by: 2).path(in: r).boundingRect, r.insetBy(dx: 2, dy: 2))
        XCTAssertEqual(Rectangle().inset(by: 3).path(in: r).boundingRect, r.insetBy(dx: 3, dy: 3))
        let top = UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8).path(in: r).cgPath
        XCTAssertFalse(top.contains(CGPoint(x: 0.5, y: 0.5)), "the top corners are round")
        XCTAssertTrue(top.contains(CGPoint(x: 0.5, y: 19.5)), "the bottom ones are square")
    }

    func testEvenOddFillKeepsItsHole() {
        var ring = Path()
        ring.addRect(CGRect(x: 0, y: 0, width: 30, height: 30))
        ring.addRect(CGRect(x: 10, y: 10, width: 10, height: 10))
        let path = ring.shapePath.evenOddAsWinding.cgPath
        XCTAssertTrue(path.contains(CGPoint(x: 5, y: 5), using: .winding))
        XCTAssertFalse(path.contains(CGPoint(x: 15, y: 15), using: .winding))
    }
}
