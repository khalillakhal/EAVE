import Foundation

/// Reads headphone batteries from the list `system_profiler SPBluetoothDataType -json` prints.
enum HeadphonesData {
    /// Battery of the connected device with this address (or, failing that, this name).
    /// Earbuds report each side; the lower one is what matters.
    static func percent(from data: Data, uid: String, name: String) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        let devices = sections
            .flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }
            .flatMap { $0.compactMap { key, value in (value as? [String: Any]).map { (name: key, info: $0) } } }
        let address = hexDigits(uid.components(separatedBy: ":output").first ?? uid)
        let match = devices.first { hexDigits($0.info["device_address"] as? String ?? "-") == address }
            ?? devices.first { $0.name == name }
        guard let info = match?.info else { return nil }
        let sides = ["device_batteryLevelLeft", "device_batteryLevelRight"].compactMap { level(info[$0]) }
        return sides.min() ?? level(info["device_batteryLevelMain"]) ?? level(info["device_batteryLevel"])
    }

    static func symbol(name: String, isWired: Bool) -> String {
        let name = name.lowercased()
        if isWired { return "headphones" }
        if name.contains("airpods max") { return "airpodsmax" }
        if name.contains("airpods pro") { return "airpodspro" }
        if name.contains("airpods") { return "airpods" }
        let speaker = ["speaker", "soundbar", "boombox", "homepod"].contains { name.contains($0) }
        return speaker ? "hifispeaker.fill" : "headphones"
    }

    /// "85%" as 85. Zero means a side that isn't reporting.
    private static func level(_ value: Any?) -> Int? {
        guard let text = value as? String,
              let number = Int(text.filter(\.isNumber)), (1...100).contains(number) else { return nil }
        return number
    }

    /// Addresses are written with colons in one place and dashes in another.
    private static func hexDigits(_ text: String) -> String {
        text.lowercased().filter(\.isHexDigit)
    }
}
