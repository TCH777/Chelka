import AppKit
import NotchCore
import SwiftUI

struct Track: View {
    var value: Double, label: String
    var live = false                    // report while dragging, not only at the end
    var onDrag: (Double?) -> Void = { _ in }
    var commit: (Double) -> Void
    @State private var drag: Double?

    var body: some View {
        GeometryReader { g in
            let v = min(1, max(0, drag ?? value))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(.white).frame(width: g.size.width * v)
            }
            .frame(height: drag == nil ? 5 : 8).frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { e in
                    let x = min(1, max(0, e.location.x / max(1, g.size.width)))
                    drag = x; onDrag(x); if live { commit(x) }
                }
                .onEnded { _ in if let d = drag { commit(d) }; drag = nil; onDrag(nil) })
        }
        .frame(height: 20)
        .accessibilityElement().accessibilityLabel(label).accessibilityValue("\(Int(value * 100))%")
        .accessibilityAdjustableAction { commit(min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05)))) }
    }
}

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    var body: some View {
        ZStack {
            Color.white.opacity(0.14)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else { Image(systemName: "music.note").font(.system(size: size * 0.45)).foregroundStyle(.secondary) }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.18))
    }
}

struct PlayerView: View {
    @ObservedObject var model: NotchModel
    let info: PlayerInfo
    @State private var seeking: Double?

    var body: some View {
        let pos = seeking.map { $0 * (info.duration ?? 0) } ?? info.position(at: model.now)
        VStack(spacing: 4) {
            HStack(spacing: 12) {
                Artwork(image: model.artwork, size: 48)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title).font(.system(size: 13, weight: .medium)).lineLimit(info.artist.isEmpty ? 2 : 1).truncationMode(info.artist.isEmpty ? .middle : .tail).help(info.title)
                    if !info.artist.isEmpty { Text(info.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 8)
                button("backward.fill", 15, "Предыдущий трек") { model.player.send(.previous) }
                button(info.playing ? "pause.fill" : "play.fill", 20, info.playing ? "Пауза" : "Играть") {
                    model.player.send(.toggle)
                }
                button("forward.fill", 15, "Следующий трек") { model.player.send(.next) }
            }
            HStack(spacing: 10) {
                Text(Countdown.text(pos.rounded(.down)))
                if let length = info.duration {
                    Track(value: pos / length, label: "Позиция трека", onDrag: { seeking = $0 }) { model.seek($0 * length) }
                    Text(Countdown.text(length.rounded(.down)))
                } else {
                    Spacer()
                    Text("Прямой эфир")
                }
            }
            .frame(height: 20).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
        }
    }
    private func button(_ icon: String, _ size: CGFloat, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: size)).frame(width: 34, height: 34).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}
