import CoreAudio
import Foundation

/// The speaker or headphones sound is playing through, and switching to the next one.
final class AudioOutputModel: ObservableObject {
    @Published var name = ""
    @Published var symbol = "speaker.wave.2.fill"

    /// Called with (name, uid, is wired) when headphones or a Bluetooth speaker connect.
    var onConnect: ((String, String, Bool) -> Void)?

    private struct Device {
        let id: AudioDeviceID
        let name: String
        let uid: String
        let transport: UInt32

        var isBluetooth: Bool {
            transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        }
        /// The Mac's headphone socket, which appears only while something is plugged in.
        var isWiredHeadphones: Bool { uid.contains("BuiltInHeadphone") }
    }

    private var connected: Set<String> = []
    private var disconnectedAt: [String: Date] = [:]

    func start() {
        refresh()
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) {
            [weak self] _, _ in self?.refresh()
        }

        connected = Set(Self.outputs().filter { $0.isBluetooth || $0.isWiredHeadphones }.map(\.uid))
        var devices = Self.address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devices, .main) {
            [weak self] _, _ in
            self?.checkConnections()
            // A new device can be listed a moment before it is ready to play sound.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.checkConnections() }
        }
    }

    private func checkConnections() {
        let devices = Self.outputs().filter { $0.isBluetooth || $0.isWiredHeadphones }
        let uids = Set(devices.map(\.uid))
        for uid in connected.subtracting(uids) { disconnectedAt[uid] = Date() }
        for device in devices where !connected.contains(device.uid) {
            // Bluetooth can drop out and return, for example when a call starts using the microphone.
            if let left = disconnectedAt[device.uid], Date().timeIntervalSince(left) < 10 { continue }
            onConnect?(device.name, device.uid, device.isWiredHeadphones)
        }
        connected = uids
    }

    func switchToNext() {
        let all = Self.outputs()
        guard all.count > 1 else { return }
        let index = all.firstIndex { $0.id == Self.current() } ?? -1
        var next = all[(index + 1) % all.count].id
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &next)
        refresh()
    }

    private func refresh() {
        let id = Self.current()
        guard let device = Self.outputs().first(where: { $0.id == id }) else { return }
        name = device.name
        switch device.transport {
        case kAudioDeviceTransportTypeBuiltIn: symbol = "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: symbol = "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: symbol = "display"
        case kAudioDeviceTransportTypeAirPlay: symbol = "airplayaudio"
        default: symbol = "hifispeaker.fill"
        }
    }

    // MARK: CoreAudio

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func current() -> AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var where_ = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &where_, 0, nil, &size, &id)
        return id
    }

    private static func outputs() -> [Device] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            // Only devices with output streams can play sound.
            var streams = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else { return nil }

            var transport: UInt32 = 0
            var transportSize = UInt32(MemoryLayout<UInt32>.size)
            var transportAddress = address(kAudioDevicePropertyTransportType)
            AudioObjectGetPropertyData(id, &transportAddress, 0, nil, &transportSize, &transport)

            guard let name = string(id, kAudioObjectPropertyName) else { return nil }
            return Device(id: id, name: name, uid: string(id, kAudioDevicePropertyDeviceUID) ?? "",
                          transport: transport)
        }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var where_ = address(selector)
        guard AudioObjectGetPropertyData(id, &where_, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
