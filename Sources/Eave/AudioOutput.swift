import CoreAudio
import Foundation

/// The speaker or headphones sound is playing through, and switching to the next one.
final class AudioOutputModel: ObservableObject {
    @Published var name = ""
    @Published var symbol = "speaker.wave.2.fill"

    private struct Device { let id: AudioDeviceID; let name: String; let transport: UInt32 }

    func start() {
        refresh()
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) {
            [weak self] _, _ in self?.refresh()
        }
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

            var name: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var nameAddress = address(kAudioObjectPropertyName)
            guard AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &nameSize, &name) == noErr,
                  let name else { return nil }
            return Device(id: id, name: name.takeRetainedValue() as String, transport: transport)
        }
    }
}
