import Foundation

public struct Countdown: Equatable, Sendable {
    private var endsAt: Date
    private var pausedLeft: TimeInterval?

    public init(minutes: Double, at now: Date) { endsAt = now + minutes * 60 }

    public var isPaused: Bool { pausedLeft != nil }
    public func left(at now: Date) -> TimeInterval { max(0, pausedLeft ?? endsAt.timeIntervalSince(now)) }
    public mutating func toggle(at now: Date) {
        if let l = pausedLeft { endsAt = now + l; pausedLeft = nil } else { pausedLeft = left(at: now) }
    }
    public static func text(_ t: TimeInterval) -> String {
        let s = Int((t - 0.001).rounded(.up))   // 8:20 kept as minutes is a hair more than 500 s
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}
