import AppKit
import SwiftUI

enum Layout {
    /// The transparent window is fixed at this size; the island animates inside it.
    static let window = CGSize(width: 640, height: 280)
    static let expandedWidth: CGFloat = 300
    static let expandedBody: CGFloat = 140
    static let wing: CGFloat = 36   // narrow, to stay clear of menu-bar icons
    /// Space between the island and the timer bubble.
    static let bubbleGap: CGFloat = 6
}

enum IslandTab: Hashable, CaseIterable {
    case home, weather, shelf, timer, clips
}

final class IslandState: ObservableObject {
    @Published var expanded = false
    @Published var tab: IslandTab = .home
    @Published var dropTargeted = false
    @Published var notchSize = CGSize(width: 190, height: 32)
    @Published var hasNotch = false
    /// Briefly set after a scroll changes the volume; shown in the header.
    @Published var volumeFlash: Int?
    /// Set while the right-click menu is open, which keeps the island expanded.
    var menuOpen = false
    var openMenu: () -> Void = {}
    /// Keeps the island open for a moment after a page is picked from the menu.
    var holdUntil = Date.distantPast
}

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Let the panel sit over the menu bar instead of being pushed below it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class IslandController {
    let state = IslandState()
    let media = MediaMonitor()
    let battery = BatteryMonitor()
    let countdown = CountdownModel()
    let shelf = ShelfModel()
    let banners = BannerModel()
    let clipboard = ClipboardModel()
    let settings = AppSettings()
    let output = AudioOutputModel()
    private(set) lazy var weather = WeatherModel(settings: settings)
    private lazy var lockScreen = LockScreenController(
        settings: settings, media: media, battery: battery, weather: weather, output: output)

    private var swipeAccumulated: CGFloat = 0
    private var swipeDone = false

    private var scrollMonitor: Any?
    private var clickMonitor: Any?
    private var scrollAccumulated: CGFloat = 0
    private var lastVolumeStep = Date.distantPast
    private var volumeFlashToken = 0
    private let volumeQueue = DispatchQueue(label: "eave.volume")

    private var panel: IslandPanel?
    private var hoverTimer: Timer?
    private var lastInside = Date.distantPast
    private var screenFrame = CGRect.zero

    func start() {
        let panel = IslandPanel(
            contentRect: NSRect(origin: .zero, size: Layout.window),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false

        let root = IslandView(state: state, media: media, battery: battery,
                              countdown: countdown, shelf: shelf,
                              banners: banners, clipboard: clipboard,
                              weather: weather, output: output)
        let host = FirstMouseHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: Layout.window)
        panel.contentView = host
        self.panel = panel

        reposition()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reposition() }
            }

        media.onTrackChange = { [weak self] track in
            let text = track.artist.isEmpty ? track.title : "\(track.title)  \u{2013}  \(track.artist)"
            self?.banners.show(symbol: nil, text: text, seconds: 4)
        }
        battery.onAlert = { [weak self] symbol, text, tint in
            self?.banners.show(symbol: symbol, text: text, tint: tint, seconds: 5)
        }
        output.onConnect = { [weak self] name, uid, isWired in
            guard let banners = self?.banners else { return }
            let symbol = HeadphonesData.symbol(name: name, isWired: isWired)
            let id = banners.show(symbol: symbol, text: isWired ? "Headphones" : name, seconds: 7)
            if !isWired {
                HeadphonesBattery.read(uid: uid, name: name) { banners.setPercent($0, on: id) }
            }
        }

        media.start()
        battery.start()
        clipboard.start()
        output.start()
        weather.start()
        lockScreen.start()

        // Right-click (or Control-click) anywhere on the island for pages, settings and Quit.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            let wantsMenu = event.type == .rightMouseDown || event.modifierFlags.contains(.control)
            let window = event.window
            let used = MainActor.assumeIsolated { () -> Bool in
                guard let self, wantsMenu, let panel = self.panel, window === panel else { return false }
                self.state.openMenu()
                return true
            }
            return used ? nil : event
        }

        // Scroll up or down over the island for volume, swipe sideways to change page.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            let delta = event.scrollingDeltaY
            let precise = event.hasPreciseScrollingDeltas
            let sideways = event.scrollingDeltaX
            let began = event.phase == .began
            let coasting = !event.momentumPhase.isEmpty
            let consumed = MainActor.assumeIsolated {
                self.handleSwipe(deltaX: sideways, deltaY: delta, began: began,
                                 coasting: coasting, precise: precise)
                    || self.handleScroll(delta: delta, precise: precise)
            }
            return consumed ? nil : event
        }

        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func targetScreen() -> NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
    }

    private func reposition() {
        guard let screen = targetScreen(), let panel else { return }
        screenFrame = screen.frame

        let safeTop = screen.safeAreaInsets.top
        if safeTop > 0 {
            let left = screen.auxiliaryTopLeftArea?.width ?? 0
            let right = screen.auxiliaryTopRightArea?.width ?? 0
            var width = screen.frame.width - left - right
            if width < 80 || width > 400 { width = 190 }
            state.notchSize = CGSize(width: width, height: safeTop)
            state.hasNotch = true
        } else {
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            state.notchSize = CGSize(width: 180, height: max(24, min(menuBar, 40)))
            state.hasNotch = false
        }

        let origin = CGPoint(x: screen.frame.midX - Layout.window.width / 2,
                             y: screen.frame.maxY - Layout.window.height)
        panel.setFrame(NSRect(origin: origin, size: Layout.window), display: true)
    }

    /// Size of the island in its current state, matching what IslandView draws.
    private func islandSize(expanded: Bool) -> CGSize {
        if expanded {
            return CGSize(width: Layout.expandedWidth,
                          height: state.notchSize.height + Layout.expandedBody)
        }
        let activity = currentActivity(media: media, battery: battery, countdown: countdown)
        return collapsedSize(notch: state.notchSize, activity: activity, hasBanner: banners.banner != nil)
    }

    /// Turns a two-finger sideways swipe into one page change. Returns true when it was used.
    private func handleSwipe(deltaX: CGFloat, deltaY: CGFloat, began: Bool,
                             coasting: Bool, precise: Bool) -> Bool {
        if began {
            swipeAccumulated = 0
            swipeDone = false
        }
        // A shelf with more files than fit needs sideways scrolling for itself.
        guard state.expanded, precise, !(state.tab == .shelf && shelf.items.count > 2) else { return false }
        if swipeDone { return true }   // swallow the rest of this gesture
        guard !coasting, abs(deltaX) > abs(deltaY) else { return false }
        swipeAccumulated += deltaX
        guard abs(swipeAccumulated) > 40 else { return true }
        swipeDone = true
        let tabs = IslandTab.allCases
        let index = (tabs.firstIndex(of: state.tab) ?? 0) + (swipeAccumulated < 0 ? 1 : -1)
        if tabs.indices.contains(index) { state.tab = tabs[index] }
        return true
    }

    /// Returns true when the scroll was used for volume and should not reach the views.
    private func handleScroll(delta: CGFloat, precise: Bool) -> Bool {
        guard state.expanded, state.tab == .home || state.tab == .timer else { return false }
        scrollAccumulated += precise ? delta : delta * 10
        guard abs(scrollAccumulated) >= 10 else { return true }
        let up = scrollAccumulated > 0
        scrollAccumulated = 0
        guard Date().timeIntervalSince(lastVolumeStep) > 0.06 else { return true }
        lastVolumeStep = Date()

        let step = up ? 5 : -5
        let script = """
        set v to (output volume of (get volume settings)) + (\(step))
        if v > 100 then set v to 100
        if v < 0 then set v to 0
        set volume output volume v
        return v
        """
        volumeQueue.async { [weak self] in
            let output = MediaMonitor.runAppleScript(script)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let output, let value = Int(output) else { return }
                    self.flashVolume(value)
                }
            }
        }
        return true
    }

    private func flashVolume(_ value: Int) {
        state.volumeFlash = value
        volumeFlashToken += 1
        let token = volumeFlashToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.volumeFlashToken == token else { return }
                self.state.volumeFlash = nil
            }
        }
    }

    private func tick() {
        guard let panel, screenFrame != .zero else { return }
        let mouse = NSEvent.mouseLocation
        let size = islandSize(expanded: state.expanded)
        let pad: CGFloat = state.expanded ? 10 : 0
        let rect = CGRect(x: screenFrame.midX - size.width / 2 - pad,
                          y: screenFrame.maxY - size.height - pad,
                          width: size.width + pad * 2,
                          height: size.height + pad + 4)
        let inside = rect.contains(mouse)

        // Pointing at the timer bubble opens the timer page.
        if !state.expanded, banners.banner == nil, showsTimerBubble(media: media, countdown: countdown) {
            let side = state.notchSize.height
            let bubble = CGRect(x: rect.maxX + Layout.bubbleGap, y: screenFrame.maxY - side,
                                width: side, height: side + 4)
            if bubble.contains(mouse) {
                state.tab = .timer
                state.expanded = true
                lastInside = Date()
                panel.ignoresMouseEvents = false
                return
            }
        }

        if inside || state.dropTargeted || state.menuOpen || Date() < state.holdUntil {
            lastInside = Date()
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            if !state.expanded { state.expanded = true }
        } else if state.expanded {
            if Date().timeIntervalSince(lastInside) > 0.3 {
                state.expanded = false
                // Open on the music next time, or on the timer if that is all there is.
                let timing = countdown.isRunning || countdown.justFinished
                state.tab = media.track == nil && timing ? .timer : .home
                panel.ignoresMouseEvents = true
            }
        } else if !panel.ignoresMouseEvents {
            panel.ignoresMouseEvents = true
        }
    }
}
