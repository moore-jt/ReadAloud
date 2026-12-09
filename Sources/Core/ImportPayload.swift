import Foundation

/// The text and metadata handed from the Safari extension to the app.
struct ImportPayload: Codable, Equatable, Sendable {
    let title: String
    let byline: String?
    let text: String
    let url: String?
    let source: String

    init(
        title: String,
        byline: String? = nil,
        text: String,
        url: String? = nil,
        source: String = "safari"
    ) {
        self.title = title
        self.byline = byline
        self.text = text
        self.url = url
        self.source = source
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled article" : trimmed
    }

    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
