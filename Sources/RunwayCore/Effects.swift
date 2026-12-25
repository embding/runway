// What SwiftUI's visual modifiers do to a whole view as it's drawn, and
// where an animation has it at the moment.

import Foundation
import CoreGraphics

/// Applied to a widget (usually a container around the modified view), in
/// this order: clip, shadow, colour, blur, opacity, transform.
public struct VisualEffect: Hashable, Sendable {
    public struct Shadow: Hashable, Sendable {
        public var color: RGBA
        /// The Gaussian's standard deviation, in points.
        public var radius: CGFloat
        public var x: CGFloat, y: CGFloat
        public init(color: RGBA, radius: CGFloat, x: CGFloat, y: CGFloat) { self.color = color; self.radius = radius; self.x = x; self.y = y }
    }
    /// The shape drawing is limited to, in the widget's coordinates.
    public var clip: ShapePath?
    public var shadow: Shadow?
    /// Colour adjustments (1: unchanged for saturation and contrast, 0 for brightness).
    public var saturation: Double = 1, contrast: Double = 1, brightness: Double = 0
    public var blur: CGFloat = 0
    public var opacity: Double = 1
    /// In the widget's coordinates (its top left is the origin).
    public var transform: CGAffineTransform = .identity
    public init() {}
    public static let none = VisualEffect()

    /// Red, green and blue rows of the 3×3 colour matrix, and what's added to each.
    public var colorMatrix: (rows: [[Double]], offset: Double)? {
        guard saturation != 1 || contrast != 1 || brightness != 0 else { return nil }
        let luma = [0.2126, 0.7152, 0.0722]
        let rows = (0..<3).map { r in (0..<3).map { c in ((1 - saturation) * luma[c] + (r == c ? saturation : 0)) * contrast } }
        return (rows, brightness + (1 - contrast) / 2)
    }
}

/// Where an animation shows a widget, over its real frame and opacity.
public struct WidgetPresentation: Hashable, Sendable {
    public var opacity: Double
    /// In the widget's coordinates.
    public var transform: CGAffineTransform
    /// False for a view that's on its way out: it no longer takes events.
    public var interactive: Bool
    public init(opacity: Double = 1, transform: CGAffineTransform = .identity, interactive: Bool = true) {
        self.opacity = opacity; self.transform = transform; self.interactive = interactive
    }
    public static let settled = WidgetPresentation()
}
