import Foundation

/// Choices made from the right-click menu, remembered between launches.
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var showLockScreen: Bool { didSet { defaults.set(showLockScreen, forKey: "showLockScreen") } }
    /// Lock screen: lyrics beside the big artwork.
    @Published var showLyrics: Bool { didSet { defaults.set(showLyrics, forKey: "showLyrics") } }
    /// Empty means "use my current location".
    @Published var city: String { didSet { defaults.set(city, forKey: "city") } }

    init() {
        defaults.register(defaults: ["showLockScreen": true])
        showLockScreen = defaults.bool(forKey: "showLockScreen")
        showLyrics = defaults.bool(forKey: "showLyrics")
        city = defaults.string(forKey: "city") ?? ""
    }
}
