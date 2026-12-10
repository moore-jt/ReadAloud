import AVFoundation
import Combine
import CoreML
import Foundation
import KokoroTTS
import MediaPlayer
import UIKit

/// Owns the voice model, the import hand-offs and sentence-by-sentence
/// playback. Speaking one sentence per request is what makes the highlighted
/// sentence and the saved reading position exact.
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
                return "Voice not loaded"
            case .loading(let step):
                return step
            case .ready:
                return "Voice ready"
            case .failed(let message):
                return "Voice failed: \(message)"
            }
        }
    }

    @Published private(set) var modelState: ModelState = .idle
    @Published private(set) var detail = "Load the voice, then open an article."
    @Published private(set) var handoffDescription = "No article imported yet."
    @Published private(set) var selectedVoice: KokoroVoice = KokoroVoiceStore.saved

    @Published private(set) var articleID: UUID?
    @Published private(set) var chunks: [String] = []
    @Published private(set) var currentIndex = 0 {
        didSet {
            if let articleID { onPositionChange?(articleID, currentIndex) }
        }
    }
    @Published private(set) var isPlaying = false
    @Published private(set) var hasFinished = false
    @Published private(set) var pendingImport: ImportPayload?
    @Published private(set) var export: Export?
    @Published var exportError: String?
    /// Set while the open article plays from its saved file instead of the model.
    @Published private(set) var filePlayer: AVAudioPlayer?
    @Published var speed = UserDefaults.standard.object(forKey: "playback.speed") as? Float ?? 1 {
        didSet {
            sink.rate = speed
            filePlayer?.rate = speed
            UserDefaults.standard.set(speed, forKey: "playback.speed")
        }
    }

    struct Export: Equatable {
        let articleID: UUID
        var progress: Double
    }

    private static let bundleDirectoryName = "KokoroRuntime"

    private static let warmupText = String(
        repeating: "This is a representative sentence for a long article. ",
        count: 8
    )
    private static let testText = "Hello from ReadAloud. Kokoro is running locally on this iPhone, with no server and no cloud voice."

    /// Saves the reading position. Set once by the root view, so it keeps
    /// working while the screen is locked.
    var onPositionChange: ((UUID, Int) -> Void)?

    private var tts: KokoroTTS?
    private var exportTask: Task<Void, Never>?
    private var sentenceStarts: [Double] = []
    private var ticker: AnyCancellable?
    private let fileEnd = FileEndDelegate()
    private var player: StreamingSpeechPlayer?
    private let sink = KeepAliveSpeechSink()
    private var systemObservers: Set<AnyCancellable> = []
    private var articleTitle = ""
    private var retriedIndex: Int?
    private let voiceSelection = VoiceSelection(KokoroVoiceStore.saved.id)
    private var cancellables: Set<AnyCancellable> = []
    private var isLoading = false
    private var isTestPlayback = false

    var isLoadingModel: Bool {
        if case .loading = modelState {
            return true
        }
        return false
    }

    var isReady: Bool {
        modelState == .ready
    }

    /// Saved audio needs no model.
    var canPlay: Bool {
        isReady || filePlayer != nil
    }

    init() {
        sink.rate = speed
        fileEnd.onFinish = { [weak self] in self?.savedAudioFinished() }

        let commands = MPRemoteCommandCenter.shared()
        register(commands.playCommand) { if !$0.isPlaying { $0.play() } }
        register(commands.pauseCommand) { $0.pause() }
        register(commands.togglePlayPauseCommand) { $0.togglePlayback() }
        register(commands.nextTrackCommand) { $0.next() }
        register(commands.previousTrackCommand) { $0.previous() }

        // A phone call or another app taking the audio.
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .began
                else { return }
                self?.pause()
            }
            .store(in: &systemObservers)
    }

    // MARK: - Voice

    func loadModel() {
        guard !isLoading, modelState != .ready else { return }

        isLoading = true
        cancellables.removeAll()
        player = nil
        modelState = .loading("Preparing the voice model")
        detail = "The model ships inside the app, so there is nothing to download."

        Task {
            do {
                guard let bundleURL = Bundle.main.url(
                    forResource: Self.bundleDirectoryName,
                    withExtension: nil
                ) else {
                    throw VoiceBundleError.missing
                }
                let resources = KokoroResourceProvider.directory(
                    bundleURL,
                    compiledModelsDirectory: try Self.compiledModelCacheDirectory()
                )
                // iOS rejects GPU work from a backgrounded app, so keep every
                // stage off it, including the package's Metal "hybrid" generator.
                setenv("KOKORO_HYBRID_GENERATOR", "0", 1)
                let noGPU = KokoroComputePolicy(
                    duration: .cpuOnly,
                    f0ntrain: .cpuAndNeuralEngine,
                    decoderPre: .cpuAndNeuralEngine,
                    generator: .cpuAndNeuralEngine
                )
                let loaded = try await KokoroTTS.load(resources: resources, computePolicy: noGPU)
                let selection = voiceSelection
                let streamer = StreamingSpeechPlayer(synthesize: { text in
                    try await runningMLXOnCPU {
                        try await loaded.synthesize(text, voice: selection.current)
                    }
                }, sink: sink)

                streamer.$state
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] state in
                        self?.playerStateChanged(state)
                    }
                    .store(in: &cancellables)

                player = streamer
                tts = loaded

                modelState = .loading("Warming up the Neural Engine")
                detail = "Running a representative paragraph so the first article sentence is not delayed."
                let warmupText = Self.warmupText
                let warmupVoice = selectedVoice.id
                try await runningMLXOnCPU {
                    try await loaded.prewarm(text: warmupText, voice: warmupVoice)
                    // A made-up word runs each accent's pronunciation network
                    // now. Part of it is built on the GPU, which only works
                    // while the app is on screen.
                    for voice in [KokoroVoiceID.afHeart, KokoroVoiceID("bf_emma")] {
                        _ = try await loaded.synthesize("Zorvexquill.", voice: voice)
                    }
                }

                modelState = .ready
                detail = "Voice ready: \(selectedVoice.name). Kokoro-82M is running entirely on this iPhone."
            } catch {
                modelState = .failed(error.localizedDescription)
                detail = "Model load failed: \(error.localizedDescription)"
            }
            isLoading = false
        }
    }

    // MARK: - Playback

    /// Points the controller at an article. Reloading the same article keeps
    /// the live position, so coming back from another screen does not rewind.
    func prepare(articleID id: UUID, title: String, chunks newChunks: [String], startIndex: Int) {
        if self.articleID == id, self.chunks.count == newChunks.count, !newChunks.isEmpty {
            return
        }

        pause()
        articleID = id
        articleTitle = title
        chunks = newChunks
        currentIndex = newChunks.isEmpty ? 0 : min(max(0, startIndex), newChunks.count - 1)
        hasFinished = false
    }

    /// Plays the article's saved audio. Speaking live crashes the app once the
    /// phone locks, so the reader makes the file first.
    func play() {
        guard filePlayer != nil else { return }
        guard !chunks.isEmpty else { return }

        if hasFinished || currentIndex >= chunks.count {
            currentIndex = 0
        }
        hasFinished = false
        retriedIndex = nil
        speakCurrentChunk()
    }

    func pause() {
        player?.stop()
        sink.shutdown()
        filePlayer?.pause()
        ticker = nil
        isPlaying = false
        isTestPlayback = false
        updateNowPlaying()
    }

    func togglePlayback() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    /// Switches voice without dropping the article. The player asks for the
    /// selected voice on every sentence, so the change lands on the next one;
    /// a sentence already speaking is restarted in the new voice.
    func selectVoice(_ voice: KokoroVoice) {
        guard voice.id != selectedVoice.id else { return }

        let wasPlaying = isPlaying
        pause()
        selectedVoice = voice
        voiceSelection.set(voice.id)
        KokoroVoiceStore.save(voice)

        guard modelState == .ready else { return }
        if wasPlaying {
            speakCurrentChunk()
        } else {
            detail = "Voice set to \(voice.name)."
        }
    }

    func next() {
        guard !chunks.isEmpty else { return }
        let wasPlaying = isPlaying
        currentIndex = min(chunks.count - 1, currentIndex + 1)
        hasFinished = false
        if wasPlaying {
            speakCurrentChunk()
        } else {
            isPlaying = false
        }
    }

    func previous() {
        guard !chunks.isEmpty else { return }
        let wasPlaying = isPlaying
        currentIndex = max(0, currentIndex - 1)
        hasFinished = false
        if wasPlaying {
            speakCurrentChunk()
        } else {
            isPlaying = false
        }
    }

    func seek(to index: Int) {
        guard !chunks.isEmpty else { return }
        let wasPlaying = isPlaying
        currentIndex = min(max(0, index), chunks.count - 1)
        hasFinished = false
        if wasPlaying {
            speakCurrentChunk()
        }
    }

    /// Speaks a fixed sentence without touching the article playback context,
    /// so testing the voice never disables the open reader.
    func playTestSentence() {
        guard let player, modelState == .ready, export == nil else {
            detail = export == nil ? "Load the voice first." : "The voice is busy saving audio."
            return
        }

        pause()
        configureAudioSession()
        isTestPlayback = true
        isPlaying = true
        player.speak(Self.testText)
        detail = "Playing the test sentence in \(selectedVoice.name)."
    }

    private func speakCurrentChunk() {
        guard chunks.indices.contains(currentIndex) else { return }
        if let filePlayer {
            playSavedAudio(filePlayer)
            return
        }
        guard let player, modelState == .ready else { return }
        guard export == nil else {
            isPlaying = false
            detail = "The voice is busy saving audio."
            return
        }

        configureAudioSession()
        isTestPlayback = false
        isPlaying = true
        hasFinished = false
        player.speak(chunks[currentIndex])
        // Output must already be running while the sentence is synthesized.
        // A failure here surfaces again when the audio is enqueued.
        try? sink.start()
        updateNowPlaying()
        detail = "Speaking sentence \(currentIndex + 1) of \(chunks.count)."
    }

    private func playerStateChanged(_ state: StreamingSpeechPlayer.State) {
        // A late "stopped" from the voice must not stop the saved file.
        if filePlayer != nil, !isTestPlayback { return }

        switch state {
        case .speaking:
            isPlaying = true
        case .idle:
            if isTestPlayback {
                isTestPlayback = false
                isPlaying = false
                sink.shutdown()
                detail = "Finished the test sentence."
                return
            }
            guard isPlaying else { return }
            if let error = player?.lastError {
                isPlaying = false
                detail = "Speech error: \(error.localizedDescription)"
                return
            }
            advanceAfterFinish()
        case .stopped:
            if isTestPlayback {
                if let error = player?.lastError {
                    isTestPlayback = false
                    isPlaying = false
                    detail = "Speech error: \(error.localizedDescription)"
                }
                return
            }
            // stop() also runs inside every speak(), so a stopped state only
            // ends the *previous* request. A following .speaking re-arms this.
            guard isPlaying, let error = player?.lastError else {
                isPlaying = false
                return
            }
            // One retry: the first synthesis after locking the phone can fail.
            if retriedIndex != currentIndex {
                retriedIndex = currentIndex
                speakCurrentChunk()
            } else {
                pause()
                detail = "Speech error: \(error.localizedDescription)"
            }
        }
    }

    private func advanceAfterFinish() {
        if currentIndex + 1 < chunks.count {
            currentIndex += 1
            speakCurrentChunk()
        } else {
            isPlaying = false
            hasFinished = true
            sink.shutdown()
            updateNowPlaying()
            detail = "Finished the article."
        }
    }

    // MARK: - Saved audio

    /// Points playback at the article's saved file, or back at the live voice
    /// when there is none. Call after `prepare`.
    func useSavedAudio(_ url: URL?, starts: [Double]?) {
        if filePlayer?.url == url { return }
        pause()
        filePlayer = nil
        guard let url, let starts, starts.count == chunks.count,
              let loaded = try? AVAudioPlayer(contentsOf: url)
        else { return }

        loaded.enableRate = true
        loaded.delegate = fileEnd
        sentenceStarts = starts
        filePlayer = loaded
    }

    func exportAudio(_ article: Article, chunks: [String], into library: LibraryStore) {
        guard let tts, isReady, export == nil, !chunks.isEmpty else { return }
        pause()
        export = Export(articleID: article.id, progress: 0)
        // iOS suspends the work if the screen locks.
        UIApplication.shared.isIdleTimerDisabled = true

        let voice = selectedVoice.id
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(article.id.uuidString).m4a")
        exportTask = Task {
            do {
                let starts = try await AudioExporter.export(
                    chunks,
                    to: temporary,
                    synthesize: { text in
                        // Running the voice off screen crashes the app, so wait.
                        while await MainActor.run(body: { UIApplication.shared.applicationState }) != .active {
                            try await Task.sleep(for: .seconds(1))
                        }
                        return try await runningMLXOnCPU {
                            try await tts.synthesize(text, voice: voice)
                        }
                    },
                    progress: { [weak self] value in self?.export?.progress = value }
                )
                try library.attachAudio(from: temporary, starts: starts, to: article.id)
            } catch {
                if !Task.isCancelled {
                    exportError = "Could not save the audio: \(error.localizedDescription)"
                }
            }
            try? FileManager.default.removeItem(at: temporary)
            export = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    private func playSavedAudio(_ file: AVAudioPlayer) {
        configureAudioSession()
        isTestPlayback = false
        isPlaying = true
        hasFinished = false
        file.currentTime = sentenceStarts[currentIndex]
        file.rate = speed
        file.play()
        updateNowPlaying()
        detail = "Playing saved audio."

        ticker = Timer.publish(every: 0.25, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.followSavedAudio() }
    }

    private func followSavedAudio() {
        guard let filePlayer, filePlayer.isPlaying else { return }
        let now = filePlayer.currentTime + 0.05
        let index = sentenceStarts.lastIndex { $0 <= now } ?? 0
        if index != currentIndex {
            currentIndex = index
            updateNowPlaying()
        }
    }

    private func savedAudioFinished() {
        ticker = nil
        isPlaying = false
        hasFinished = true
        updateNowPlaying()
        detail = "Finished the article."
    }

    // MARK: - Import from Safari

    func handle(url: URL) {
        guard url.scheme == "readaloud" else { return }

        if url.host == "read" {
            fetchArticle(from: url)
            return
        }

        guard url.host == "import" else { return }
        pause()

        let component = url.pathComponents.dropFirst().first ?? ""
        if component == "clipboard" {
            importClipboard()
            return
        }

        let token = component.isEmpty ? (SharedContainer.latestToken() ?? "") : component
        do {
            let payload = try SharedContainer.load(token: token)
            accept(payload, handoff: "App Group handoff")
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

    func importClipboard() {
        pause()

        guard let text = UIPasteboard.general.string?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else {
            detail = "The clipboard was empty. Copy the article text in Safari, then try again."
            handoffDescription = "Manual paste failed"
            return
        }

        accept(
            ImportPayload(title: "Pasted text", text: text, source: "clipboard"),
            handoff: "Manual paste"
        )
    }

    func clearPendingImport() {
        pendingImport = nil
    }

    private func accept(_ payload: ImportPayload, handoff: String) {
        let text = String(payload.trimmedText.prefix(500_000))
        guard !text.isEmpty else {
            detail = "The import was empty. Copy the article text and paste it instead."
            handoffDescription = "Import failed"
            return
        }

        let capped = ImportPayload(
            title: payload.title,
            byline: payload.byline,
            text: text,
            url: payload.url,
            source: payload.source
        )

        handoffDescription = "\(handoff) · \(text.count.formatted()) characters"
        detail = "Imported \(capped.displayTitle)."
        pendingImport = capped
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
        pause()
        detail = "Fetching the article text from its URL…"
        handoffDescription = "URL fetch in progress"

        Task {
            do {
                let article = try await ArticleFetcher.fetch(targetURL)
                accept(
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

    // MARK: - Lock screen

    private func register(_ command: MPRemoteCommand, _ action: @escaping @MainActor (SpeechController) -> Void) {
        command.addTarget { [weak self] _ in
            Task { @MainActor in
                if let self { action(self) }
            }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard !chunks.isEmpty else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: articleTitle,
            MPMediaItemPropertyArtist: "Sentence \(currentIndex + 1) of \(chunks.count)",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
    }

    // MARK: - Audio

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch {
            detail = "Audio session error: \(error.localizedDescription)"
        }
    }

    /// Core ML compiles the bundled models into a writable directory, because
    /// an installed app's own bundle is read-only.
    private static func compiledModelCacheDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appendingPathComponent("KokoroCompiledModels", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableDirectory = directory
        try? mutableDirectory.setResourceValues(values)

        return directory
    }
}

private final class FileEndDelegate: NSObject, AVAudioPlayerDelegate {
    var onFinish: (@MainActor () -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.onFinish?() }
    }
}

/// Holds the selected voice where the streaming player's sendable synthesis
/// closure can read it without hopping to the main actor for every sentence.
private final class VoiceSelection: @unchecked Sendable {
    private let lock = NSLock()
    private var value: KokoroVoiceID

    init(_ voice: KokoroVoiceID) {
        value = voice
    }

    var current: KokoroVoiceID {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ voice: KokoroVoiceID) {
        lock.lock()
        value = voice
        lock.unlock()
    }
}

private enum VoiceBundleError: LocalizedError {
    case missing

    var errorDescription: String? {
        "The KokoroRuntime bundle is missing from the app. Rebuild it with the Kokoro voice bundle workflow."
    }
}
