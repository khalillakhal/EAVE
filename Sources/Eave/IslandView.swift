import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct IslandView: View {
    @ObservedObject var state: IslandState
    @ObservedObject var media: MediaMonitor
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var countdown: CountdownModel
    @ObservedObject var shelf: ShelfModel
    @ObservedObject var banners: BannerModel
    @ObservedObject var clipboard: ClipboardModel
    @ObservedObject var weather: WeatherModel
    @ObservedObject var output: AudioOutputModel

    @State private var pulseScale: CGFloat = 1

    private var isPlaying: Bool { media.track != nil && media.isPlaying }

    private var cornerRadius: CGFloat {
        if state.expanded { return 28 }
        return banners.banner != nil ? 18 : 11
    }

    private var activity: Activity {
        currentActivity(media: media, battery: battery, countdown: countdown)
    }

    private var islandSize: CGSize {
        if state.expanded {
            return CGSize(width: Layout.expandedWidth,
                          height: state.notchSize.height + Layout.expandedBody)
        }
        return collapsedSize(notch: state.notchSize, activity: activity, hasBanner: banners.banner != nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if state.expanded {
                    expandedContent.transition(.opacity)
                } else {
                    collapsedContent.transition(.opacity)
                }
            }
            .frame(width: islandSize.width, height: islandSize.height)
            .clipShape(islandShape)
            .background { islandBackground }
            .scaleEffect(pulseScale, anchor: .top)
            .onDrop(of: [.fileURL], isTargeted: $state.dropTargeted) { providers in
                shelf.add(providers: providers)
            }
            .overlay(alignment: .topTrailing) {
                if !state.expanded, banners.banner == nil,
                   showsTimerBubble(media: media, countdown: countdown) {
                    TimerBubble(countdown: countdown, side: state.notchSize.height)
                        .offset(x: state.notchSize.height + Layout.bubbleGap)
                        .transition(.scale(scale: 0.2, anchor: .leading).combined(with: .opacity))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: Layout.window.width, height: Layout.window.height, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.62), value: state.expanded)
        .animation(.spring(response: 0.42, dampingFraction: 0.62), value: activity)
        .animation(.spring(response: 0.42, dampingFraction: 0.62),
                   value: showsTimerBubble(media: media, countdown: countdown))
        .animation(.easeInOut(duration: 0.2), value: state.tab)
        .animation(.spring(response: 0.42, dampingFraction: 0.62), value: banners.banner?.id)
        .animation(.easeInOut(duration: 0.25), value: banners.banner?.percent)
        .animation(.easeInOut(duration: 0.5), value: isPlaying)
        .onChange(of: banners.pulse) { _, _ in pulse() }
        .onChange(of: state.dropTargeted) { _, targeted in
            if targeted { state.tab = .shelf }
        }
        .preferredColorScheme(.dark)
    }

    private var islandShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(bottomLeadingRadius: cornerRadius,
                               bottomTrailingRadius: cornerRadius, style: .continuous)
    }

    /// Solid black, so the island reads as the notch itself growing.
    private var islandBackground: some View {
        ZStack {
            // Glow in the artwork's colour while music plays and the island is closed.
            islandShape.stroke(media.accent, lineWidth: 8)
                .blur(radius: 12)
                .opacity(isPlaying && !state.expanded ? 0.7 : 0)
            NotchShape(radius: cornerRadius, flare: state.expanded ? 10 : 0)
                .fill(.black)
                .shadow(color: .black.opacity(state.expanded ? 0.35 : 0), radius: 12, y: 5)
        }
    }

    // MARK: Collapsed

    private var collapsedContent: some View {
        let banner = banners.banner
        let showWings = activity != .none || banner != nil
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Group {
                    if let banner {
                        if let symbol = banner.symbol {
                            Image(systemName: symbol).foregroundStyle(banner.tint)
                        } else {
                            ArtworkView(image: media.artwork, size: 20, corner: 5)
                        }
                    } else {
                        switch activity {
                        case .media: ArtworkView(image: media.artwork, size: 20, corner: 5)
                        case .timer: Image(systemName: "timer").foregroundStyle(.orange)
                        case .charging: Image(systemName: "bolt.fill").foregroundStyle(.green)
                        case .none: EmptyView()
                        }
                    }
                }
                .frame(width: showWings ? Layout.wing : 0)

                Spacer(minLength: 0)

                // With no camera notch in the way, an idle island shows the time.
                if !state.hasNotch && !showWings {
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        Text(context.date, format: .dateTime.hour().minute())
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer(minLength: 0)
                }

                Group {
                    if let percent = banner?.percent {
                        Text("\(percent)%")
                            .foregroundStyle(percent <= 20 ? .red : .green)
                            .fixedSize()
                            .transition(.opacity)
                    } else if activity == .timer {
                        Text(countdown.justFinished ? "Done" : clockString(countdown.remaining))
                            .foregroundStyle(.orange)
                    } else if isPlaying {
                        EqualizerBars(tint: media.accent)
                    } else if activity == .charging {
                        Text("\(battery.percent)%").foregroundStyle(.green)
                    }
                }
                .frame(width: showWings ? Layout.wing : 0)
            }
            .frame(height: state.notchSize.height)

            if let banner {
                Text(banner.text)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(banner.tint)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 16)
                    .frame(height: 30, alignment: .center)
            }
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .monospacedDigit()
    }

    /// A quick squish, like the island reacting to an event.
    private func pulse() {
        withAnimation(.easeOut(duration: 0.1)) { pulseScale = 1.07 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.4)) { pulseScale = 1 }
        }
    }

    // MARK: Expanded

    private var expandedContent: some View {
        VStack(spacing: 0) {
            // Beside the physical notch: empty, except for the volume while it changes.
            HStack {
                Spacer()
                if let volume = state.volumeFlash {
                    Text("\(volume)%")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: state.notchSize.height)

            Group {
                switch state.tab {
                case .home:
                    MediaPlayerView(media: media, output: output)
                case .weather:
                    WeatherCard(weather: weather)
                case .shelf:
                    ShelfView(shelf: shelf, targeted: state.dropTargeted)
                case .timer:
                    CountdownView(countdown: countdown)
                case .clips:
                    ClipboardView(clipboard: clipboard) { banners.bump() }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .frame(height: Layout.expandedBody)
        }
        .foregroundStyle(.white)
    }
}

/// Rounded at the bottom, curving outward into the screen edge at the top.
struct NotchShape: Shape {
    var radius: CGFloat
    var flare: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radius, flare) }
        set { radius = newValue.first; flare = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX - flare, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY + flare),
                          control: CGPoint(x: rect.minX, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.midX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.maxX, y: rect.midY), radius: radius)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + flare))
        path.addQuadCurve(to: CGPoint(x: rect.maxX + flare, y: rect.minY),
                          control: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Small pieces

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let corner: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [.purple.opacity(0.7), .blue.opacity(0.6)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct EqualizerBars: View {
    var tint: Color = .white
    @State private var animating = false
    private let heights: [CGFloat] = [0.9, 0.5, 1.0, 0.65]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<heights.count, id: \.self) { index in
                Capsule()
                    .fill(tint)
                    .frame(width: 2.5, height: animating ? 14 * heights[index] : 4)
                    .animation(.easeInOut(duration: 0.45 + Double(index) * 0.11)
                        .repeatForever(autoreverses: true), value: animating)
            }
        }
        .frame(height: 16)
        .onAppear { animating = true }
    }
}

