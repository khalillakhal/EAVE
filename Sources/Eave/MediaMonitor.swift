import AppKit
import SwiftUI

/// Reads now-playing info from Spotify and Apple Music through AppleScript.
/// (macOS no longer lets third-party apps read the system-wide now-playing
/// info, so browsers and other players are not covered.)
enum Player: CaseIterable {
    case spotify, music

    var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .music: return "com.apple.Music"
        }
    }

    var appName: String {
        switch self {
        case .spotify: return "Spotify"
        case .music: return "Music"
        }
    }

    /// Spotify reports duration in milliseconds, Music in seconds.
    var durationDivisor: Double { self == .spotify ? 1000 : 1 }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }
}

struct Track: Equatable {
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var artworkURL: String
}

enum MediaCommand {
    case playPause, next, previous
}

final class MediaMonitor: ObservableObject {
    @Published var track: Track?
    @Published var isPlaying = false
    @Published var position: Double = 0
    @Published var artwork: NSImage?
    @Published var player: Player?
    /// Whether the track is a favourite. Nil when the player can't tell us
    /// (Spotify has no command for it), which hides the heart.
    @Published var liked: Bool?
    /// Average colour of the artwork, used for the island's glow.
    @Published var accent: Color = .white
    /// Called on the main thread when a different track starts.
    var onTrackChange: ((Track) -> Void)?

    private let queue = DispatchQueue(label: "eave.media")
    private var timer: Timer?
    private let commandQueue = DispatchQueue(label: "eave.media.commands", qos: .userInitiated)
    // Main thread only, like everything below.
    private var busy = false
    /// Commands sent to the player that haven't finished, and a count that changes when one starts or
    /// ends. A poll that overlaps a command saw the old state, so its answer is thrown away.
    private var pendingCommands = 0
    private var commandCount = 0
    /// The player can report its old state for a moment after a command.
    private var settleUntil = Date.distantPast
    /// Whether the last command was a jump within the song.
    private var justSought = false
    /// The last position the player reported and when, to work out where the song is between polls.
    private var reported: (position: Double, date: Date) = (0, .distantPast)

    func livePosition(at date: Date) -> Double {
        isPlaying ? reported.position + max(0, date.timeIntervalSince(reported.date)) : reported.position
    }

