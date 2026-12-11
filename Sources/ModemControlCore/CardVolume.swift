import Foundation
import CoreAudio

/// The macOS input and output volume of a sound card (what System Settings > Sound shows, 0 to 1).
public enum CardVolume {
    public static func get(device name: String, input: Bool) -> Double? {
        guard let id = AudioDevices.id(named: name) else { return nil }
        let values = elements(id, input: input).compactMap { read(id, input: input, element: $0) }
        return values.isEmpty ? nil : Double(values.reduce(0, +)) / Double(values.count)
    }

    /// Returns false when the card has no adjustable volume (many USB codecs only expose a fixed level).
    @discardableResult
    public static func set(_ value: Double, device name: String, input: Bool) -> Bool {
        guard let id = AudioDevices.id(named: name) else { return false }
        var ok = false
        for el in elements(id, input: input) {
            var addr = address(input: input, element: el)
            var settable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(id, &addr, &settable) == noErr, settable.boolValue else { continue }
            var v = Float32(min(1, max(0, value)))
            if AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr { ok = true }
        }
        return ok
    }

    /// The master control if there is one, otherwise the individual channels.
    private static func elements(_ id: AudioObjectID, input: Bool) -> [UInt32] {
        var master = address(input: input, element: 0)
        if AudioObjectHasProperty(id, &master) { return [0] }
        return [1, 2].filter { var a = address(input: input, element: $0); return AudioObjectHasProperty(id, &a) }
    }

    private static func address(input: Bool, element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                   mScope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
                                   mElement: element)
    }

    private static func read(_ id: AudioObjectID, input: Bool, element: UInt32) -> Float32? {
        var addr = address(input: input, element: element)
        var v: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }
}
