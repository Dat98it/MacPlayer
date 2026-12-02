import Foundation

/// Picture in picture (0.23.0): the playing video in a small window that floats over every other one, like a browser's.
/// What is decided here, free of AppKit: where the window goes, how big it is, what is remembered for which source, and when it
/// opens or closes by itself.

/// A rectangle in screen points, y up (as AppKit's screen coordinates).
public struct PiPRect: Equatable, Sendable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
}

/// The corner the window sits in. It goes back to one after every move, so it never covers the middle of the screen.
public enum PiPCorner: String, Codable, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
}

/// What is remembered of the window for one source: its width (the height follows the picture) and its corner.
public struct PiPPlacement: Codable, Equatable, Sendable {
    public var width: Double
    public var corner: PiPCorner
    public init(width: Double, corner: PiPCorner) { self.width = width; self.corner = corner }
}

public enum PiPLayout {
    /// Space kept between the window and the edges of the screen.
    public static let margin = 16.0
    public static let minimumWidth = 240.0

    /// What a placement is remembered under: each web site on its own (a site's videos tend to share a shape and a liked size,
    /// as a browser remembers it per site), and one for every file on this Mac.
    public static func key(linkHost: String?) -> String {
        guard var h = linkHost?.lowercased().trimmingCharacters(in: .whitespaces), !h.isEmpty else { return "files" }
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return "site:" + h
    }

    /// The first size: a quarter of the screen's width, between 320 and 640 points.
    public static func defaultWidth(screen: PiPRect) -> Double { min(640, max(320, screen.width * 0.25)) }

    /// The window's size for a width and the picture's shape (width / height), kept between the smallest useful size and 60 % of
    /// the screen each way.
    public static func size(width: Double, aspect: Double, screen: PiPRect) -> (width: Double, height: Double) {
        let a = aspect.isFinite && aspect > 0.1 ? min(aspect, 10) : 16.0 / 9
        var w = min(max(width, minimumWidth), screen.width * 0.6)
        if w / a > screen.height * 0.6 { w = screen.height * 0.6 * a }
        w = max(w, min(minimumWidth, screen.width * 0.6))
        return (w.rounded(), (w / a).rounded())
    }

    /// The window in its corner of the visible screen (inside the menu bar and the Dock).
    public static func frame(width: Double, height: Double, corner: PiPCorner, in screen: PiPRect) -> PiPRect {
        let left = screen.x + margin, right = screen.x + screen.width - margin - width
        let bottom = screen.y + margin, top = screen.y + screen.height - margin - height
        switch corner {
        case .topLeft: return PiPRect(x: left, y: top, width: width, height: height)
        case .topRight: return PiPRect(x: right, y: top, width: width, height: height)
        case .bottomLeft: return PiPRect(x: left, y: bottom, width: width, height: height)
        case .bottomRight: return PiPRect(x: right, y: bottom, width: width, height: height)
        }
    }

    /// The corner nearest to where the window was let go (its middle against the screen's middle).
    public static func nearestCorner(of window: PiPRect, in screen: PiPRect) -> PiPCorner {
        let right = window.midX >= screen.midX, top = window.midY >= screen.midY
        switch (top, right) {
        case (true, true): return .topRight
        case (true, false): return .topLeft
        case (false, true): return .bottomRight
        case (false, false): return .bottomLeft
        }
    }
}

/// When the floating window opens and closes by itself (like a browser that floats a playing video out of a tab you leave).
public enum PiPAuto {
    /// Leaving a window (another app comes to the front, another MacPlayer window, the window put in the Dock) while its video plays.
    public static func opens(enabled: Bool, playing: Bool, hasPicture: Bool, alreadyOpen: Bool) -> Bool {
        enabled && playing && hasPicture && !alreadyOpen
    }

    /// Coming back to the window: a window that opened by itself goes back into it; one opened by hand stays until it is closed.
    public static func closesOnReturn(openedAutomatically: Bool) -> Bool { openedAutomatically }
}
