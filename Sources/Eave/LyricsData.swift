import Foundation

// Reading and matching timed lyrics. Foundation only.

struct LyricLine: Equatable {
    let time: Double
    let text: String
}

enum LyricsData {
    /// What a search turned up: timed lines, or just the words when no timing fits.
    struct Found: Equatable {
        var timed: [LyricLine] = []
        var words: [String] = []
        var isEmpty: Bool { timed.isEmpty && words.isEmpty }
    }

    /// Picks the lyrics closest in length to the playing song from an LRCLIB search.
    /// The same recording is often listed several seconds longer or shorter, so timings are
    /// trusted up to 15 seconds apart. Beyond that it is probably another version, and only
    /// its words are used, as when the timings run past the end of the song.
    /// Nil means the answer couldn't be read.
    static func best(in data: Data, title: String, artist: String, duration: Double) -> Found? {
        struct Result: Decodable {
            let trackName: String?
            let artistName: String?
            let duration: Double?
            let plainLyrics: String?
            let syncedLyrics: String?
        }
        guard let results = try? JSONDecoder().decode([Result].self, from: data) else { return nil }
        let wantedTitle = key(plainTitle(title)), wantedArtist = key(mainArtist(artist))
        let off = { (result: Result) in abs((result.duration ?? .infinity) - duration) }
        let matches = results
            .filter {
                let otherArtist = key($0.artistName ?? "")
                return key(plainTitle($0.trackName ?? "")) == wantedTitle && !otherArtist.isEmpty
                    && (otherArtist.contains(wantedArtist) || wantedArtist.contains(otherArtist))
            }
            .sorted { off($0) < off($1) }
        for match in matches where off(match) <= 15 {
            let lines = parse(match.syncedLyrics ?? "")
            if let last = lines.last, last.time <= duration + 2 { return Found(timed: lines) }
        }
        for match in matches {
            let words = (match.plainLyrics ?? "").split(whereSeparator: \.isNewline).map(String.init)
            if !words.isEmpty { return Found(words: words) }
        }
        return Found()
    }

    /// Letters and digits only, without case or accents, for comparing names.
    private static func key(_ text: String) -> String {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let letters = plain.filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? plain : letters
    }

    /// "Drake, PARTYNEXTDOOR" or "A feat. B" -> the first name.
    static func mainArtist(_ artist: String) -> String {
        guard let end = artist.range(of: "\\s*(,|;|\\s&\\s|\\s(feat|ft|featuring|with)\\b)",
                                     options: [.regularExpression, .caseInsensitive]),
              end.lowerBound > artist.startIndex else { return artist }
        return String(artist[..<end.lowerBound])
    }

    /// Reads "[01:23.45] words" lines. A line can carry several times.
    static func parse(_ text: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        for row in text.split(whereSeparator: \.isNewline) {
            var rest = Substring(row)
            var times: [Double] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let parts = rest[rest.index(after: rest.startIndex)..<end].split(separator: ":")
                guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { break }
                times.append(minutes * 60 + seconds)
                rest = rest[rest.index(after: end)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            lines += times.map { LyricLine(time: $0, text: words.isEmpty ? "\u{266A}" : words) }
        }
        return lines.sorted { $0.time < $1.time }
    }

    /// The line being sung, or nil before the first one.
    static func index(at position: Double, in lines: [LyricLine]) -> Int? {
        lines.lastIndex { $0.time <= position }
    }

    /// The title without any "(...)" or " - ...", or nil when that changes nothing or leaves nothing.
    static func bareTitle(_ title: String) -> String? {
        let bare = title
            .replacingOccurrences(of: "\\s*[\\(\\[][^\\)\\]]*[\\)\\]]|\\s+-\\s.*$", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return bare.isEmpty || bare == title ? nil : bare
    }

    /// "Song (feat. X) - Remastered 2011" -> "Song", which is how lyrics are usually filed.
    static func plainTitle(_ title: String) -> String {
        var short = title
        for pattern in ["\\s*[\\(\\[](feat|ft|with)\\b[^\\)\\]]*[\\)\\]]", "\\s+-\\s.*(remaster|version|edit|mix|live).*$"] {
            short = short.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return short.isEmpty ? title : short
    }
}
