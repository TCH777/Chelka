import AppKit
import NotchCore

/// Runs the helper that reads the system's "Now Playing". See Sources/NowPlaying.
@MainActor
final class PlayerController {
    enum Command: Int { case toggle = 2, next = 4, previous = 5 }
    private var process: Process?
    private var input: FileHandle?
    private var failures = 0
    private var track: PlayerInfo?
    private var image: (key: String, picture: NSImage)?
    private let names = PageNames()
    private var retry: Timer?
    var onChange: (PlayerInfo?, NSImage?) -> Void = { _, _ in }

    func start() {
        guard let script = Bundle.main.url(forResource: "nowplaying", withExtension: "pl"),
              let lib = Bundle.main.privateFrameworksURL?.appendingPathComponent("nowplaying.dylib") else { return }
        let p = Process(), out = Pipe(), inp = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script.path, lib.path]
        p.standardOutput = out
        p.standardInput = inp
        let buffer = LineBuffer()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            let messages = buffer.add(d).compactMap { PlayerMessage.parse($0, now: Date()) }
            if !messages.isEmpty { Task { @MainActor in messages.forEach { self?.handle($0) } } }
        }
        p.terminationHandler = { [weak self] p in
            NSLog("Chelka player helper ended, status %d", p.terminationStatus)
            Task { @MainActor in self?.ended() }
        }
        do { try p.run() } catch { NSLog("Chelka player helper: %@", error.localizedDescription); return }
        process = p
        input = inp.fileHandleForWriting
    }

    private func ended() {
        process = nil
        input = nil
        handle(.nothing)
        failures += 1
        guard failures <= 5 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.start() }
    }

    private func handle(_ m: PlayerMessage) {
        switch m {
        case .nothing: track = nil
        case .track(let t): track = t
        case .image(let k, let d): image = NSImage(data: d).map { (k, $0) }; return   // its track line follows
        }
        show()
    }
    private func show() {
        var track = track
        retry?.invalidate()
        if let t = track {
            if let n = names.name(for: t) { track?.title = n }
            else if let a = t.app, PageTitle.browsers.contains(a), PageTitle.isAddress(t.title) {   // no window with a title yet
                retry = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.show() } }
            }
        }
        onChange(track, track?.art == image?.key ? image?.picture : nil)
    }

    func send(_ c: Command) { write("cmd \(c.rawValue)\n") }
    func seek(_ s: Double) { write(String(format: "seek %.2f\n", s)) }
    private func write(_ s: String) { try? input?.write(contentsOf: Data(s.utf8)) }
}

/// Used only from the pipe's own serial callback.
final class LineBuffer: @unchecked Sendable {
    private var data = Data()
    func add(_ d: Data) -> [Data] {
        data.append(d)
        var lines = data.split(separator: 10, omittingEmptySubsequences: false).map { Data($0) }
        data = lines.removeLast()
        return lines
    }
}
