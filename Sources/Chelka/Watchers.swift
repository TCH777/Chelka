import AppKit
import EventKit
import IOKit.ps
import NotchCore

/// Upcoming calls from the calendar. Read only.
@MainActor
final class CalendarWatcher {
    private let store = EKEventStore()
    private var granted = false
    private var last = Date.distantPast
    private(set) var meetings: [Meeting] = []

    func start() {
        store.requestFullAccessToEvents { [weak self] ok, _ in
            Task { @MainActor in self?.granted = ok; self?.reload() }
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }
    func current(at now: Date, except hidden: Set<String>) -> Meeting? {
        if now.timeIntervalSince(last) > 60 { reload() }
        return Meeting.next(meetings.filter { !hidden.contains($0.id) }, at: now)
    }
    private func reload() {
        last = Date()
        guard granted else { return }
        let p = store.predicateForEvents(withStart: last - Meeting.showAfter, end: last + Meeting.showBefore + 120, calendars: nil)
        meetings = store.events(matching: p).filter { e in
            !e.isAllDay && e.status != .canceled &&
                !(e.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
        }.map { e in
            Meeting(id: "\(e.calendarItemIdentifier)-\(e.startDate.timeIntervalSince1970)", title: e.title ?? "Встреча",
                    start: e.startDate, end: e.endDate,
                    link: MeetingLink.find(in: [e.url?.absoluteString, e.location, e.notes]))
        }
    }
}

enum Battery {
    static func read() -> Power? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let c = d[kIOPSCurrentCapacityKey] as? Int, let m = d[kIOPSMaxCapacityKey] as? Int, m > 0 else { continue }
            return Power(percent: c * 100 / m, plugged: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                         charging: d[kIOPSIsChargingKey] as? Bool ?? false)
        }
        return nil
    }
}

enum HeadphonesReader {
    private static let queue = DispatchQueue(label: "local.chelka.headphones", qos: .utility)
    static func read(_ done: @escaping @MainActor @Sendable (Headphones?) -> Void) {
        queue.async {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return }
            let d = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let h = Headphones.parse(d)
            Task { @MainActor in done(h) }
        }
    }
}
