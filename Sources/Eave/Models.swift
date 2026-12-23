import AppKit
import IOKit.ps
import SwiftUI

// MARK: - Activity shown in the collapsed island

enum Activity {
    case none, timer, media, charging
}

func currentActivity(media: MediaMonitor, battery: BatteryMonitor, countdown: CountdownModel) -> Activity {
    // With music playing, the timer moves into its own bubble (see showsTimerBubble).
    if media.track != nil && media.isPlaying { return .media }
    if countdown.isRunning || countdown.justFinished { return .timer }
    if battery.showChargingActivity { return .charging }
    return .none
}

/// True when a timer is active but music already occupies the island's wings.
func showsTimerBubble(media: MediaMonitor, countdown: CountdownModel) -> Bool {
    (countdown.isRunning || countdown.justFinished) && media.track != nil && media.isPlaying
}

/// Size of the collapsed island. Shared by the view and the hover detection.
func collapsedSize(notch: CGSize, activity: Activity, hasBanner: Bool) -> CGSize {
    if hasBanner {
        return CGSize(width: max(notch.width + Layout.wing * 2, 300), height: notch.height + 30)
    }
    let extra = activity == .none ? 0 : Layout.wing * 2
    return CGSize(width: notch.width + extra, height: notch.height)
}

// MARK: - Banners (track changes, battery alerts)

struct Banner: Equatable {
    let id = UUID()
    /// SF Symbol name; nil means "show the current artwork".
    var symbol: String?
    var text: String
    var tint: Color
    /// Battery of headphones that just connected, shown to the right of the notch.
    var percent: Int?
}

final class BannerModel: ObservableObject {
    @Published var banner: Banner?
    /// Incremented whenever the island should give a quick squish.
    @Published var pulse = 0

    @discardableResult
    func show(symbol: String?, text: String, tint: Color = .white, seconds: Double = 4) -> UUID {
        let new = Banner(symbol: symbol, text: text, tint: tint)
        banner = new
        pulse += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.banner?.id == new.id else { return }
            self.banner = nil
        }
        return new.id
    }

    /// Adds a battery level to a banner, if it is still the one showing.
    func setPercent(_ percent: Int, on id: UUID) {
        guard banner?.id == id else { return }
        banner?.percent = percent
    }

    func bump() {
        pulse += 1
    }
}

func clockString(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

// MARK: - Battery

final class BatteryMonitor: ObservableObject {
    @Published var hasBattery = false
    @Published var percent = 100
    @Published var isCharging = false
    @Published var isPluggedIn = false
    @Published var showChargingActivity = false

    /// Called with (symbol, text, tint) when power state changes or the battery gets low.
    var onAlert: ((String, String, Color) -> Void)?

    private var timer: Timer?
    private var activityUntil = Date.distantPast
    private var firstRead = true
    private var previousPercent = 100

    func start() {
        refresh()
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func refresh() {
        var found = false
        var newPercent = percent
        var charging = false
        var plugged = false

        let snapshot = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(snapshot).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any] else { continue }
            guard (info[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            found = true
            let current = info[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maximum = info[kIOPSMaxCapacityKey] as? Int ?? 100
            newPercent = maximum > 0 ? Int((Double(current) / Double(maximum) * 100).rounded()) : current
            charging = info[kIOPSIsChargingKey] as? Bool ?? false
            plugged = (info[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        }

        if !firstRead && found {
            if plugged && !isPluggedIn {
                onAlert?("bolt.fill", "Charging  \(newPercent)%", .green)
            } else if !plugged && isPluggedIn {
                onAlert?("battery.75", "On battery  \(newPercent)%", .white)
            } else if !plugged && newPercent <= 20 && previousPercent > 20 {
                onAlert?("battery.25", "Low battery  \(newPercent)%", .red)
            }
        }
        firstRead = false
        if found { previousPercent = newPercent }

        let show = Date() < activityUntil && plugged
        if hasBattery != found { hasBattery = found }
        if percent != newPercent { percent = newPercent }
        if isCharging != charging { isCharging = charging }
        if isPluggedIn != plugged { isPluggedIn = plugged }
        if showChargingActivity != show { showChargingActivity = show }
    }
}

// MARK: - Countdown timer

final class CountdownModel: ObservableObject {
    @Published var remaining: Double = 0
    @Published var isRunning = false
    @Published var justFinished = false
    /// Length the timer was started with, for the progress ring.
    private(set) var total: Double = 1

    private var endDate: Date?
    private var timer: Timer?

    func start(minutes: Double) {
        endDate = Date().addingTimeInterval(minutes * 60)
        remaining = minutes * 60
        total = minutes * 60
        isRunning = true
        justFinished = false
        timer?.invalidate()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        endDate = nil
        isRunning = false
        justFinished = false
        remaining = 0
    }

    private func tick() {
        guard let endDate else { return }
        let left = endDate.timeIntervalSinceNow
        if left <= 0 {
            timer?.invalidate()
            timer = nil
            self.endDate = nil
            remaining = 0
            isRunning = false
            justFinished = true
            NSSound(named: "Glass")?.play()
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, !self.isRunning else { return }
                self.justFinished = false
            }
        } else if Int(left) != Int(remaining) || remaining == 0 {
            remaining = left
        }
    }
}

// MARK: - File shelf

struct ShelfItem: Identifiable, Equatable {
    let id = UUID()
    let url: URL
}

final class ShelfModel: ObservableObject {
    @Published var items: [ShelfItem] = []

    func add(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            accepted = true
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url, url.isFileURL else { return }
                DispatchQueue.main.async {
                    guard let self, !self.items.contains(where: { $0.url == url }) else { return }
                    self.items.append(ShelfItem(url: url))
                }
            }
        }
        return accepted
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
    }

    func clear() {
        items.removeAll()
    }
}

// MARK: - Clipboard history (in memory only, cleared when the app quits)

final class ClipboardModel: ObservableObject {
    @Published var clips: [String] = []

    private var changeCount = NSPasteboard.general.changeCount
    private var timer: Timer?

    func start() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func check() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != changeCount else { return }
        changeCount = pasteboard.changeCount
        guard let text = pasteboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        clips.removeAll { $0 == text }
        clips.insert(text, at: 0)
        if clips.count > 12 { clips.removeLast(clips.count - 12) }
    }

    func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        changeCount = pasteboard.changeCount
        clips.removeAll { $0 == text }
        clips.insert(text, at: 0)
    }

    func clear() {
        clips.removeAll()
    }
}