    func start() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.schedulePoll() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        schedulePoll()
    }

    func send(_ command: MediaCommand) {
        guard let player else { return }
        justSought = false
        let verb: String
        switch command {
        case .playPause:
            // Show the change at once, and ask for that exact state rather than a toggle.
            let now = Date()
            reported = (livePosition(at: now), now)
            position = reported.position
            isPlaying.toggle()
            verb = isPlaying ? "play" : "pause"
        case .next: verb = "next track"
        case .previous: verb = "previous track"
        }
        run("tell application \"\(player.appName)\" to \(verb)")
    }

    /// Runs a command away from the polling queue, so a poll under way can't hold it up.
    private func run(_ script: String) {
        pendingCommands += 1
        commandCount += 1
        commandQueue.async { [weak self] in
            _ = Self.runAppleScript(script)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingCommands -= 1
                self.commandCount += 1
                self.settleUntil = Date().addingTimeInterval(1)
                self.schedulePoll()
            }
        }
    }

    /// Brings the app that is playing (Spotify or Music) to the front.
    func openPlayer() {
        let bundleID = (player ?? .spotify).bundleID
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        position = seconds
        reported = (seconds, Date())
        justSought = true
        let value = String(format: "%.0f", seconds)
        run("tell application \"\(player.appName)\" to set player position to \(value)")
    }

    // MARK: Favourites (Music only)

    func toggleLike() {
        guard player == .music, let current = liked, let expected = track else { return }
        liked = !current
        queue.async { [weak self] in
            for property in Self.likeProperties {
                let script = "tell application \"Music\" to set \(property) of current track to \(!current)"
                if Self.runAppleScript(script) != nil { return }
            }
            // Neither worked, so put the heart back.
            DispatchQueue.main.async {
                guard let self, self.track == expected else { return }
                self.liked = current
            }
        }
    }

    /// Newer versions of Music say "favorited", older ones "loved".
    private static let likeProperties = ["favorited", "loved"]

    private func loadLiked(for snap: Snapshot) {
        liked = nil
        guard snap.player == .music else { return }
        let expected = snap.track
        queue.async { [weak self] in
            var value: Bool?
            for property in Self.likeProperties {
                let out = Self.runAppleScript("tell application \"Music\" to get \(property) of current track")
                if out == "true" || out == "false" { value = out == "true"; break }
            }
            DispatchQueue.main.async {
                guard let self, self.track == expected else { return }
                self.liked = value
            }
        }
    }

    // MARK: Polling

    private func schedulePoll() {
        guard !busy else { return }
        busy = true
        let count = commandCount
        queue.async { [weak self] in
            let result = Self.poll()
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if self.pendingCommands > 0 { return }   // the command polls when it is done
                if self.commandCount != count { return self.schedulePoll() }
                self.apply(result)
            }
        }
    }

    private struct Snapshot {
        var player: Player
        var track: Track
        var position: Double
        var isPlaying: Bool
    }

    private static func poll() -> Snapshot? {
        var best: Snapshot?
        for player in Player.allCases where player.isRunning {
            guard let snap = fetch(player) else { continue }
            if snap.isPlaying { return snap }
            if best == nil { best = snap }
        }
        return best
    }

    private static func fetch(_ player: Player) -> Snapshot? {
        let art = player == .spotify ? "(artwork url of t)" : "\"\""
        let script = """
        tell application "\(player.appName)"
            if player state is stopped then return "stopped"
            set t to current track
            return (name of t) & "||" & (artist of t) & "||" & (album of t) & "||" & (duration of t) & "||" & (player position) & "||" & (player state as string) & "||" & \(art)
        end tell
        """
        guard let out = runAppleScript(script), out != "stopped" else { return nil }
        let parts = out.components(separatedBy: "||")
        guard parts.count >= 7 else { return nil }
        let track = Track(title: parts[0],
                          artist: parts[1],
                          album: parts[2],
                          duration: number(parts[3]) / player.durationDivisor,
                          artworkURL: parts[6])
        return Snapshot(player: player, track: track,
                        position: number(parts[4]),
                        isPlaying: parts[5].lowercased().contains("playing"))
    }

    /// AppleScript formats numbers with the system locale, so "123,5" is possible.
    private static func number(_ text: String) -> Double {
        Double(text.replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)) ?? 0
    }

    private func apply(_ snap: Snapshot?) {
        guard let snap else {
            if track != nil { track = nil }
            if isPlaying { isPlaying = false }
            if artwork != nil { artwork = nil }
            if player != nil { player = nil }
            return
        }
        if Date() < settleUntil, snap.track == track, snap.isPlaying != isPlaying
            || (justSought && abs(snap.position - livePosition(at: Date())) > 2) { return }
        let changed = snap.track != track || snap.player != player
        let newTrack = snap.track != track && !snap.track.title.isEmpty
        if player != snap.player { player = snap.player }
        if track != snap.track { track = snap.track }
        if isPlaying != snap.isPlaying { isPlaying = snap.isPlaying }
        reported = (snap.position, Date())
        if abs(position - snap.position) > 0.4 { position = snap.position }
        if changed {
            loadArtwork(for: snap)
            loadLiked(for: snap)
        }
        if newTrack { onTrackChange?(snap.track) }
    }

    // MARK: Artwork

    private func loadArtwork(for snap: Snapshot) {
        // The old artwork stays until the new one is ready, so nothing flashes on a skip.
        let expected = snap.track
        let done: (NSImage?) -> Void = { [weak self] image in
            DispatchQueue.main.async {
                guard let self, self.track == expected else { return }
                self.artwork = image
                self.accent = image.flatMap(Self.accentColor(of:)) ?? .white
            }
        }
        switch snap.player {
        case .spotify:
            guard let url = URL(string: snap.track.artworkURL), url.scheme?.hasPrefix("http") == true else {
                done(nil)
                return
            }
            URLSession.shared.dataTask(with: url) { data, _, _ in
                done(data.flatMap { NSImage(data: $0) })
            }.resume()
        case .music:
            queue.async {
                let path = NSTemporaryDirectory() + "eave-artwork"
                let script = """
                tell application "Music" to set d to raw data of artwork 1 of current track
                set f to open for access POSIX file "\(path)" with write permission
                set eof of f to 0
                write d to f
                close access f
                return "ok"
                """
                guard Self.runAppleScript(script) == "ok",
                      let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                    done(nil)
                    return
                }
                done(NSImage(data: data))
            }
        }
    }

    /// Average colour of an image, brightened so it reads against black.
    private static func accentColor(of image: NSImage) -> Color? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32),
            let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .medium
        image.draw(in: NSRect(x: 0, y: 0, width: 1, height: 1),
                   from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let color = rep.colorAt(x: 0, y: 0) else { return nil }
        let r = Double(color.redComponent), g = Double(color.greenComponent), b = Double(color.blueComponent)
        let peak = max(r, max(g, b))
        guard peak > 0.01 else { return nil }
        let boost = 0.92 / peak
        return Color(red: min(1, r * boost), green: min(1, g * boost), blue: min(1, b * boost))
    }

    // MARK: AppleScript

    static func runAppleScript(_ source: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
