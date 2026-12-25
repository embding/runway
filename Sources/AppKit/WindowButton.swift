// The window's close, minimise and zoom buttons as views. Where the backend
// draws the titlebar, theirs do the work and these only stand for them (to
// configure, hide or measure). An app that moves them into a view of its own
// (a rail down the window's side) shows these instead, drawn as the Mac's.

import Foundation
import RunwayCore
import RunwayObjC

@MainActor final class WindowButton: NSButton {
    private var kind = NSWindow.ButtonType.closeButton
    private weak var owner: NSWindow?
    /// In a view of the app's, and the titlebar goes without.
    private var isHosted = false
    private static let kinds: [(NSWindow.ButtonType, style: String, glyph: String)] = [
        (.closeButton, "rw-window-close", "×"), (.miniaturizeButton, "rw-window-minimize", "−"), (.zoomButton, "rw-window-zoom", "+"),
    ]

    static func make(_ kind: NSWindow.ButtonType, for window: NSWindow) -> NSButton {
        guard let k = kinds.first(where: { $0.0 == kind }) else { return NSButton() }
        let b = WindowButton(frame: CGRect(x: 0, y: 0, width: 12, height: 12))
        b.kind = kind
        b.owner = window
        b.title = k.glyph
        b.isBordered = false
        b.handler = { [weak b] _ in b?.act() }
        b.controlStateChanged()
        return b
    }

    override var intrinsicContentSize: CGSize { CGSize(width: 12, height: 12) }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard let owner, let superview, superview !== owner.windowButtonHost, !isHosted else { return }
        owner.hostsWindowButtons = true
        isHosted = true
        updateHosting()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateHosting()
    }

    /// The titlebar's own go while these show. Buttons that are the system's
    /// (Windows' caption buttons) stay, and these stay out of sight.
    private func updateHosting() {
        guard isHosted, let n = owner?.nativeWindow else { return }
        let hidden = Runway.appKit?.setWindowButtonsHidden(n, true) ?? false
        alphaValue = hidden ? 1 : 0
        isEnabled = hidden
    }

    override func controlStateChanged() {
        super.controlStateChanged()
        guard let ak = Runway.appKit else { return }
        for k in Self.kinds { ak.setStyleClass(native, k.style, k.0 == kind) }
        ak.setStyleClass(native, "rw-window-button", true)
        ak.setStyleClass(native, "rw-lit", isLit)
    }

    /// All three show their glyphs while the pointer is over the group,
    /// which the view they're in says (AppKit asks it `_mouseInGroup:`).
    private var isLit: Bool {
        guard let superview, RunwayObjC.responds(superview, to: Selector("_mouseInGroup:")) else { return false }
        return RunwayObjC.perform(superview, Selector("_mouseInGroup:"), [self]) as? Bool ?? false
    }
    override var needsDisplay: Bool {
        didSet { if isHosted, needsDisplay { Runway.appKit?.setStyleClass(native, "rw-lit", isLit) } }
    }

    override func performClick(_ sender: Any?) { if action != nil { super.performClick(sender) } else { act() } }
    private func act() {
        // An app may have given the button an action of its own.
        guard action == nil else { return }
        switch kind {
        case .closeButton: owner?.performClose(self)
        case .miniaturizeButton: owner?.performMiniaturize(self)
        case .zoomButton: owner?.performZoom(self)
        default: break
        }
    }
}