// MARK: - Media

struct MediaPlayerView: View {
    @ObservedObject var media: MediaMonitor
    @ObservedObject var output: AudioOutputModel

    var body: some View {
        if let track = media.track {
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    ArtworkView(image: media.artwork, size: 52, corner: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if media.isPlaying { EqualizerBars(tint: media.accent) }
                }
                .contentShape(Rectangle())
                .onTapGesture { media.openPlayer() }
                .help("Open the player")
                ProgressScrubber(position: media.position, duration: track.duration,
                                 tint: .white.opacity(0.85), inline: true) { media.seek(to: $0) }
                MediaControls(media: media, output: output, showsLike: false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note")
                    .font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.35))
                Text("Nothing playing")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Text("Play something in Spotify or Music")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Previous, play/pause and next in the middle, output device on the right, and on the
/// lock screen a like button on the left and a lyrics button.
struct MediaControls: View {
    @ObservedObject var media: MediaMonitor
    @ObservedObject var output: AudioOutputModel
    var showsLike = true
    /// Lyrics switch, shown when there is an action for it.
    var lyricsOn = false
    var onLyrics: (() -> Void)?

    var body: some View {
        ZStack {
            HStack(spacing: onLyrics == nil ? 24 : 16) {
                control("backward.fill", size: 17) { media.send(.previous) }
                control(media.isPlaying ? "pause.fill" : "play.fill", size: 25) { media.send(.playPause) }
                control("forward.fill", size: 17) { media.send(.next) }
            }
            HStack(spacing: 0) {
                if showsLike, let liked = media.liked {
                    control(liked ? "heart.fill" : "heart", size: 14) { media.toggleLike() }
                        .foregroundStyle(liked ? Color.pink : Color.white)
                        .help("Favourite")
                }
                Spacer()
                if let onLyrics {
                    control(lyricsOn ? "quote.bubble.fill" : "quote.bubble", size: 14, action: onLyrics)
                        .foregroundStyle(.white.opacity(lyricsOn ? 1 : 0.55))
                        .help("Lyrics")
                }
                control(output.symbol, size: 14) { output.switchToNext() }
                    .foregroundStyle(.white.opacity(0.55))
                    .help("Playing on \(output.name). Click for the next output.")
            }
        }
    }

    private func control(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(width: 32, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ProgressScrubber: View {
    let position: Double
    let duration: Double
    var tint: Color = .white
    /// Puts the times at either end of the bar instead of below it.
    var inline = false
    let onSeek: (Double) -> Void

    @State private var dragFraction: Double?

    private var fraction: Double {
        if let dragFraction { return dragFraction }
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    var body: some View {
        Group {
            if inline {
                HStack(spacing: 8) {
                    Text(clockString(fraction * duration))
                    bar
                    Text(clockString(duration - fraction * duration))   // time left
                }
                .foregroundStyle(.white.opacity(0.75))
            } else {
                VStack(spacing: 3) {
                    bar
                    HStack {
                        Text(clockString(fraction * duration))
                        Spacer()
                        Text(clockString(duration))
                    }
                    .foregroundStyle(.white.opacity(0.45))
                }
            }
        }
        .font(.system(size: inline ? 10 : 9, weight: .medium, design: .rounded))
        .monospacedDigit()
        .animation(.linear(duration: 0.3), value: position)
    }

    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(tint)
                    .frame(width: max(4, geo.size.width * fraction))
            }
            .frame(height: inline ? 6 : 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard geo.size.width > 0 else { return }
                        dragFraction = min(max(value.location.x / geo.size.width, 0), 1)
                    }
                    .onEnded { _ in
                        if let dragFraction, duration > 0 { onSeek(dragFraction * duration) }
                        dragFraction = nil
                    }
            )
        }
        .frame(height: 12)
    }
}

// MARK: - Shelf

struct ShelfView: View {
    @ObservedObject var shelf: ShelfModel
    let targeted: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .foregroundStyle(targeted ? Color.accentColor : Color.white.opacity(0.2))
                .background(targeted ? Color.accentColor.opacity(0.12) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if shelf.items.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 20))
                    Text("Drop files here to hold them")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.5))
            } else {
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(shelf.items) { item in
                                ShelfChip(item: item) { shelf.remove(item) }
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                    Button {
                        shelf.clear()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.1), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Clear the shelf (files are not deleted)")
                    .padding(.trailing, 10)
                }
            }
        }
    }
}

