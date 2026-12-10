import Foundation

/// Splits article text into speech-sized sentences.
///
/// One sentence per playback step is what makes exact highlighting and a
/// trustworthy reading position possible without word-level timings from the
/// voice engine. Very long sentences are cut at word boundaries so a single
/// call to the synthesizer stays small.
///
/// Single line breaks are treated as wrapping (PDF pages are hard-wrapped and
/// word processors wrap silently), so they become spaces; only blank lines end
/// a paragraph.
enum ReadingText {
    static let maxChunkLength = 320

    private static let terminators: Set<Character> = [".", "!", "?", "…"]
    private static let closingMarks: Set<Character> = ["\"", "”", "’", "»", ")"]

    static func chunks(from text: String) -> [String] {
        let source = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var chunks: [String] = []
        var current = ""

        func flush() {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                chunks.append(trimmed)
            }
            current = ""
        }

        var index = source.startIndex
        while index < source.endIndex {
            let character = source[index]

            if character == "\n" {
                let next = source.index(after: index)
                let startsNewParagraph = next < source.endIndex && source[next] == "\n"

                if startsNewParagraph {
                    flush()
                } else if !current.isEmpty, let last = current.last, !last.isWhitespace {
                    current.append(" ")
                }

                index = source.index(after: index)
                continue
            }

            current.append(character)

            if terminators.contains(character) {
                let next = source.index(after: index)
                let following = next < source.endIndex ? source[next] : nil
                let endsSentence = following == nil
                    || following!.isWhitespace
                    || closingMarks.contains(following!)

                if endsSentence {
                    // "Dr. smith" and "e.g. the" should not become three chunks.
                    // Only keep the split when the sentence is long enough to
                    // stand on its own or the next word starts a sentence.
                    let nextWord = firstNonSpaceCharacter(in: source, from: next)
                    let startsLowercase = nextWord?.isLowercase ?? false
                    if !(current.count < 30 && startsLowercase) {
                        flush()
                    }
                }
            } else if current.count >= maxChunkLength, character.isWhitespace {
                flush()
            }

            index = source.index(after: index)
        }

        flush()
        return chunks
    }

    /// The next sentence to turn into audio: the first unfinished one from the
    /// listener's position, then whatever was skipped before it.
    static func nextToRender(from position: Int, count: Int, isDone: (Int) -> Bool) -> Int? {
        let start = min(max(0, position), count)
        return (start..<count).first { !isDone($0) } ?? (0..<start).first { !isDone($0) }
    }

    private static func firstNonSpaceCharacter(in text: String, from index: String.Index) -> Character? {
        var cursor = index
        while cursor < text.endIndex {
            let character = text[cursor]
            if !character.isWhitespace && !closingMarks.contains(character) {
                return character
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }
}
