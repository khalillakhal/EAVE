import AppKit
import Combine
import SwiftUI

/// macOS has no public way to draw on the lock screen. This uses the private SkyLight
/// framework to put windows in a space above it, the technique published in
/// https://github.com/Lakr233/SkyLightWindow (MIT). Every function is looked up at run
/// time, so if Apple removes one the lock screen feature turns itself off.
final class LockScreenSpace {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    private let connection: Int32
    private let space: Int32
    private let addWindows: AddWindows

    init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let main = dlsym(library, "SLSMainConnectionID"),
              let create = dlsym(library, "SLSSpaceCreate"),
              let setLevel = dlsym(library, "SLSSpaceSetAbsoluteLevel"),
              let show = dlsym(library, "SLSShowSpaces"),
              let add = dlsym(library, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return nil }
        connection = unsafeBitCast(main, to: MainConnection.self)()
        space = unsafeBitCast(create, to: SpaceCreate.self)(connection, 1, 0)
        addWindows = unsafeBitCast(add, to: AddWindows.self)
        // 400 is the level of notifications on the lock screen; the lock screen itself is 300.
        _ = unsafeBitCast(setLevel, to: SetLevel.self)(connection, space, 400)
        _ = unsafeBitCast(show, to: ShowSpaces.self)(connection, [space] as CFArray)
    }

    func add(_ window: NSWindow) {
        _ = addWindows(connection, space, [window.windowNumber] as CFArray, 7)
    }
}

/// Whether the album art fills the lock screen. Every lock starts with the small player,
/// so the password field is always there first.
final class LockScreenState: ObservableObject {
    @Published var bigArtwork = false
}

@MainActor
final class LockScreenController {
    private let settings: AppSettings
    private let media: MediaMonitor
    private let battery: BatteryMonitor
    private let weather: WeatherModel
    private let output: AudioOutputModel
    private let state = LockScreenState()
    private let lyrics = LyricsModel()
    private lazy var space = LockScreenSpace()
    private var panels: [NSPanel] = []
    private var layoutUpdates: AnyCancellable?

    init(settings: AppSettings, media: MediaMonitor, battery: BatteryMonitor,
         weather: WeatherModel, output: AudioOutputModel) {
        self.settings = settings
        self.media = media
        self.battery = battery
        self.weather = weather
        self.output = output
    }

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.show() }
        }
        center.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.hide() }
        }
    }

    private func show() {
        hide()
        guard settings.showLockScreen, let space, let screen = NSScreen.screens.first else { return }
        state.bigArtwork = false
        let full = screen.frame
        let backdrop = makePanel(full, level: 1,
                                 LockBackdrop(state: state, settings: settings, media: media, battery: battery,
                                              weather: weather, lyrics: lyrics))
        let player = makePanel(Self.playerFrame(big: false, lyrics: false, in: full), level: 2,
                               LockPlayer(state: state, settings: settings, media: media, output: output))
        panels = [backdrop, player]
        panels.forEach { space.add($0) }

        layoutUpdates = state.$bigArtwork.combineLatest(settings.$showLyrics, media.$track)
            .sink { [weak backdrop, weak player, lyrics] big, showLyrics, track in
                MainActor.assumeIsolated {
                    // Clicks go through to the lock screen unless the artwork is covering it.
                    backdrop?.ignoresMouseEvents = !(big && track != nil)
                    if big, showLyrics, let track { lyrics.load(track) }
                    let frame = Self.playerFrame(big: big, lyrics: showLyrics, in: full)
                    guard let player, player.frame != frame else { return }
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.35
                        context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                        player.animator().setFrame(frame, display: true)
                    }
                }
            }
    }

    private func hide() {
        layoutUpdates = nil
        panels.forEach { $0.close() }
        panels = []
    }

    /// Small: between the clock and the account picture. Big: under the artwork.
    private static func playerFrame(big: Bool, lyrics: Bool, in full: CGRect) -> CGRect {
        let size = CGSize(width: 310, height: big ? 116 : 156)
        let centre = full.maxY - full.height * (big ? 0.765 : 0.69)
        let middle = full.minX + full.width * (big ? LockBackdrop.artworkX(lyrics: lyrics) : 0.5)
        return CGRect(x: middle - size.width / 2, y: centre - size.height / 2,
                      width: size.width, height: size.height).integral
    }

    private func makePanel<V: View>(_ frame: CGRect, level: Int, _ view: V) -> NSPanel {
        let panel = IslandPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + level)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.canBecomeVisibleWithoutLogin = true
        panel.isReleasedWhenClosed = false
        let host = FirstMouseHostingView(rootView: view.preferredColorScheme(.dark))
        host.sizingOptions = []   // the window decides the size, not the view
        panel.contentView = host
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        return panel
    }
}

