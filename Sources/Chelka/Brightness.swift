import AppKit
import CoreGraphics

/// Brightness of the built-in screen, through the same private framework macOS uses; there is no public one.
@MainActor
enum Brightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias Can = @convention(c) (CGDirectDisplayID) -> Bool
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static func load<T>(_ name: String, _: T.Type) -> T? { lib.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: T.self) } }
    private static let read = load("DisplayServicesGetBrightness", Get.self)
    private static let write = load("DisplayServicesSetBrightness", Set.self)
    private static let can = load("DisplayServicesCanChangeBrightness", Can.self)
    /// The slider and typing stop here: at zero the screen goes dark. The keys go to zero, as in macOS.
    static let floor = 0.02

    private static var builtIn: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return nil }
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 }
    }
    /// The cursor is on another screen with a brightness of its own: its keys belong to macOS.
    static var elsewhere: Bool {
        var id = CGDirectDisplayID(0), n: UInt32 = 0
        guard let at = CGEvent(source: nil)?.location, CGGetDisplaysWithPoint(at, 1, &id, &n) == .success, n > 0 else { return false }
        return CGDisplayIsBuiltin(id) == 0 && can?(id) == true
    }
    /// Nil with the lid closed or when macOS does not say.
    static func get() -> Double? {
        guard let d = builtIn, let read else { return nil }
        var v = Float(0)
        return read(d, &v) == 0 ? min(1, max(0, Double(v))) : nil
    }
    @discardableResult static func set(_ x: Double) -> Bool {
        guard let d = builtIn, let write else { return false }
        return write(d, Float(min(1, max(0, x)))) == 0
    }
}
