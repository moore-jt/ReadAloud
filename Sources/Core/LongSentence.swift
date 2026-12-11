import Foundation

/// The voice library cuts a long sentence wherever it runs out of room, and
/// reads each part as a whole sentence. Cutting it first, where a reader would
/// pause, avoids that. Foundation only, so CI can run tools/check-cleanup.
enum LongSentence {
    /// Under both library limits: about 140 characters, and 128 phonemes.
    static let limit = 100
    /// Shorter parts sound clipped.
    private static let minimum = 30
    private static let joiningWords = ["and", "but", "or", "so", "because", "which", "who", "where", "when", "while", "although"]

    static func pieces(of sentence: String) -> [String] {
        var rest = Array(sentence)
        var pieces: [String] = []

        func add(_ part: ArraySlice<Character>) {
            pieces.append(String(part).trimmingCharacters(in: .whitespaces))
        }

        while rest.count > limit {
            // A cut at `i` puts everything before `i` in this piece. A dash
            // needs no space after it; a comma does, which spares "1,000".
            let cuts = (minimum...min(limit, rest.count - minimum)).filter {
                rest[$0] == " " || rest[$0 - 1] == "—"
            }
            let cut = cuts.last { ";:,—".contains(rest[$0 - 1]) }
                ?? cuts.last { startsWithJoiningWord(rest[$0...]) }
                ?? cuts.last
            guard let cut else { break }
            add(rest[..<cut])
            rest = Array(rest[cut...].drop { $0 == " " })
        }
        add(rest[...])
        return pieces
    }

    /// Cuts the quiet from the ends of a piece that join another piece, so the
    /// seam does not sound like a full stop.
    static func trimmingSilence(_ samples: [Float], leading: Bool, trailing: Bool) -> ArraySlice<Float> {
        // 50 ms at 24 kHz stays on each side.
        let margin = 1_200
        let isSound = { (sample: Float) in abs(sample) > 0.01 }
        var from = 0
        var to = samples.count
        if leading, let first = samples.firstIndex(where: isSound) { from = max(0, first - margin) }
        if trailing, let last = samples.lastIndex(where: isSound) { to = min(samples.count, last + 1 + margin) }
        return samples[from..<to]
    }

    private static func startsWithJoiningWord(_ text: ArraySlice<Character>) -> Bool {
        let word = text.drop { $0 == " " }.prefix { $0.isLetter }
        return joiningWords.contains(String(word).lowercased())
    }
}
