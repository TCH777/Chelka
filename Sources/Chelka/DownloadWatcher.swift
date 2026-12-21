import Foundation
import NotchCore

/// Reads only file names in Downloads; never opens the files.
final class DownloadWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.chelka.downloads")
    private let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path
    private var source: DispatchSourceFileSystemObject?
    private var tracker: DownloadTracker?

    func start(_ report: @escaping @MainActor @Sendable ([TaskEvent]) -> Void) {
        queue.async { [self] in   // the system permission question blocks this queue, not the interface
            guard let names = list() else { NSLog("Chelka: no access to Downloads"); return }
            tracker = DownloadTracker(initial: names)
            let fd = open(dir, O_EVTONLY)
            guard fd >= 0 else { return }
            let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: queue)
            s.setEventHandler { [self] in
                guard let names = list(), let e = tracker?.update(names), !e.isEmpty else { return }
                Task { @MainActor in report(e) }
            }
            s.setCancelHandler { close(fd) }
            s.resume()
            source = s
        }
    }
    private func list() -> Set<String>? { (try? FileManager.default.contentsOfDirectory(atPath: dir)).map(Set.init) }
}
