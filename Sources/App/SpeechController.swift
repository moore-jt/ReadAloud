import AVFoundation
import Combine
import Foundation
import KokoroTTS
import UIKit

@MainActor
final class SpeechController: ObservableObject {
    enum ModelState: Equatable {
        case idle
        case loading(String)
        case ready
        case failed(String)

        var label: String {
            switch self {
            case .idle:
                return "Not loaded"
            case .loading(let step):
                return step
            case .ready:
                return "Ready"
            case .failed(let message):
                return "Failed: \(message)"
            }
        }
    }

    @Published private(set) var modelState: ModelState = .idle
    @Published private(set) var detail = "Load the voice, then import an article from Safari."
    @Published private(set) var isSpeaking = false
    @Published private(set) var importedTitle: String?
    @Published private(set) var importedText = ""
    @Published private(set) var handoffDescription = "No article imported yet."

    private static let warmupText = String(
        repeating: "This is a representative sentence for a long article. ",
        count: 8
    )

    private var player: StreamingSpeechPlayer?
    private var cancellables: Set<AnyCancellable> = []
    private var isLoading = false

    var canSpeakImported: Bool {
        modelState == .ready && !importedText.isEmpty
    }

    var isLoadingModel: Bool {
        if case .loading = modelState {
            return true
        }
        return false
    }

    func loadModel() {
        guard !isLoading, modelState != .ready else { return }

        isLoading = true
        modelState = .loading("Downloading / verifying the voice model")
        detail = "First run downloads about 210 MB from Hugging Face. Keep the app open."

        Task {
            do {
                let cacheDirectory = try Self.modelCacheDirectory()
                let resources = try await KokoroResourceProvider.huggingFace(
                    cacheDirectory: cacheDirectory
                )
                let loaded = try await KokoroTTS.load(resources: resources)
                let streamer = StreamingSpeechPlayer(tts: loaded, voice: .afHeart)

                streamer.objectWillChange
                    .receive(on: RunLoop.main)
                    .sink { [weak self] _ in
                        guard let self, let player = self.player else { return }
                        self.isSpeaking = player.state == .speaking
                        if player.state == .stopped, let error = player.lastError {
                            self.detail = "Speech error: \(error.localizedDescription)"
                        }
                    }
                    .store(in: &cancellables)

                player = streamer

                modelState = .loading("Warming up the Neural Engine")
                detail = "Running a representative paragraph so the first article sentence is not delayed."
                try await loaded.prewarm(text: Self.warmupText, voice: .afHeart)

                modelState = .ready
                detail = "Voice ready. Kokoro-82M is running entirely on this iPhone."
            } catch {
                modelState = .failed(error.localizedDescription)
                detail = "Model load failed: \(error.localizedDescription)"
            }
            isLoading = false
        }
    }

    func speakTestSentence() {
        speak("Hello from ReadAloud. Kokoro is running locally on this iPhone, with no server and no cloud voice.")
    }

    func speakImportedArticle() {
        speak(importedText)
    }

    func stop() {
        player?.stop()
        isSpeaking = false
        detail = "Stopped."
    }

    func handle(url: URL) {
        guard url.scheme == "readaloud" else { return }

        if url.host == "read" {
            fetchArticle(from: url)
            return
        }

        guard url.host == "import" else { return }
        player?.stop()

        let component = url.pathComponents.dropFirst().first ?? ""
        if component == "clipboard" {
            importClipboard()
            return
        }

        let token = component.isEmpty ? (SharedContainer.latestToken() ?? "") : component
        do {
            let payload = try SharedContainer.load(token: token)
            apply(payload, handoff: "App Group handoff")
        } catch {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if let page = components?.queryItems?.first(where: { $0.name == "url" })?.value,
               let pageURL = URL(string: page) {
                fetchPage(pageURL)
            } else {
                detail = "Import failed: \(error.localizedDescription)"
                handoffDescription = "Handoff failed"
            }
        }
    }

    private func fetchArticle(from url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let target = components.queryItems?.first(where: { $0.name == "url" })?.value,
              let targetURL = URL(string: target)
        else {
            detail = "The URL fallback did not include a valid page URL."
            handoffDescription = "URL fetch failed"
            return
        }

        fetchPage(targetURL)
    }

    private func fetchPage(_ targetURL: URL) {
        player?.stop()
        detail = "Fetching the article text from its URL…"
        handoffDescription = "URL fetch in progress"

        Task {
            do {
                let article = try await ArticleFetcher.fetch(targetURL)
                apply(
                    ImportPayload(
                        title: article.title,
                        text: article.text,
                        url: targetURL.absoluteString,
                        source: "url"
                    ),
                    handoff: "URL fetch"
                )
            } catch {
                detail = "URL fetch failed: \(error.localizedDescription). Copy the article text and use Paste text from clipboard."
                handoffDescription = "URL fetch failed"
            }
        }
    }

    private func speak(_ text: String) {
        guard let player, modelState == .ready else { return }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        configureAudioSession()
        player.speak(trimmed)
        detail = "Speaking \(trimmed.count) characters."
    }

    func importClipboard() {
        player?.stop()

        guard let text = UIPasteboard.general.string?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else {
            detail = "The clipboard was empty. Copy the article text in Safari, then try again."
            handoffDescription = "Manual paste failed"
            return
        }

        importedTitle = "Clipboard import"
        importedText = String(text.prefix(500_000))
        handoffDescription = "Manual paste (\(importedText.count) characters)"
        detail = "Imported from the clipboard. Tap Speak imported article."
    }

    private func apply(_ payload: ImportPayload, handoff: String) {
        let text = String(payload.trimmedText.prefix(500_000))
        guard !text.isEmpty else {
            detail = "The extension sent an empty article."
            handoffDescription = "Handoff failed"
            return
        }

        importedTitle = payload.displayTitle
        importedText = text
        handoffDescription = "\(handoff) (\(text.count) characters)"
        detail = "Imported \(payload.displayTitle). Tap Speak imported article."
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch {
            detail = "Audio session error: \(error.localizedDescription)"
        }
    }

    private static func modelCacheDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appendingPathComponent("KokoroModels", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableDirectory = directory
        try? mutableDirectory.setResourceValues(values)

        return directory
    }
}
