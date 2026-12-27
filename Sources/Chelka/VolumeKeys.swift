import AppKit
import NotchCore

/// Handles the volume and brightness keys itself, so that macOS does not show its own panel next to the notch.
/// The tap receives only the "system" keys (volume, brightness, playback), never what is typed; playback keys pass on untouched.
@MainActor
final class VolumeKeys {
    static let shared = VolumeKeys()
    private var tap: CFMachPort?
    private var waiting: Timer?
    private var taken: Set<Int> = []
    var onPress: (NotchModel.Level) -> Void = { _ in }
    static var allowed: Bool { AXIsProcessTrusted() }

    /// Works as soon as the person allows it in System Settings, without a restart.
    func start() {
        guard tap == nil else { return }
        if Self.allowed, listen() { waiting?.invalidate(); waiting = nil; return }
        guard waiting == nil else { return }
        waiting = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in MainActor.assumeIsolated { VolumeKeys.shared.start() } }
        waiting?.tolerance = 1
    }
    static func ask() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

    private func listen() -> Bool {
        let systemKeys = CGEventMask(1) << 14   // NX_SYSDEFINED
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: systemKeys,
                                        callback: { _, type, event, _ in
            nonisolated(unsafe) let e = event
            return MainActor.assumeIsolated { VolumeKeys.shared.filter(type, e) } ? nil : Unmanaged.passUnretained(event)
        }, userInfo: nil) else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        tap = t
        return true
    }
    /// True when the event is ours and must go no further.
    private func filter(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap, Self.allowed { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type.rawValue == 14, let e = NSEvent(cgEvent: event), e.subtype.rawValue == 8, let k = VolumeKey.parse(e.data1) else { return false }
        if !k.down { return taken.remove(k.key.rawValue) != nil }
        let option = e.modifierFlags.contains(.option), shift = e.modifierFlags.contains(.shift)
        // Option alone opens the Sound or Displays settings, Control moves brightness to another screen: leave those to macOS.
        if k.key.isBrightness, e.modifierFlags.contains(.control) || Brightness.elsewhere { return false }
        guard !(option && !shift), press(k.key, fine: option && shift) else { return false }
        taken.insert(k.key.rawValue)
        return true
    }
    /// False when this output has no volume of its own, or the screen no brightness.
    @discardableResult func press(_ key: VolumeKey, fine: Bool) -> Bool {
        if key.isBrightness {
            guard let b = Brightness.get(), Brightness.set(key.next(from: b, fine: fine)) else { return false }
            onPress(.brightness)
            return true
        }
        guard let level = Volume.level() else { return false }
        if key == .mute {
            guard Volume.toggleMute() else { return false }
        } else {
            Volume.set(key.next(from: level, fine: fine))
        }
        onPress(.volume)
        return true
    }
}
