// The main menu of a SwiftUI app: Commands, CommandMenu, CommandGroup and
// the standard menus they add to, change or replace items of. It becomes
// `NSApp.mainMenu`, so its key equivalents and the windows' menu bars work
// as an AppKit app's do. MenuBarExtra's menu is made here too.

import Foundation
@_spi(Runway) import AppKit
import RunwayCore

// MARK: Commands

@MainActor @preconcurrency
public protocol Commands {
    associatedtype Body: Commands
    @CommandsBuilder @MainActor @preconcurrency var body: Self.Body { get }
}

extension Never: Commands {}

@MainActor protocol PrimitiveCommands {
    func collect(into set: CommandSet)
}
extension PrimitiveCommands {
    public var body: Never { fatalError() }
}

@resultBuilder
public enum CommandsBuilder {
    public static func buildExpression<C: Commands>(_ c: C) -> C { c }
    public static func buildBlock() -> EmptyCommands { EmptyCommands() }
    public static func buildBlock<C: Commands>(_ c: C) -> C { c }
    public static func buildBlock<each C: Commands>(_ commands: repeat each C) -> _TupleCommands<repeat each C> { _TupleCommands(repeat each commands) }
    public static func buildIf<C: Commands>(_ c: C?) -> _OptionalCommands<C> { _OptionalCommands(commands: c) }
    public static func buildEither<T: Commands, F: Commands>(first: T) -> _EitherCommands<T, F> { _EitherCommands(first: first, second: nil) }
    public static func buildEither<T: Commands, F: Commands>(second: F) -> _EitherCommands<T, F> { _EitherCommands(first: nil, second: second) }
    public static func buildLimitedAvailability<C: Commands>(_ c: C) -> C { c }
}

public struct EmptyCommands: Commands, PrimitiveCommands {
    public typealias Body = Never
    public init() {}
    func collect(into set: CommandSet) {}
}
public struct _TupleCommands<each C: Commands>: Commands, PrimitiveCommands {
    public typealias Body = Never
    let commands: (repeat each C)
    init(_ c: repeat each C) { commands = (repeat each c) }
    func collect(into set: CommandSet) { for c in repeat each commands { set.collect(c) } }
}
public struct _OptionalCommands<C: Commands>: Commands, PrimitiveCommands {
    public typealias Body = Never
    let commands: C?
    func collect(into set: CommandSet) { if let commands { set.collect(commands) } }
}
public struct _EitherCommands<T: Commands, F: Commands>: Commands, PrimitiveCommands {
    public typealias Body = Never
    let first: T?, second: F?
    func collect(into set: CommandSet) {
        if let first { set.collect(first) }
        if let second { set.collect(second) }
    }
}

/// A menu of the app's own, between View and Window.
public struct CommandMenu<Content: View>: Commands, PrimitiveCommands {
    public typealias Body = Never
    let name: String
    let content: Content
    public nonisolated init(_ nameKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        name = Text.localized(nameKey.string, table: nil, bundle: nil)
        self.content = content()
    }
    public nonisolated init(_ name: Text, @ViewBuilder content: () -> Content) { self.name = name.plainText; self.content = content() }
    @_disfavoredOverload
    public nonisolated init<S: StringProtocol>(_ name: S, @ViewBuilder content: () -> Content) { self.name = String(name); self.content = content() }
    func collect(into set: CommandSet) { set.menus.append((name, { MenuItems.collect(content, $0) })) }
}

/// Items for a place in the standard menus.
public struct CommandGroup<Content: View>: Commands, PrimitiveCommands {
    public typealias Body = Never
    let change: CommandSet.Change
    let placement: CommandGroupPlacement
    let content: Content
    public nonisolated init(replacing group: CommandGroupPlacement, @ViewBuilder addition: () -> Content) { change = .replacing; placement = group; content = addition() }
    public nonisolated init(after group: CommandGroupPlacement, @ViewBuilder addition: () -> Content) { change = .after; placement = group; content = addition() }
    public nonisolated init(before group: CommandGroupPlacement, @ViewBuilder addition: () -> Content) { change = .before; placement = group; content = addition() }
    func collect(into set: CommandSet) { set.groups.append((change, placement, { MenuItems.collect(content, $0) })) }
}

