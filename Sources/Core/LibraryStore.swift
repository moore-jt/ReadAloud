import Combine
import Foundation

/// Saves article metadata in a small index and the article text in one file per
/// article, so moving the reading position does not rewrite the whole library.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var articles: [Article] = []
    @Published private(set) var series: [Series] = []
    @Published private(set) var loadError: String?

    private static let maxCharacters = 500_000

    private let indexURL: URL
    private let seriesURL: URL
    private let bodiesDirectory: URL
    private let audioDirectory: URL

    init(directory: URL? = nil) {
        let base = directory ?? Self.defaultDirectory()
        indexURL = base.appendingPathComponent("library.json")
        seriesURL = base.appendingPathComponent("series.json")
        bodiesDirectory = base.appendingPathComponent("Articles", isDirectory: true)
        audioDirectory = base.appendingPathComponent("Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: bodiesDirectory, withIntermediateDirectories: true)
        load()
        loadSeries()
    }

    func article(_ id: UUID) -> Article? {
        articles.first { $0.id == id }
    }

    /// Has saved audio and has not been heard to the end.
    func isReadyToPlay(_ id: UUID) -> Bool {
        guard let article = article(id) else { return false }
        return article.audioStarts != nil && !article.isFinished
    }

    func text(for article: Article) -> String {
        guard let data = try? Data(contentsOf: bodyURL(for: article.id)),
              let body = try? JSONDecoder().decode(ArticleText.self, from: data)
        else {
            return ""
        }
        return body.text
    }

    @discardableResult
    func add(
        title: String,
        byline: String? = nil,
        text: String,
        url: String? = nil,
        source: String
    ) -> Article? {
        let capped = String(TidyText.tidy(text, isPDF: source == "pdf").prefix(Self.maxCharacters))
        guard !capped.isEmpty else { return nil }

        let article = Article(
            id: UUID(),
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            byline: byline?.trimmingCharacters(in: .whitespacesAndNewlines),
            url: url?.trimmingCharacters(in: .whitespacesAndNewlines),
            source: source,
            addedAt: Date(),
            position: 0,
            characterCount: capped.count,
            sentenceCount: ReadingText.chunks(from: capped).count
        )

        do {
            let data = try JSONEncoder().encode(ArticleText(text: capped))
            try data.write(to: bodyURL(for: article.id), options: .atomic)
        } catch {
            loadError = "Could not save the article: \(error.localizedDescription)"
            return nil
        }

        articles.insert(article, at: 0)
        saveIndex()

        for slot in series.indices where series[slot].matches(title: article.title, host: article.host) {
            series[slot].articleIDs.append(article.id)
        }
        saveSeries()
        return article
    }

    /// Swaps in new text for an article, keeping its place in the library and
    /// in any series. Its saved audio no longer matches, so it is deleted.
    @discardableResult
    func replaceText(_ text: String, for id: UUID) -> Bool {
        guard let slot = articles.firstIndex(where: { $0.id == id }) else { return false }
        let capped = String(TidyText.tidy(text, isPDF: articles[slot].source == "pdf").prefix(Self.maxCharacters))
        guard !capped.isEmpty else { return false }

        do {
            let data = try JSONEncoder().encode(ArticleText(text: capped))
            try data.write(to: bodyURL(for: id), options: .atomic)
        } catch {
            loadError = "Could not save the article: \(error.localizedDescription)"
            return false
        }

        var article = articles[slot]
        let sentences = ReadingText.chunks(from: capped).count
        // Keep the listener at about the same point in the article.
        article.position = min(article.position * sentences / max(1, article.sentenceCount), max(0, sentences - 1))
        article.characterCount = capped.count
        article.sentenceCount = sentences
        articles[slot] = article
        removeAudio(for: id)
        return true
    }

    func setPosition(_ index: Int, for id: UUID) {
        guard let slot = articles.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(0, index)
        guard articles[slot].position != clamped else { return }

        articles[slot].position = clamped
        articles[slot].finished = nil
        saveIndex()
    }

    func markFinished(_ id: UUID) {
        guard let slot = articles.firstIndex(where: { $0.id == id }) else { return }
        articles[slot].finished = true
        saveIndex()
    }

    // MARK: - Series

    @discardableResult
    func addSeries(named name: String, with articleID: UUID? = nil) -> Series? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let new = Series(name: trimmed, articleIDs: articleID.map { [$0] } ?? [])
        series.append(new)
        saveSeries()
        return new
    }

    func update(_ changed: Series) {
        guard let slot = series.firstIndex(where: { $0.id == changed.id }) else { return }
        series[slot] = changed
        saveSeries()
    }

    func deleteSeries(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where series.indices.contains(index) {
            series.remove(at: index)
        }
        saveSeries()
    }

    /// One folder per article, so the shared file can be named after it.
    func audioURL(for article: Article) -> URL {
        let name = article.displayTitle
            .components(separatedBy: CharacterSet(charactersIn: "/\\:\n"))
            .joined(separator: " ")
            .prefix(60)
        return audioFolder(for: article.id).appendingPathComponent("\(name).m4a")
    }

    func attachAudio(from file: URL, starts: [Double], to id: UUID) throws {
        guard let slot = articles.firstIndex(where: { $0.id == id }) else { return }
        let destination = audioURL(for: articles[slot])
        try FileManager.default.createDirectory(at: audioFolder(for: id), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: file, to: destination)
        articles[slot].audioStarts = starts
        saveIndex()
    }

    func removeAudio(for id: UUID) {
        guard let slot = articles.firstIndex(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: audioFolder(for: id))
        articles[slot].audioStarts = nil
        saveIndex()
    }

    func delete(at offsets: IndexSet) {
        let ids = offsets.compactMap { articles.indices.contains($0) ? articles[$0].id : nil }
        guard !ids.isEmpty else { return }

        for id in ids {
            try? FileManager.default.removeItem(at: bodyURL(for: id))
            try? FileManager.default.removeItem(at: audioFolder(for: id))
        }

        let removed = Set(ids)
        articles.removeAll { removed.contains($0.id) }
        saveIndex()

        for slot in series.indices {
            series[slot].articleIDs.removeAll { removed.contains($0) }
        }
        saveSeries()
    }

    func delete(_ id: UUID) {
        guard let index = articles.firstIndex(where: { $0.id == id }) else { return }
        delete(at: [index])
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return }

        do {
            let data = try Data(contentsOf: indexURL)
            let decoded = try JSONDecoder().decode([Article].self, from: data)
            articles = decoded.sorted { $0.addedAt > $1.addedAt }
        } catch {
            loadError = "The library could not be read: \(error.localizedDescription)"
        }
    }

    private func saveIndex() {
        do {
            let data = try JSONEncoder().encode(articles)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            loadError = "The library could not be saved: \(error.localizedDescription)"
        }
    }

    private func loadSeries() {
        guard FileManager.default.fileExists(atPath: seriesURL.path) else { return }

        do {
            series = try JSONDecoder().decode([Series].self, from: Data(contentsOf: seriesURL))
        } catch {
            // Keep the unreadable file, or the next save would overwrite it.
            let backup = seriesURL.appendingPathExtension("bad")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: seriesURL, to: backup)
            loadError = "Your series could not be read: \(error.localizedDescription)"
        }
    }

    private func saveSeries() {
        do {
            try JSONEncoder().encode(series).write(to: seriesURL, options: .atomic)
        } catch {
            loadError = "Your series could not be saved: \(error.localizedDescription)"
        }
    }

    private func audioFolder(for id: UUID) -> URL {
        audioDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func bodyURL(for id: UUID) -> URL {
        bodiesDirectory.appendingPathComponent("\(id.uuidString).json")
    }

    private static func defaultDirectory() -> URL {
        let manager = FileManager.default
        let base = (try? manager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? manager.temporaryDirectory
        return base.appendingPathComponent("ReadAloud", isDirectory: true)
    }
}
