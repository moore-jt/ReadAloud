import Combine
import Foundation

/// Saves article metadata in a small index and the article text in one file per
/// article, so moving the reading position does not rewrite the whole library.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var articles: [Article] = []
    @Published private(set) var loadError: String?

    private static let maxCharacters = 500_000

    private let indexURL: URL
    private let bodiesDirectory: URL
    private let audioDirectory: URL

    init(directory: URL? = nil) {
        let base = directory ?? Self.defaultDirectory()
        indexURL = base.appendingPathComponent("library.json")
        bodiesDirectory = base.appendingPathComponent("Articles", isDirectory: true)
        audioDirectory = base.appendingPathComponent("Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: bodiesDirectory, withIntermediateDirectories: true)
        load()
    }

    func article(_ id: UUID) -> Article? {
        articles.first { $0.id == id }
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
        let capped = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxCharacters))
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
        return article
    }

    func setPosition(_ index: Int, for id: UUID) {
        guard let slot = articles.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(0, index)
        guard articles[slot].position != clamped else { return }

        articles[slot].position = clamped
        saveIndex()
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
