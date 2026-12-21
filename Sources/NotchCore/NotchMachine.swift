import CoreGraphics
import Foundation

public enum Trigger: String, CaseIterable, Sendable { case hover, swipe, hotkey, click, auto }

/// Screen coordinates, origin at the bottom left (as in AppKit).
public struct NotchGeometry: Equatable, Sendable {
    public var notch: CGRect
    public var panel: CGRect
    /// How far along the top edge of the screen the cursor may arrive.
    public enum Reach: String, CaseIterable, Sendable { case notch, wide, edge }
    public var reach: Reach, wing: CGFloat, screen: CGRect
    public init(notch: CGRect, panelSize: CGSize, reach: Reach = .notch, wing: CGFloat = 0, screen: CGRect = .zero) {
        self.notch = notch
        self.reach = reach; self.wing = wing; self.screen = screen
        panel = CGRect(x: notch.midX - panelSize.width / 2, y: notch.maxY - panelSize.height,
                       width: panelSize.width, height: panelSize.height)
    }
    // The cursor rests exactly on the top edge, which CGRect.contains excludes, so extend upwards.
    static func extend(_ r: CGRect, side: CGFloat, bottom: CGFloat) -> CGRect {
        CGRect(x: r.minX - side, y: r.minY - bottom, width: r.width + side * 2, height: r.height + bottom + 20)
    }
    public var core: CGRect { Self.extend(notch, side: 0, bottom: 0) }
    public var zone: CGRect { Self.extend(notch, side: max(40, wing + 10), bottom: 6) }
    /// Only the very edge outside the zone: menus and status icons live right below it.
    public var strip: CGRect {
        switch reach {
        case .notch: .null
        case .wide: CGRect(x: panel.minX, y: notch.maxY - 3, width: panel.width, height: 23)
        case .edge: CGRect(x: screen.minX, y: notch.maxY - 3, width: screen.width, height: 23)
        }
    }
    func invites(_ p: CGPoint) -> Bool { zone.contains(p) || strip.contains(p) }
    public var keepOpen: CGRect { Self.extend(panel, side: 12, bottom: 12) }
}

/// Decides when the panel opens and closes. No clocks or events of its own.
public struct NotchMachine {
    public static let coreDwell = 0.08, sideDwell = 0.25, closeDelay = 0.35, announceTime = 5.0
    public static let swipeDistance: CGFloat = 12

    public var geometry: NotchGeometry
    public private(set) var openedBy: Trigger?
    public var isOpen: Bool { openedBy != nil }

    private var zoneSince: Double?, coreSince: Double?, leftAt: Double?, autoCloseAt: Double?
    private var suppressed = false   // stay closed until the cursor leaves the zone
    private var pinned = false       // opened by keyboard, cursor has not visited yet
    private var swipe: CGFloat = 0

    public init(geometry: NotchGeometry) { self.geometry = geometry }

    /// When `mouse` must be called again even if nothing moves.
    public var deadline: Double? {
        if isOpen { return autoCloseAt ?? leftAt.map { $0 + Self.closeDelay } }
        if suppressed { return nil }
        return [coreSince.map { $0 + Self.coreDwell }, zoneSince.map { $0 + Self.sideDwell }]
            .compactMap { $0 }.min()
    }

    public mutating func mouse(_ p: CGPoint, at t: Double) {
        if isOpen {
            if geometry.keepOpen.contains(p) { leftAt = nil; pinned = false; autoCloseAt = nil }
            else if !pinned, autoCloseAt == nil { leftAt = leftAt ?? t }
        } else {
            let inZone = geometry.invites(p)
            if !inZone { suppressed = false; swipe = 0 }
            zoneSince = inZone ? (zoneSince ?? t) : nil
            coreSince = geometry.core.contains(p) ? (coreSince ?? t) : nil
        }
        if let d = deadline, t >= d - 0.001 { isOpen ? close(suppress: false) : open(.hover) }
    }

    /// `down` is finger travel towards the user, whatever the scroll direction setting.
    public mutating func scroll(down: CGFloat, began: Bool, at p: CGPoint) {
        if began { swipe = 0 }
        guard isOpen ? geometry.keepOpen.contains(p) : geometry.invites(p) else { swipe = 0; return }
        swipe += down
        if !isOpen, swipe >= Self.swipeDistance { open(.swipe) }
        else if isOpen, swipe <= -Self.swipeDistance { close(suppress: true) }
    }

    public mutating func hotkey() {
        if isOpen { close(suppress: true) } else { open(.hotkey); pinned = true }
    }

    /// Opens by itself for a few seconds; stays while the cursor is on the panel.
    public mutating func announce(at t: Double) {
        if !isOpen { open(.auto) } else if autoCloseAt == nil { return }
        autoCloseAt = t + Self.announceTime
    }

    public mutating func click(_ p: CGPoint) {
        if isOpen {
            if autoCloseAt == nil, !geometry.keepOpen.contains(p) { close(suppress: true) }
        } else if geometry.core.contains(p) { open(.click) }
        else if geometry.invites(p) { suppressed = true }
    }

    private mutating func open(_ by: Trigger) { reset(); openedBy = by }
    private mutating func close(suppress: Bool) { reset(); openedBy = nil; suppressed = suppress }
    private mutating func reset() {
        zoneSince = nil; coreSince = nil; leftAt = nil; autoCloseAt = nil; swipe = 0; suppressed = false; pinned = false
    }
}
