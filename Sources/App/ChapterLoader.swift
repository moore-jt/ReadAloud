import SwiftUI

/// Keeps series stocked with unread chapters by following each web page's
/// "Next Chapter" link.
@MainActor
final class ChapterLoader: ObservableObject {
    /// How each series' last check ended, for the series screen.
    @Published private(set) var status: [UUID: String] = [:]
    /// The series being filled right now.
    @Published private(set) var loading: UUID?

    private var task: Task<Void, Never>?
    private var lastCheck: [UUID: Date] = [:]

    /// Fills every series that wants chapters, or only `only` when the user asks
    /// for it, which skips the settings and the wait between checks.
    func loadAhead(in library: LibraryStore, only: UUID? = nil) {
        let defaults = UserDefaults.standard
        guard task == nil, UIApplication.shared.applicationState == .active,
              only != nil || defaults.bool(forKey: "loadChaptersAhead")
        else { return }

        let depth = min(max(defaults.object(forKey: "chaptersAhead") as? Int ?? 2, 1), 10)
        let due = library.series.filter {
            if let only { return $0.id == only }
            // shortcut: a fixed wait, so a series that is up to date is not
            // loaded on every change; surface a "Check now" if it needs more.
            return $0.loadsChapters && Date().timeIntervalSince(lastCheck[$0.id] ?? .distantPast) > 600
        }
        guard !due.isEmpty else { return }

        task = Task {
            defer { task = nil; loading = nil }
            for series in due {
                loading = series.id
                // Only a series with nothing newer waits; one that is just topping up must not.
                if await fill(series.id, depth: depth, in: library) { lastCheck[series.id] = Date() }
            }
        }
    }

    /// Returns true when it ran out of chapters to follow, false when it had enough.
    private func fill(_ id: UUID, depth: Int, in library: LibraryStore) async -> Bool {
        var next: URL?
        var added = 0
        // `added` also stops a loop of links that keeps pointing at new pages.
        while added < depth, let series = library.series.first(where: { $0.id == id }),
              series.articleIDs.filter({ library.article($0).map { !$0.isFinished } ?? false }).count < depth {
            do {
                if next == nil {
                    guard let last = series.articleIDs.last.flatMap(library.article),
                          let url = last.url.flatMap(URL.init(string:))
                    else {
                        status[id] = "The last article has no web address, so there is no page to follow."
                        return true
                    }
                    // shortcut: this loads the last page again only for its link,
                    // keep the link on the series if the extra load matters.
                    next = try await BrowserPage.chapter(at: url).next
                }
                guard let target = next else {
                    status[id] = added > 0 ? "Loaded \(added). No newer chapter yet." : "No next chapter found."
                    return true
                }

                if let known = library.articles.first(where: { $0.url == target.absoluteString }) {
                    guard !series.articleIDs.contains(known.id) else {
                        status[id] = "Up to date."
                        return true
                    }
                    append(known.id, to: id, in: library)
                    next = nil
                    continue
                }

                let chapter = try await BrowserPage.chapter(at: target)
                guard let article = library.add(
                    title: chapter.article.title,
                    byline: chapter.article.byline,
                    text: chapter.article.text,
                    url: target.absoluteString,
                    source: "web"
                ) else {
                    status[id] = "The next page had no text."
                    return true
                }
                append(article.id, to: id, in: library)
                added += 1
                next = chapter.next
                if next == nil {
                    status[id] = "Loaded \(added). No newer chapter yet."
                    return true
                }
            } catch {
                status[id] = error.localizedDescription
                return true
            }
        }
        status[id] = added > 0 ? "Loaded \(added) new chapter\(added == 1 ? "" : "s")." : "Up to date."
        return false
    }

    /// Adding an article already puts it in series whose rule matches it.
    private func append(_ article: UUID, to id: UUID, in library: LibraryStore) {
        guard var series = library.series.first(where: { $0.id == id }),
              !series.articleIDs.contains(article)
        else { return }
        series.articleIDs.append(article)
        library.update(series)
    }
}