public struct CommandGroupPlacement: Hashable, Sendable {
    let name: String
    public static let appInfo = Self(name: "appInfo"), appSettings = Self(name: "appSettings"), systemServices = Self(name: "systemServices")
    public static let appVisibility = Self(name: "appVisibility"), appTermination = Self(name: "appTermination")
    public static let newItem = Self(name: "newItem"), saveItem = Self(name: "saveItem"), importExport = Self(name: "importExport"), printItem = Self(name: "printItem")
    public static let undoRedo = Self(name: "undoRedo"), pasteboard = Self(name: "pasteboard"), textEditing = Self(name: "textEditing"), textFormatting = Self(name: "textFormatting")
    public static let toolbar = Self(name: "toolbar"), sidebar = Self(name: "sidebar")
    public static let windowSize = Self(name: "windowSize"), windowList = Self(name: "windowList"), singleWindowList = Self(name: "singleWindowList")
    public static let windowArrangement = Self(name: "windowArrangement"), help = Self(name: "help")
}

/// The system's Show Sidebar item.
public struct SidebarCommands: Commands {
    public init() {}
    public var body: some Commands {
        CommandGroup(replacing: .sidebar) {
            Button("Toggle Sidebar") { NSApp.sendAction(Selector("toggleSidebar:"), to: nil, from: nil) }
                .keyboardShortcut("s", modifiers: [.command, .control])
        }
    }
}
public struct ToolbarCommands: Commands { public init() {}; public var body: some Commands { EmptyCommands() } }
public struct TextEditingCommands: Commands { public init() {}; public var body: some Commands { EmptyCommands() } }
public struct TextFormattingCommands: Commands { public init() {}; public var body: some Commands { EmptyCommands() } }
public struct InspectorCommands: Commands { public init() {}; public var body: some Commands { EmptyCommands() } }

/// What an app's commands declare, in order.
@MainActor final class CommandSet {
    enum Change { case replacing, before, after }
    typealias Items = @MainActor (ResolveContext) -> [MenuItemSpec]
    var menus: [(String, Items)] = []
    var groups: [(Change, CommandGroupPlacement, Items)] = []
    let context: ResolveContext
    private var depth = 0
    init(context: ResolveContext) { self.context = context }
    func collect<C: Commands>(_ commands: C) {
        if let p = commands as? PrimitiveCommands { p.collect(into: self); return }
        depth += 1
        context.host.link(commands, context.child("commands\(depth)"))
        collect(commands.body)
    }
}

extension Scene {
    public func commands<C: Commands>(@CommandsBuilder content: () -> C) -> some Scene { _CommandsScene(base: self, commands: content()) }
    /// Removes the standard items of these groups.
    public func commandsRemoved() -> some Scene { self }
    public func menuBarExtraStyle(_ style: MenuBarExtraStyle) -> some Scene { _MenuBarExtraStyleScene(base: self, style: style) }
}

struct _CommandsScene<Base: Scene, C: Commands>: Scene, PrimitiveScene {
    typealias Body = Never
    let base: Base
    let commands: C
    func collect(into registry: SceneRegistry) {
        registry.collect(base)
        let c = commands
        registry.mainMenu.sources.append { $0.collect(c) }
    }
}
struct _MenuBarExtraStyleScene<Base: Scene>: Scene, PrimitiveScene {
    typealias Body = Never
    let base: Base
    let style: MenuBarExtraStyle
    func collect(into registry: SceneRegistry) {
        let start = registry.extras.count
        registry.collect(base)
        for i in start..<registry.extras.count { registry.extras[i].style = style }
    }
}

public struct MenuBarExtraStyle: Hashable, Sendable {
    let name: String
    public static let automatic = Self(name: "automatic"), menu = Self(name: "menu"), window = Self(name: "window")
}

// MARK: The main menu

/// Builds `NSApp.mainMenu` from the standard menus and the app's commands,
/// again whenever something the commands read changes.
@MainActor final class SceneMenu {
    var sources: [@MainActor (CommandSet) -> Void] = []
    var hasSettings = false
    var hasWindowGroup = false
    var openSettings: () -> Void = {}
    var openNewWindow: () -> Void = {}
    private var host: ViewHost?
    private var scheduled = false

    /// Installs the menu, unless the app has set one itself.
    func install() {
        guard NSApplication.shared.mainMenu == nil else { return }
        rebuild()
    }

