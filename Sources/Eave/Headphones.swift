import Foundation

/// Asks macOS for the battery of headphones that have just connected.
enum HeadphonesBattery {
    private static let queue = DispatchQueue(label: "eave.headphones")

    /// Calls back on the main queue, and only if a level is found. The level can take a few
    /// seconds to appear after connecting, so it tries more than once.
    static func read(uid: String, name: String, attempts: Int = 3, done: @escaping (Int) -> Void) {
        queue.async {
            if let data = bluetoothList(),
               let percent = HeadphonesData.percent(from: data, uid: uid, name: name) {
                DispatchQueue.main.async { done(percent) }
            } else if attempts > 1 {
                queue.asyncAfter(deadline: .now() + 1) {
                    read(uid: uid, name: name, attempts: attempts - 1, done: done)
                }
            }
        }
    }

    private static func bluetoothList() -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json", "-timeout", "5"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }
}
