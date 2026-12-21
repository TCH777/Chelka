import AVFoundation
import SwiftUI

/// Camera preview only: nothing is recorded or saved.
@MainActor
final class Mirror: ObservableObject {
    enum State { case off, asking, on, denied, missing }
    @Published private(set) var state = State.off
    private(set) var session: AVCaptureSession?
    private let queue = DispatchQueue(label: "local.chelka.camera")

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: run()
        case .notDetermined:
            state = .asking
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                Task { @MainActor in
                    guard let self, self.state == .asking else { return }
                    if ok { self.run() } else { self.state = .denied }
                }
            }
        default: state = .denied
        }
    }
    private func run() {
        guard let cam = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: cam) else {
            state = .missing
            return
        }
        let s = AVCaptureSession()
        guard s.canAddInput(input) else { state = .missing; return }
        s.addInput(input)
        session = s
        state = .on
        nonisolated(unsafe) let u = s
        queue.async { u.startRunning() }
    }
    func stop() {
        state = .off
        guard let s = session else { return }
        session = nil
        nonisolated(unsafe) let u = s
        queue.async { u.stopRunning() }
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        let l = AVCaptureVideoPreviewLayer(session: session)
        l.videoGravity = .resizeAspectFill
        if let c = l.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true
        }
        v.layer = l
        v.wantsLayer = true
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}

struct MirrorView: View {
    @ObservedObject var mirror: Mirror
    var body: some View {
        ZStack {
            Color.white.opacity(0.1)
            switch mirror.state {
            case .on: if let s = mirror.session { CameraPreview(session: s) }
            case .asking: Text("Разрешите доступ к камере")
            case .missing: Text("Камера не найдена")
            case .denied:
                VStack(spacing: 8) {
                    Text("Нет доступа к камере")
                    Button("Открыть настройки") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                    }
                }
            case .off: EmptyView()
            }
        }
        .font(.system(size: 13)).clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
