// Labels made of views: menus', form rows' and Settings tabs'; and how a
// stack shares its width with spacers.

import XCTest
import RunwayCore
@testable import SwiftUI

@MainActor
final class ControlLabelTests: XCTestCase {
    private var backend: HeadlessBackend!
    override func setUp() async throws {
        backend = HeadlessBackend()
        Runway.install(backend)
    }

    private func render<V: View>(_ view: V, width: CGFloat = 300, settings: Bool = false) -> (ViewHost, HeadlessWidget) {
        let root = backend.makeWidget(.container) as! HeadlessWidget
        var environment = EnvironmentValues()
        if settings { environment[SettingsTabsKey.self] = true }
        let host = ViewHost(view, backend: backend, container: root, environment: environment)
        host.setSize(CGSize(width: width, height: 300))
        host.render()
        return (host, root)
    }
    private func text(_ s: String, in root: HeadlessWidget) -> HeadlessWidget? { root.all.first { $0.props.text?.plain == s } }

    func testLoweredPriorityGetsItsRoomBeforeASpacer() throws {
        let (h, root) = render(HStack(spacing: 2) {
            Text("No repository").lineLimit(1).layoutPriority(-1)
            Spacer(minLength: 6)
            Text("Send")
        })
        defer { _ = h }
        let label = try XCTUnwrap(text("No repository", in: root))
        let natural = backend.measure(label, proposal: ProposedSize(width: nil, height: nil)).width
        XCTAssertGreaterThanOrEqual(label.windowFrame.width, natural)
        XCTAssertEqual(try XCTUnwrap(text("Send", in: root)).windowFrame.maxX, 300, accuracy: 1)
    }

    func testMenuKeepsALabelMadeOfViews() throws {
        let (h, root) = render(Menu { Button("New") {} } label: {
            RoundedRectangle(cornerRadius: 6).stroke(.gray).frame(width: 40, height: 40).overlay(Text("+"))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden))
        defer { _ = h }
        let menu = try XCTUnwrap(root.all.first { $0.kind == .menuButton })
        XCTAssertTrue(menu.props.hasContent)
        XCTAssertFalse(menu.props.bordered)
        XCTAssertNotNil(text("+", in: menu))
        XCTAssertEqual(menu.windowFrame.size, CGSize(width: 40, height: 40))
        XCTAssertEqual(menu.events.menu.count, 1)
    }

    func testMenuWithAPlainTitleStaysTheToolkits() throws {
        let (h, root) = render(Menu("Sort") { Button("Name") {} })
        defer { _ = h }
        let menu = try XCTUnwrap(root.all.first { $0.kind == .menuButton })
        XCTAssertFalse(menu.props.hasContent)
        XCTAssertEqual(menu.props.title, "Sort")
    }

    func testFormLabelOfSeveralTextsStacksThem() throws {
        let (h, root) = render(Form {
            Toggle(isOn: .constant(true)) {
                Text("Notifications")
                Text("When an agent finishes")
            }
        }.formStyle(.grouped), width: 500)
        defer { _ = h }
        let title = try XCTUnwrap(text("Notifications", in: root)), detail = try XCTUnwrap(text("When an agent finishes", in: root))
        XCTAssertEqual(title.windowFrame.minX, detail.windowFrame.minX, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(detail.windowFrame.minY, title.windowFrame.maxY)
        XCTAssertLessThan(try XCTUnwrap(detail.props.text?.runs.first?.font.size), try XCTUnwrap(title.props.text?.runs.first?.font.size))
    }

    func testSettingsTabsAreAToolbarThatFits() throws {
        struct Tabs: View {
            @State var tab = 0
            var body: some View {
                TabView(selection: $tab) {
                    Text("Page one").tabItem { Label("General", systemImage: "gearshape") }.tag(0)
                    Text("Page two").tabItem { Label("Accounts", systemImage: "person") }.tag(1)
                    Text("Page three").tabItem { Label("Appearance", systemImage: "paintbrush") }.tag(2)
                }
            }
        }
        let (h, root) = render(Tabs(), width: 320, settings: true)
        defer { _ = h }
        XCTAssertNil(root.all.first { $0.kind == .segmented })
        let titles = try ["General", "Accounts", "Appearance"].map { try XCTUnwrap(text($0, in: root)) }
        XCTAssertGreaterThanOrEqual(titles[0].windowFrame.minX, 0)
        XCTAssertLessThanOrEqual(titles[2].windowFrame.maxX, 320)
        XCTAssertNotNil(text("Page one", in: root))
        var button: HeadlessWidget? = titles[1]
        while let b = button, b.events.onTap == nil { button = b.parent }
        try XCTUnwrap(button?.events.onTap)()
        backend.drain()
        h.render()
        XCTAssertNotNil(text("Page two", in: root))
    }
}
