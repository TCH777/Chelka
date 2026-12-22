import AudioToolbox
import CoreAudio

/// Volume of the current output device; nil when the device has no volume control.
enum Volume {
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static var device: AudioObjectID? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let ok = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr
        return ok && id != 0 ? id : nil
    }
    static func get() -> Double? {
        guard let v = level() else { return nil }
        return muted == true ? 0 : v
    }
    /// Nil when this output cannot be muted.
    private static var muted: Bool? {
        guard let d = device else { return nil }
        var m = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        var on = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectHasProperty(d, &m) && AudioObjectGetPropertyData(d, &m, 0, nil, &size, &on) == noErr ? on == 1 : nil
    }
    static func toggleMute() -> Bool {
        guard let d = device, let was = muted else { return false }
        var m = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        var on = UInt32(was ? 0 : 1)
        return AudioObjectSetPropertyData(d, &m, 0, nil, UInt32(MemoryLayout<UInt32>.size), &on) == noErr
    }
    /// The set level, even while muted.
    static func level() -> Double? {
        guard let d = device else { return nil }
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(d, &a), AudioObjectIsPropertySettable(d, &a, &settable) == noErr, settable.boolValue else { return nil }
        var v = Float32(0), size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == noErr else { return nil }
        return Double(v)
    }
    static func set(_ x: Double) {
        guard let d = device else { return }
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        var v = Float32(min(1, max(0, x)))
        AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        var m = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        var off = UInt32(0)
        if v > 0, AudioObjectHasProperty(d, &m) { AudioObjectSetPropertyData(d, &m, 0, nil, UInt32(MemoryLayout<UInt32>.size), &off) }
    }
    /// Calls back on any volume, mute or output device change, whoever made it.
    @MainActor static func watch(_ change: @escaping @MainActor () -> Void) {
        let block: AudioObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { change() } }
        var watched: AudioObjectID?
        func follow() {
            for (sel, add) in [(watched, false), (device, true)] {
                guard let d = sel else { continue }
                for p in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                    var a = address(p, kAudioObjectPropertyScopeOutput)
                    guard AudioObjectHasProperty(d, &a) else { continue }
                    if add { AudioObjectAddPropertyListenerBlock(d, &a, .main, block) }
                    else { AudioObjectRemovePropertyListenerBlock(d, &a, .main, block) }
                }
            }
            watched = device
        }
        follow()
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { _, _ in
            MainActor.assumeIsolated { follow() }
        }
    }
}
