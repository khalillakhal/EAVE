import SwiftUI

/// Lyrics from LRCLIB (free, no account), looked up only while lyrics are switched on.
final class LyricsModel: ObservableObject {
    @Published private(set) var found = LyricsData.Found()
    @Published private(set) var message = ""

    private var loaded: Track?

    func load(_ track: Track) {
        guard track != loaded else { return }
        loaded = track
        found = LyricsData.Found()
        message = "Looking for lyrics\u{2026}"
        let title = LyricsData.plainTitle(track.title), artist = LyricsData.mainArtist(track.artist)
        // The exact search first, then a looser one for names that are filed differently.
        // If neither finds anything, both again without extras like "(From a film)".
        let titles = [title, LyricsData.bareTitle(title)].compactMap { $0 }
        search(titles.flatMap { title in
            [(title, [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]),
             (title, [URLQueryItem(name: "q", value: "\(title) \(artist)")])]
        }, for: track)
    }

    private func search(_ queries: [(title: String, items: [URLQueryItem])], for track: Track) {
        var parts = URLComponents(string: "https://lrclib.net/api/search")!
        parts.queryItems = queries[0].items
        // "+" is allowed in a query but servers read it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!, timeoutInterval: 20)
        request.setValue("Eave", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            let answered = (response as? HTTPURLResponse)?.statusCode == 200
            let result = !answered ? nil : data.flatMap {
                LyricsData.best(in: $0, title: queries[0].title, artist: track.artist, duration: track.duration)
            }
            DispatchQueue.main.async {
                guard let self, self.loaded == track else { return }
                if let result, !result.isEmpty {
                    self.found = result
                } else if queries.count > 1 {
                    self.search(Array(queries.dropFirst()), for: track)
                } else if result == nil {
                    self.message = "Couldn't load the lyrics"
                    self.loaded = nil   // try again next time
                } else {
                    self.message = "No lyrics found for this song"
                }
            }
        }.resume()
    }
}

/// Follows the song, and a click on a line jumps to it. Lyrics without timings are a plain
/// list to scroll by hand.
struct LyricsView: View {
    @ObservedObject var lyrics: LyricsModel
    /// Not observed: it changes every second, and only the current line matters here.
    let media: MediaMonitor
    let fontSize: CGFloat
    @State private var current: Int?

    var body: some View {
        if lyrics.found.isEmpty {
            Text(lyrics.message)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else if lyrics.found.timed.isEmpty {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: fontSize * 0.6) {
                    ForEach(lyrics.found.words.indices, id: \.self) { index in
                        Text(lyrics.found.words[index])
                            .font(.system(size: fontSize, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, fontSize * 3)
            }
            .mask(LyricsFade())
        } else {
            LyricsColumn(lines: lyrics.found.timed, current: current, fontSize: fontSize) { media.seek(to: $0) }
                .task {
                    // Redraws only when the line changes.
                    while !Task.isCancelled {
                        // Slightly early, so a line lights up as it starts rather than just after.
                        let line = LyricsData.index(at: media.livePosition(at: Date()) + 0.3, in: lyrics.found.timed)
                        if line != current { current = line }
                        try? await Task.sleep(for: .milliseconds(80))
                    }
                }
        }
    }
}

/// Slides the whole list so the current line stays at the focus point. Moving one finished
/// layer is smoother than animating a scroll view.
struct LyricsColumn: View {
    let lines: [LyricLine]
    let current: Int?
    let fontSize: CGFloat
    let onSeek: (Double) -> Void

    /// Where the current line sits, from the top.
    private let focus = 0.38
    @State private var heights: [Int: CGFloat] = [:]

    /// The middle of each line from the top of the list, worked out from the heights. Measuring
    /// positions instead goes wrong when a line changes while the list is still moving.
    private var middles: [CGFloat] {
        var top: CGFloat = 0
        return lines.indices.map { index in
            let height = heights[index] ?? 0
            defer { top += height + fontSize * 0.8 }
            return top + height / 2
        }
    }

    var body: some View {
        GeometryReader { geo in
            let middles = middles
            let line = current ?? 0
            let shift = geo.size.height * focus - (middles.indices.contains(line) ? middles[line] : 0)
            VStack(alignment: .leading, spacing: fontSize * 0.8) {
                ForEach(lines.indices, id: \.self) { index in
                    Text(lines[index].text)
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .opacity(index == current ? 1 : 0.45)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentShape(Rectangle())
                        .onTapGesture { onSeek(lines[index].time) }
                        // Lines that have slid out of sight must not catch clicks.
                        .allowsHitTesting((0...geo.size.height).contains(middles[index] + shift))
                        .background(GeometryReader { line in
                            Color.clear.preference(key: LineHeights.self, value: [index: line.size.height])
                        })
                }
            }
            .frame(width: geo.size.width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onPreferenceChange(LineHeights.self) { heights = $0 }
            .offset(y: shift)
            .animation(.spring(response: 0.75, dampingFraction: 0.92), value: current)
        }
        .mask(LyricsFade())
    }
}

private struct LineHeights: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Fades the column out at the top and bottom.
struct LyricsFade: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                               .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}
