import Foundation
import NotchCore

/// Listens for cloud session statuses. Does nothing until `Chelka cloud-setup` has made a topic.
@MainActor
final class CloudWatcher {
    static var topic: String? { UserDefaults.standard.string(forKey: "cloud.topic") }
    static func makeTopic() -> String {
        if let t = topic { return t }
        let t = "chelka-" + (0..<32).map { _ in String(UInt8.random(in: 0..<16), radix: 16) }.joined()
        UserDefaults.standard.set(t, forKey: "cloud.topic")
        return t
    }
    /// The script to paste into the cloud environment. The topic is its password.
    static func setupScript(_ name: String = "cloud-setup.template", _ ext: String = "sh") -> String? {
        guard let u = Bundle.main.url(forResource: name, withExtension: ext),
              let s = try? String(contentsOf: u, encoding: .utf8) else { return nil }
        return s.replacingOccurrences(of: "__TOPIC__", with: makeTopic())
    }

    private var task: Task<Void, Never>?
    func start(_ report: @escaping @MainActor (CloudMessage) -> Void) {
        guard task == nil, let topic = Self.topic else { return }
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 150   // the relay sends keepalives more often than this
        c.timeoutIntervalForResource = 86_400
        let session = URLSession(configuration: c)
        task = Task {
            var delay = 5.0
            while !Task.isCancelled {
                let since = UserDefaults.standard.string(forKey: "cloud.last") ?? "10m"
                var u = URLComponents(string: "https://ntfy.sh/\(topic)/json")!
                u.queryItems = [URLQueryItem(name: "since", value: since)]
                do {
                    let (bytes, r) = try await session.bytes(from: u.url!)
                    guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    for try await line in bytes.lines {
                        delay = 5
                        guard let m = CloudMessage.parse(line) else { continue }
                        UserDefaults.standard.set(m.id, forKey: "cloud.last")
                        report(m)
                    }
                } catch { NSLog("Chelka cloud: %@", error.localizedDescription) }
                try? await Task.sleep(for: .seconds(delay))
                delay = min(300, delay * 2)
            }
        }
    }
}
