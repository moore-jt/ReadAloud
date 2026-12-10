import Foundation

/// The text handling around the cleanup model. Foundation only, so CI can run
/// tools/check-cleanup against it.
enum CleanupText {
    /// Cuts text into pieces the model can rewrite one at a time, at the end of
    /// a sentence or paragraph where possible.
    static func blocks(from text: String, limit: Int = 1200) -> [String] {
        var blocks: [String] = []
        var current = ""

        func flush() {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { blocks.append(trimmed) }
            current = ""
        }

        for line in text.components(separatedBy: "\n") {
            // A line longer than a block is cut between words, after a sentence if possible.
            var pieces = [line]
            if line.count > limit {
                pieces = []
                var piece = ""
                for word in line.split(separator: " ") {
                    if !piece.isEmpty, piece.count + word.count >= limit {
                        pieces.append(piece)
                        piece = ""
                    }
                    piece += piece.isEmpty ? String(word) : " \(word)"
                    if piece.count > limit / 2, endsSentence(String(word)) {
                        pieces.append(piece)
                        piece = ""
                    }
                }
                if !piece.isEmpty { pieces.append(piece) }
            }

            for piece in pieces {
                if current.count + piece.count >= limit { flush() }
                current += current.isEmpty ? piece : "\n\(piece)"
                if current.count > limit / 2, piece.isEmpty || endsSentence(piece) { flush() }
            }
        }
        flush()
        return blocks
    }

    /// Keeps the original when the rewrite is much shorter or longer, which
    /// means the model summarized, invented or ran out of room.
    static func accept(_ rewrite: String, for original: String) -> String {
        let trimmed = rewrite.trimmingCharacters(in: .whitespacesAndNewlines)
        let ratio = Double(trimmed.count) / Double(max(1, original.count))
        return (0.6...1.15).contains(ratio) ? trimmed : original
    }

    /// Puts rewritten blocks back together. A block that stopped mid-sentence
    /// continues on the same line.
    static func join(_ blocks: [String]) -> String {
        blocks.reduce("") { text, block in
            if text.isEmpty { return block }
            return text + (endsSentence(text) ? "\n\n" : " ") + block
        }
    }

    private static func endsSentence(_ text: String) -> Bool {
        let last = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"”’)")).last
        return last.map { ".!?…:".contains($0) } ?? false
    }
}
