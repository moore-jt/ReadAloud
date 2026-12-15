import Foundation

/// An ordered set of articles that plays one after another.
struct Series: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var articleIDs: [UUID] = []
    /// New articles from this website join the series. Empty means no rule.
    var site = ""
    /// Comma-separated words or phrases; a new title holding any of them joins.
    var titleWords = ""
    /// Optional so series saved before this existed still decode. Only an explicit
    /// off stops the app loading this series' next chapters from the web.
    var autoLoad: Bool?

    var loadsChapters: Bool { autoLoad != false }

    /// Whether a new article should join. Either rule is enough.
    func matches(title: String, host: String?) -> Bool {
        var wanted = site.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        // Accept a pasted link as well as a bare domain.
        if let range = wanted.range(of: "://") { wanted = String(wanted[range.upperBound...]) }
        wanted = String(wanted.prefix { $0 != "/" })
        if wanted.hasPrefix("www.") { wanted.removeFirst(4) }
        if !wanted.isEmpty, let host = host?.lowercased(), host == wanted || host.hasSuffix("." + wanted) {
            return true
        }

        // Whole words only, so "art" does not catch "start".
        func words(_ text: Substring) -> String {
            " " + text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        }
        let heading = words(title[...])
        return titleWords.split(separator: ",").contains {
            let phrase = words($0)
            return phrase != "  " && heading.contains(phrase)
        }
    }

    /// The first playable article after `current`, or from the top without one.
    func next(after current: UUID?, where playable: (UUID) -> Bool) -> UUID? {
        let start = current.flatMap { articleIDs.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        return articleIDs.dropFirst(start).first(where: playable)
    }
}