    private func rebuild() {
        scheduled = false
        let menu = withObservationTracking { build() } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.scheduleRebuild() } }
        }
        NSApplication.shared.mainMenu = menu
        NSApplication.shared.windowsMenu = menu.items.first { $0.title == "Window" }?.submenu
        NSApplication.shared.helpMenu = menu.items.first { $0.title == "Help" }?.submenu
    }
    private func scheduleRebuild() {
        guard !scheduled else { return }
        scheduled = true
        Runway.backend.schedule { [weak self] in self?.rebuild() }
    }

    func build() -> NSMenu {
        let host = self.host ?? ViewHost(EmptyView())
        self.host = host
        let context = ResolveContext(host: host, env: EnvironmentValues(), path: "commands")
        let set = CommandSet(context: context)
        for s in sources { s(set) }

        func action(_ title: String, _ selector: String, _ key: String = "", _ mask: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: Selector(selector), keyEquivalent: key)
            i.keyEquivalentModifierMask = mask
            return i
        }
        func handler(_ title: String, _ key: String = "", _ run: @escaping () -> Void) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: key)
            i.handler = { _ in run() }
            return i
        }
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ProcessInfo.processInfo.processName
        typealias Section = (CommandGroupPlacement, [NSMenuItem])
        let standard: [(String, [Section])] = [
            (name, [
                (.appInfo, [handler("About \(name)") { NSApplication.shared.orderFrontStandardAboutPanel(nil) }]),
                (.appSettings, hasSettings ? [handler("Settings…", ",") { [weak self] in self?.openSettings() }] : []),
                (.systemServices, []), (.appVisibility, []),
                (.appTermination, [handler("Quit \(name)", "q") { NSApplication.shared.terminate(nil) }]),
            ]),
            ("File", [
                (.newItem, hasWindowGroup ? [handler("New Window", "n") { [weak self] in self?.openNewWindow() }] : []),
                (.saveItem, [action("Close", "performClose:", "w")]),
                (.importExport, []), (.printItem, []),
            ]),
            ("Edit", [
                (.undoRedo, [action("Undo", "undo:", "z"), action("Redo", "redo:", "z", [.command, .shift])]),
                (.pasteboard, [action("Cut", "cut:", "x"), action("Copy", "copy:", "c"), action("Paste", "paste:", "v"),
                               action("Delete", "delete:"), action("Select All", "selectAll:", "a")]),
                (.textEditing, []), (.textFormatting, []),
            ]),
            ("View", [(.toolbar, []), (.sidebar, []),
                      (CommandGroupPlacement(name: "fullScreen"), [action("Enter Full Screen", "toggleFullScreen:", "f", [.command, .control])])]),
            ("Window", [
                (.windowSize, [action("Minimize", "performMiniaturize:", "m"), action("Zoom", "performZoom:")]),
                (.windowList, []), (.singleWindowList, []),
                (.windowArrangement, [handler("Bring All to Front") { NSApplication.shared.arrangeInFront(nil) }]),
            ]),
            ("Help", [(.help, [])]),
        ]

        let bar = NSMenu(title: "")
        func add(_ title: String, _ sections: [[NSMenuItem]]) {
            let menu = NSMenu(title: title)
            for items in sections where !items.isEmpty {
                if let last = menu.items.last, !last.isSeparatorItem, !items[0].isSeparatorItem { menu.addItem(.separator()) }
                for i in items { menu.addItem(i) }
            }
            while menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
            guard !menu.items.isEmpty else { return }
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            bar.addItem(item)
        }
        func built(_ make: CommandSet.Items, _ path: String) -> [NSMenuItem] {
            make(context.child(path)).map(NSMenuItem.init(spec:))
        }
        for (title, sections) in standard {
            if title == "Window" {
                for (i, m) in set.menus.enumerated() { add(m.0, [built(m.1, "menu\(i)")]) }
            }
            add(title, sections.map { placement, items in
                var before: [NSMenuItem] = [], middle = items, after: [NSMenuItem] = [], replaced = false
                for (i, g) in set.groups.enumerated() where g.1 == placement {
                    let new = built(g.2, "group\(i)")
                    switch g.0 {
                    case .replacing:
                        middle = replaced ? middle + new : new
                        replaced = true
                    case .before: before += new
                    case .after: after += new
                    }
                }
                return before + middle + after
            })
        }
        return bar
    }
}