struct ShelfChip: View {
    let item: ShelfItem
    let onRemove: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 44, height: 44)
            Text(item.url.lastPathComponent)
                .font(.system(size: 9, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 70)
        }
        .padding(6)
        .background(Color.white.opacity(hovering ? 0.14 : 0.06),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .buttonStyle(.plain)
                .offset(x: 4, y: -4)
            }
        }
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .onDrag { NSItemProvider(object: item.url as NSURL) }
        .help("Drag out to use it, double-click to open")
    }
}

// MARK: - Clipboard

struct ClipboardView: View {
    @ObservedObject var clipboard: ClipboardModel
    let onCopy: () -> Void

    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        if clipboard.clips.isEmpty {
            VStack(spacing: 5) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 20))
                Text("Text you copy shows up here")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 8) {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(clipboard.clips, id: \.self) { clip in
                            Button {
                                clipboard.copy(clip)
                                onCopy()
                            } label: {
                                Text(clip.replacingOccurrences(of: "\n", with: " "))
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .background(Color.white.opacity(0.1),
                                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Click to copy again")
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                Button {
                    clipboard.clear()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.1), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Clear clipboard history")
            }
        }
    }
}

// MARK: - Timer

struct CountdownView: View {
    @ObservedObject var countdown: CountdownModel
    private let presets: [Double] = [1, 5, 15, 25, 45]

    var body: some View {
        if countdown.isRunning || countdown.justFinished {
            VStack(spacing: 8) {
                Text(countdown.justFinished ? "Time's up" : clockString(countdown.remaining))
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.orange)
                Button(countdown.justFinished ? "Dismiss" : "Cancel") { countdown.cancel() }
                    .buttonStyle(PillButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 12) {
                Text("Start a timer (minutes)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                HStack(spacing: 6) {
                    ForEach(presets, id: \.self) { minutes in
                        Button("\(Int(minutes))") { countdown.start(minutes: minutes) }
                            .buttonStyle(PillButtonStyle())
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Round countdown beside the island while music has the wings.
struct TimerBubble: View {
    @ObservedObject var countdown: CountdownModel
    let side: CGFloat

    private var label: String {
        // Whole minutes left, then seconds in the last minute.
        let left = countdown.remaining
        return left > 60 ? "\(Int((left / 60).rounded(.up)))" : "\(Int(left.rounded()))"
    }

    var body: some View {
        ZStack {
            Circle().fill(.black)
            Circle().stroke(.orange.opacity(0.25), lineWidth: 2.5).padding(5)
            Circle()
                .trim(from: 0, to: countdown.justFinished ? 1 : countdown.remaining / countdown.total)
                .stroke(.orange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(5)
            if countdown.justFinished {
                Image(systemName: "bell.fill").font(.system(size: 9)).foregroundStyle(.orange)
            } else {
                Text(label)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.orange)
            }
        }
        .frame(width: side, height: side)
    }
}

struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.white.opacity(configuration.isPressed ? 0.28 : 0.14), in: Capsule())
            .contentShape(Capsule())
    }
}
