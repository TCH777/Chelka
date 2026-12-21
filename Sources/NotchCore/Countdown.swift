import Foundation

public struct Countdown: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case plain, work, rest }
    public static let work: TimeInterval = 25 * 60, rest: TimeInterval = 5 * 60
    public private(set) var phase: Phase
    private var endsAt: Date
    private var pausedLeft: TimeInterval?

    public init(minutes: Double, at now: Date) { phase = .plain; endsAt = now + minutes * 60 }
    private init(phase: Phase, endsAt: Date) { self.phase = phase; self.endsAt = endsAt }
    public static func pomodoro(at now: Date) -> Countdown { Countdown(phase: .work, endsAt: now + work) }

    public var isPaused: Bool { pausedLeft != nil }
    public func left(at now: Date) -> TimeInterval { max(0, pausedLeft ?? endsAt.timeIntervalSince(now)) }
    public mutating func toggle(at now: Date) {
        if let l = pausedLeft { endsAt = now + l; pausedLeft = nil } else { pausedLeft = left(at: now) }
    }
    /// What follows a finished phase: pomodoro alternates, a plain timer ends.
    public func next(at now: Date) -> Countdown? {
        switch phase {
        case .plain: return nil
        case .work: return Countdown(phase: .rest, endsAt: now + Self.rest)
        case .rest: return Countdown(phase: .work, endsAt: now + Self.work)
        }
    }
    public static func text(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}
