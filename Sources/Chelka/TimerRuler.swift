import AppKit
import NotchCore
import SwiftUI

/// The minutes run under a fixed pointer. Dragging, two fingers, the wheel and a click all move the tape.
struct TimerRuler: View {
    @ObservedObject var model: NotchModel
    @State private var tape = 0.0            // the step under the pointer, between steps while moving
    @State private var pull = 0.0            // the same without limits, so that the ends give way like a spring
    @State private var from: Double?         // where the current drag began
    @State private var moved = Date.distantPast
    @State private var glow = 0.0
    @State private var settle: DispatchWorkItem?
    @FocusState private var typing: Bool
    static let gap = 9.0

    var body: some View {
        VStack(spacing: 6) {
            VStack(spacing: 2) {
                Tape(position: tape, glow: glow).frame(height: 48)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                                 .init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                Image(systemName: "arrowtriangle.up.fill").font(.system(size: 9)).foregroundStyle(.orange)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.rulerFrame = $0 }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { e in
                    settle?.cancel()
                    if from == nil { from = tape }
                    moved = Date()
                    if abs(e.translation.width) > 2 { move(to: from! - e.translation.width / Self.gap) }
                }
                .onEnded { e in
                    let start = from ?? tape
                    from = nil
                    let tapped = abs(e.translation.width) <= 2 && abs(e.translation.height) <= 2
                    // Held still before letting go: it stays where it was put.
                    let flight = Date().timeIntervalSince(moved) < 0.08 ? e.predictedEndTranslation.width - e.translation.width : 0
                    land(on: tapped ? start + (e.location.x - model.rulerFrame.width / 2) / Self.gap : tape - flight * 0.5 / Self.gap)
                })
            .onHover { model.overRuler = $0 }
            .accessibilityElement().accessibilityLabel("Время таймера").accessibilityValue(Countdown.text(model.timerMinutes * 60))
            .accessibilityAdjustableAction { land(on: tape + ($0 == .increment ? 5 : -5)) }
            HStack(spacing: 6) {
                Button("Начать") { model.endTimeEdit(commit: true); model.startTimer(model.timerMinutes) }.foregroundStyle(.orange)
                Spacer()
                time.font(.system(size: 28, weight: .light, design: .rounded)).monospacedDigit().foregroundStyle(.orange)
            }.frame(height: 34)
        }
        .onAppear {
            tape = TimerScale.position(minutes: model.timerMinutes)
            pull = tape
            model.rulerScroll = scroll
        }
        .onChange(of: model.timeDraft == nil) { _, done in
            guard done, from == nil else { return }
            pull = TimerScale.position(minutes: model.timerMinutes)
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { tape = pull }
        }
        .onDisappear { settle?.cancel(); model.rulerScroll = nil; model.overRuler = false }
    }

    @ViewBuilder private var time: some View {
        if model.timeDraft != nil {
            TextField("", text: Binding { model.timeDraft ?? "" } set: { if model.timeDraft != nil { model.timeDraft = $0 } })
                .textFieldStyle(.plain).multilineTextAlignment(.center).focused($typing)
                .onSubmit { model.endTimeEdit(commit: true) }
                .onExitCommand { model.endTimeEdit(commit: false) }
                .onAppear { DispatchQueue.main.async { typing = true } }
                .onChange(of: typing) { was, now in if was, !now { model.endTimeEdit(commit: true) } }
                .frame(width: 132, height: 34).overlay(RoundedRectangle(cornerRadius: 10).stroke(.orange))
                .accessibilityLabel("Время таймера")
        } else {
            Button { model.beginTimeEdit() } label: {
                Text(Countdown.text(model.timerMinutes * 60)).contentTransition(.numericText(value: model.timerMinutes))
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Нажмите, чтобы ввести время: 8, 8:30 или 1:20:00")
        }
    }

    private func move(to p: Double) {
        model.endTimeEdit(commit: false)
        pull = min(TimerScale.steps.upperBound + 12, max(TimerScale.steps.lowerBound - 12, p))
        tape = TimerScale.give(pull)
        pick()
        if glow < 1 { withAnimation(.easeOut(duration: 0.12)) { glow = 1 } }
    }
    private func pick() {
        let m = TimerScale.minutes(step: Int(tape.rounded()))
        guard m != model.timerMinutes else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(.snappy(duration: 0.15)) { model.timerMinutes = m }
    }
    /// Comes to rest exactly on a mark.
    private func land(on p: Double) {
        model.endTimeEdit(commit: false)
        let s = min(TimerScale.steps.upperBound, max(TimerScale.steps.lowerBound, p.rounded()))
        withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) { tape = s }
        pull = s
        withAnimation(.easeOut(duration: 0.6)) { glow = 0 }
        let m = TimerScale.minutes(step: Int(s))
        if m != model.timerMinutes {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            withAnimation(.snappy(duration: 0.25)) { model.timerMinutes = m }
        }
    }
    /// `smooth`: points from a trackpad, its own inertia included; otherwise one click of a wheel.
    private func scroll(_ delta: Double, _ smooth: Bool) {
        guard from == nil, delta != 0 else { return }
        settle?.cancel()
        if !smooth { land(on: tape.rounded() + (delta > 0 ? -1 : 1)); return }
        move(to: pull - delta / Self.gap)
        let w = DispatchWorkItem { MainActor.assumeIsolated { land(on: tape) } }
        settle = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }
}

/// Drawn in one piece: only the visible marks, at any point between steps.
private struct Tape: View, Animatable {
    var position: Double, glow: Double
    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(position, glow) }
        set { position = newValue.first; glow = newValue.second }
    }
    var body: some View {
        Canvas { c, size in
            let mid = size.width / 2, reach = Int(mid / TimerRuler.gap) + 3, near = Int(position.rounded())
            for s in max(0, near - reach)...min(Int(TimerScale.steps.upperBound), max(0, near + reach)) {
                let off = Double(s) - position, x = mid + off * TimerRuler.gap, passed = off < 0.5
                let light = glow * max(0, 1 - abs(off) / 2.5), label = TimerScale.label(step: s)
                let tall = label == nil ? 20.0 : 28.0
                var m = c
                if light > 0.01 { m.addFilter(.shadow(color: .orange.opacity(light), radius: 5 * light)) }
                m.fill(Path(roundedRect: CGRect(x: x - 1.5, y: size.height - tall, width: 3, height: tall), cornerRadius: 1.5),
                       with: .color(.orange.opacity(passed ? 1 : 0.35 + 0.65 * light)))
                if let label {
                    c.draw(Text(label).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.orange.opacity(passed ? 1 : 0.55)),
                           at: CGPoint(x: x, y: 8))
                }
            }
        }
    }
}
