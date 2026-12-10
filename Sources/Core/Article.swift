import Foundation

/// Metadata for one saved article. The text itself lives in its own file so
/// updating the reading position only rewrites this small index.
struct Article: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var byline: String?
    var url: String?
    var source: String
    var addedAt: Date
    /// Index of the sentence playback should resume from.
    var position: Int
    var characterCount: Int
    var sentenceCount: Int
    /// Start time of each sentence in the saved audio file; nil without one.
    var audioStarts: [Double]?
    /// Set when playback reaches the end; moving the position clears it.
    var finished: Bool?

    var isFinished: Bool { finished == true }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled article" : trimmed
    }

    var sourceLabel: String {
        switch source {
        case "safari": return "Safari"
        case "url": return "Fetched page"
        case "web": return "Web page"
        case "clipboard": return "Pasted text"
        case "pdf": return "PDF"
        case "docx": return "Word document"
        case "text": return "Text file"
        default: return "Import"
        }
    }

    var host: String? {
        guard let url, let host = URL(string: url)?.host else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var hostLabel: String {
        host ?? sourceLabel
    }

    var progressLabel: String {
        let characters = "\(characterCount.formatted()) characters"
        if isFinished { return "Finished · \(characters)" }
        guard sentenceCount > 0, position > 0 else { return characters }

        let clamped = min(position, sentenceCount)
        let percent = Int((Double(clamped) / Double(sentenceCount) * 100).rounded())
        return "\(percent)% · \(characters)"
    }
}

/// The stored body of an article.
struct ArticleText: Codable {
    let text: String
}