extension NSMenuItem {
    /// An item for a view's menu item (a Button, Toggle, Picker or Menu).
    @MainActor convenience init(spec: MenuItemSpec) {
        if spec.isSeparator {
            self.init(separatorFor: ())
            return
        }
        self.init(title: spec.title, action: nil, keyEquivalent: "")
        if let s = spec.symbol { image = NSImage(systemSymbolName: s, accessibilityDescription: nil) }
        state = spec.checked ? .on : .off
        isEnabled = spec.enabled
        if let key = spec.shortcut {
            keyEquivalent = Self.keyEquivalent(named: key.key)
            var mask: NSEvent.ModifierFlags = []
            if key.command { mask.insert(.command) }
            if key.shift { mask.insert(.shift) }
            if key.option { mask.insert(.option) }
            if key.control { mask.insert(.control) }
            keyEquivalentModifierMask = mask
        }
        if !spec.children.isEmpty {
            let menu = NSMenu(title: spec.title)
            for c in spec.children { menu.addItem(NSMenuItem(spec: c)) }
            submenu = menu
        } else {
            let run = spec.action
            handler = { _ in run?() }
        }
    }

    /// A key name (`KeyPress.key`) as AppKit's key equivalent.
    static func keyEquivalent(named name: String) -> String {
        func function(_ code: Int) -> String { UnicodeScalar(code).map { String(Character($0)) } ?? "" }
        switch name {
        case "return": return "\r"
        case "escape": return "\u{1b}"
        case "backspace": return "\u{8}"
        case "delete": return function(NSDeleteFunctionKey)
        case "tab": return "\t"
        case "space": return " "
        case "up": return function(NSUpArrowFunctionKey)
        case "down": return function(NSDownArrowFunctionKey)
        case "left": return function(NSLeftArrowFunctionKey)
        case "right": return function(NSRightArrowFunctionKey)
        case "home": return function(NSHomeFunctionKey)
        case "end": return function(NSEndFunctionKey)
        case "pageup": return function(NSPageUpFunctionKey)
        case "pagedown": return function(NSPageDownFunctionKey)
        default:
            if name.count > 1, name.hasPrefix("f"), let n = Int(name.dropFirst()) { return function(NSF1FunctionKey + n - 1) }
            return name
        }
    }
}

// MARK: Opening Settings

/// `@Environment(\.openSettings)`.
@MainActor @preconcurrency
public struct OpenSettingsAction {
    public func callAsFunction() { SceneRegistry.shared.openSettings() }
}
extension EnvironmentValues {
    public var openSettings: OpenSettingsAction { OpenSettingsAction() }
}

/// A button that opens the Settings scene.
public struct SettingsLink<Label: View>: View {
    let label: Label
    public init(@ViewBuilder label: () -> Label) { self.label = label() }
    public var body: some View {
        Button { SceneRegistry.shared.openSettings() } label: { label }
    }
}
extension SettingsLink where Label == Text {
    public init() { self.init { Text("Settings…") } }
}

// MARK: Menu bar extras

extension Image {
    /// As an AppKit image.
    @MainActor var platformImage: NSImage? {
        let image: NSImage? = switch source {
        case let .symbol(name), let .named(name): NSImage(systemSymbolName: name, accessibilityDescription: nil)
        case let .pixels(w, h, rgba): NSImage(width: w, height: h, rgba: rgba)
        case let .file(path): NSImage(contentsOfFile: path)
        }
        if renderingTemplate { image?.isTemplate = true }
        return image
    }
}

/// A menu bar extra's status item: its label drawn into the button, and its
/// menu, made afresh each time it opens.
@MainActor final class MenuBarExtraItem: NSObject, NSMenuDelegate {
    let spec: MenuBarExtraSpec
    let item: NSStatusItem
    private let host = ViewHost(EmptyView())

    init(_ spec: MenuBarExtraSpec, openWindow: @escaping () -> Void) {
        self.spec = spec
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        let context = ResolveContext(host: host, env: EnvironmentValues(), path: spec.id)
        if let symbol = spec.systemImage { item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: spec.title) }
        else if let name = spec.image { item.button?.image = NSImage(named: name) }
        else if let image = spec.label?.image() { item.button?.image = image }
        let title = spec.label?.title(context) ?? ""
        if item.button?.image == nil { item.button?.title = title.isEmpty ? spec.title : title }
        item.button?.toolTip = spec.title.isEmpty ? title : spec.title
        if spec.style == .window {
            item.button?.handler = { _ in openWindow() }
        } else {
            let menu = NSMenu(title: spec.title)
            menu.delegate = self
            item.menu = menu
            menuNeedsUpdate(menu)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let context = ResolveContext(host: host, env: EnvironmentValues(), path: spec.id + ".menu")
        menu.items = spec.items(context).map(NSMenuItem.init(spec:))
    }
}

/// What a status item can show of a label view: an image and a title.
struct MenuBarExtraLabel {
    let image: @MainActor () -> NSImage?
    let title: @MainActor (ResolveContext) -> String
}