/// Small mode: weather, battery and humidity under the system clock.
/// Big mode: the album art over everything, with lyrics beside it if they are on.
/// Click it to get the login back.
struct LockBackdrop: View {
    @ObservedObject var state: LockScreenState
    @ObservedObject var settings: AppSettings
    @ObservedObject var media: MediaMonitor
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var weather: WeatherModel
    let lyrics: LyricsModel

    /// Centre of the artwork and player, as a share of the screen's width.
    static func artworkX(lyrics: Bool) -> CGFloat { lyrics ? 0.29 : 0.5 }

    private var isBig: Bool { state.bigArtwork && media.track != nil }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if isBig {
                    cover(media.artwork, size)
                        .id(media.artwork.map(ObjectIdentifier.init))   // cross-fades between tracks
                        .transition(.opacity)
                    if settings.showLyrics {
                        LyricsView(lyrics: lyrics, media: media, fontSize: size.height * 0.027)
                            .frame(width: size.width * 0.42, height: size.height * 0.58)
                            .position(x: size.width * 0.69, y: size.height * 0.57)
                            .transition(.opacity)
                    }
                    clock(size).transition(.opacity)
                } else {
                    infoRow
                        .position(x: size.width / 2, y: size.height * 0.28)
                        .transition(.opacity)
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.4), value: isBig)
        .animation(.easeInOut(duration: 0.4), value: settings.showLyrics)
        .animation(.easeInOut(duration: 0.4), value: media.artwork.map(ObjectIdentifier.init))
    }

    private func cover(_ artwork: NSImage?, _ size: CGSize) -> some View {
        let side = size.height * 0.43
        return ZStack {
            Color.black
                .overlay {
                    if let artwork {
                        Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                            .blur(radius: 45, opaque: true)
                    } else {
                        LinearGradient(colors: [.purple.opacity(0.5), .blue.opacity(0.4)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                }
                // Darker behind lyrics, so they read over bright artwork.
                .overlay(Color.black.opacity(settings.showLyrics ? 0.4 : 0.18))
                .clipped()
                // Blur once and keep the picture, instead of on every frame the lyrics move.
                .drawingGroup(opaque: true)
            ArtworkView(image: artwork, size: side, corner: 12)
                .shadow(color: .black.opacity(0.35), radius: 28, y: 12)
                .position(x: size.width * Self.artworkX(lyrics: settings.showLyrics), y: size.height * 0.47)
        }
        .contentShape(Rectangle())
        .onTapGesture { state.bigArtwork = false }
    }

    /// The artwork covers the system clock, so this takes its place.
    private func clock(_ size: CGSize) -> some View {
        TimelineView(.everyMinute) { context in
            ZStack {
                Text(context.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: size.height * 0.024, weight: .semibold))
                    .position(x: size.width / 2, y: size.height * 0.095)
                Text(context.date, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                    .font(.system(size: size.height * 0.125, weight: .semibold))
                    .monospacedDigit()
                    .position(x: size.width / 2, y: size.height * 0.17)
            }
        }
        .foregroundStyle(.white.opacity(0.8))
        .shadow(color: .black.opacity(0.2), radius: 8)
        .allowsHitTesting(false)
    }

    private var infoRow: some View {
        HStack(spacing: 16) {
            if let report = weather.report {
                item(weatherSymbol(report.code, isDay: report.isDay), "\(report.temperature)\u{00B0}")
            }
            if battery.hasBattery {
                item(battery.isPluggedIn ? "bolt.fill" : "battery.75", "\(battery.percent)%")
            }
            if let report = weather.report {
                item("humidity.fill", "\(report.humidity)%")
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(.white.opacity(0.9))
        .shadow(color: .black.opacity(0.35), radius: 4)
    }

    private func item(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(text)
        }
    }
}

/// The glass player. Click its artwork to fill the screen with it.
struct LockPlayer: View {
    @ObservedObject var state: LockScreenState
    @ObservedObject var settings: AppSettings
    @ObservedObject var media: MediaMonitor
    @ObservedObject var output: AudioOutputModel

    var body: some View {
        if let track = media.track {
            VStack(spacing: 10) {
                if state.bigArtwork {
                    title(track, .center)
                } else {
                    HStack(spacing: 12) {
                        Button { state.bigArtwork = true } label: {
                            ArtworkView(image: media.artwork, size: 52, corner: 9)
                        }
                        .buttonStyle(.plain)
                        title(track, .leading)
                        if media.isPlaying { EqualizerBars(tint: .white) }
                    }
                }
                ProgressScrubber(position: media.position, duration: track.duration, inline: true) {
                    media.seek(to: $0)
                }
                MediaControls(media: media, output: output,
                              lyricsOn: state.bigArtwork && settings.showLyrics) {
                    // From the small player this opens the big view with lyrics; there it switches them.
                    settings.showLyrics = !(state.bigArtwork && settings.showLyrics)
                    state.bigArtwork = true
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 3)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .liquidGlass(radius: 26)
        }
    }

    private func title(_ track: Track, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 1) {
            Text(track.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Text(track.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: side == .center ? .center : .leading)
    }
}
