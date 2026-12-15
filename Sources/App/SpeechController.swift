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
    @Published private(set) var engine = VoiceEngine.saved
    @Published private(set) var phononVoice = PhononVoice.savedVoice
    /// Filled when Phonon loads.
    @Published private(set) var phononVoices: [String] = []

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
    /// The running export was started to get a series ready, not by the user.
    @Published private(set) var isAutoExport = false
    /// The series being played through, if any.
    @Published private(set) var seriesID: UUID?
    @Published var exportError: String?
    /// Set while the open article plays from its saved file instead of the model.
    @Published private(set) var filePlayer: AVAudioPlayer?
    @Published var speed = UserDefaults.standard.object(forKey: "playback.speed") as? Float ?? 1 {
        didSet {
            sink.rate = speed
            filePlayer?.rate = speed
            sentencePlayer?.rate = speed
            UserDefaults.standard.set(speed, forKey: "playback.speed")
            // The lock screen bar advances at this rate.
            if articleID != nil { updateNowPlaying() }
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
    private static let testText = "Hello from Lectern. This voice is running on your iPhone, with no server and no cloud voice."

    /// Saves the reading position. Set once by the root view, so it keeps
    /// working while the screen is locked.
    var onPositionChange: ((UUID, Int) -> Void)?
    /// An article played to its end. Set by the root view, like the above.
    var onFinished: ((UUID) -> Void)?
    private weak var seriesLibrary: LibraryStore?

    private var tts: KokoroTTS?
    private var testAudioSeconds = 0.0
    private var testComputeSeconds = 0.0
    /// The loaded model, whichever it is.
    private var synthesize: (@Sendable (String) async throws -> KokoroAudio)?
    private var exportTask: Task<Void, Never>?
    /// Cancelled or failed exports that must not restart by themselves.
    private var skippedExports: Set<UUID> = []
    /// Sentences the running export has finished. nil means nothing to say.
    private var readySentences: [Int: URL?] = [:]
    private var sentencePlayer: AVAudioPlayer?
    private var sentenceStarts: [Double] = []
    private var ticker: AnyCancellable?
    private let fileEnd = FileEndDelegate()
    private var player: StreamingSpeechPlayer?
    private let sink = KeepAliveSpeechSink()
    private var systemObservers: Set<AnyCancellable> = []
    private var articleTitle = ""
    private let voiceSelection = VoiceSelection(KokoroVoiceStore.saved.id)
    private let phononSelection = VoiceSelection(PhononVoice.savedVoice)
    private var phonon: PhononVoice?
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

    /// The loaded article is playing, or has audio ready to resume.
    var holdsAudio: Bool {
        isPlaying || filePlayer != nil || (export != nil && export?.articleID == articleID)
    }

    /// Saved audio needs no model.
    var canPlay: Bool {
        isReady || filePlayer != nil
    }

    init() {
        sink.rate = speed
        // Left on the phone by the Chatterbox trial, about 710 MB.
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.removeItem(at: support.appendingPathComponent("fluidaudio/Models/chatterbox-nano"))
        }
        fileEnd.onFinish = { [weak self] finished in
            guard let self else { return }
            if finished === self.filePlayer {
                self.savedAudioFinished()
            } else if finished === self.sentencePlayer, self.isPlaying {
                self.advanceAfterFinish()
            }
        }

        let commands = MPRemoteCommandCenter.shared()
        register(commands.playCommand) { if !$0.isPlaying { $0.play() } }
        register(commands.pauseCommand) { $0.pause() }
        register(commands.togglePlayPauseCommand) { $0.togglePlayback() }
        register(commands.nextTrackCommand) { $0.next() }
        register(commands.previousTrackCommand) { $0.previous() }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(toTime: time) }
            return .success
        }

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

    /// Frees the current model and loads the other one.
    func selectEngine(_ new: VoiceEngine) {
        guard new != engine, !isLoading, export == nil || isAutoExport else { return }
        stopAutoExport()
        pause()
        player = nil
        synthesize = nil
        tts = nil
        phonon = nil
        cancellables.removeAll()
        engine = new
        UserDefaults.standard.set(new.rawValue, forKey: VoiceEngine.key)
        modelState = .idle
        detail = "Load the voice, then open an article."
        loadModel()
    }

    /// `requested` is true only when the user tapped the button. Phonon
    /// never loads by itself: it is a large download, and if it crashes, the
    /// app must still open so that the voice can be switched back.
    func loadModel(requested: Bool = false) {
        guard !isLoading, modelState != .ready else { return }
        if engine == .phonon {
            loadPhonon(requested: requested)
            return
        }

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
                tts = loaded
                use { text in
                    try await runningMLXOnCPU {
                        try await loaded.synthesize(text, voice: selection.current)
                    }
                }

                modelState = .loading("Warming up the Neural Engine")
                detail = "Running a representative paragraph so the first article sentence is not delayed."
                let warmupText = Self.warmupText
                let warmupVoice = selectedVoice.id
                try await runningMLXOnCPU {
                    try await loaded.prewarm(text: warmupText, voice: warmupVoice)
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

    private func loadPhonon(requested: Bool) {
        guard requested else {
            detail = PhononVoice.isDownloaded
                ? "Tap Load voice to use Phonon."
                : "Phonon needs a one-time download of about 170 MB."
            return
        }

        isLoading = true
        modelState = .loading("Preparing Phonon")
        detail = PhononVoice.isDownloaded
            ? "Loading the model."
            : "Downloading about 170 MB. Keep Lectern open."
        UIApplication.shared.isIdleTimerDisabled = true
        let started = Date()

        Task {
            do {
                let voice = try await PhononVoice.load { [weak self] fraction in
                    Task { @MainActor in
                        guard let self, self.isLoading else { return }
                        self.modelState = .loading("Preparing Phonon, \(Int(fraction * 100))%")
                    }
                }
                phononVoices = try await voice.voices()
                if !phononVoices.contains(phononVoice) { setPhononVoice("default") }
                phonon = voice
                let selection = phononSelection
                use { KokoroAudio(samples: try await voice.synthesize($0, voice: selection.current)) }
                modelState = .ready
                detail = "Voice ready after \(Self.seconds(Date().timeIntervalSince(started))), including any download."
            } catch {
                modelState = .failed(error.localizedDescription)
                detail = "Model load failed: \(error.localizedDescription)"
            }
            isLoading = false
            UIApplication.shared.isIdleTimerDisabled = export != nil
        }
    }

    private static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " s"
    }

    /// Hands a loaded model to the test sentence player and to export.
    private func use(_ model: @escaping @Sendable (String) async throws -> KokoroAudio) {
        // Timed here, so the test sentence shows how fast the voice is.
        let streamer = StreamingSpeechPlayer(synthesize: { [weak self] text in
            let started = Date()
            let audio = try await model(text)
            let spent = Date().timeIntervalSince(started)
            await MainActor.run { [weak self] in
                self?.testAudioSeconds += Double(audio.samples.count) / 24_000
                self?.testComputeSeconds += spent
            }
            return audio
        }, sink: sink)
        streamer.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.playerStateChanged(state)
            }
            .store(in: &cancellables)
        player = streamer
        synthesize = model
    }

    // MARK: - Playback

    /// Points the controller at an article. Reloading the same article keeps
    /// the live position, so coming back from another screen does not rewind.
    func prepare(articleID id: UUID, title: String, chunks newChunks: [String], startIndex: Int) {
        if self.articleID == id, self.chunks.count == newChunks.count, !newChunks.isEmpty {
            return
        }

        pause()
        // Opening some other article leaves the series.
        seriesID = nil
        articleID = id
        articleTitle = title
        chunks = newChunks
        currentIndex = newChunks.isEmpty ? 0 : min(max(0, startIndex), newChunks.count - 1)
        hasFinished = false
    }

    /// Plays rendered audio: the saved file, or the sentences finished so far.
    /// Speaking live crashes the app once the phone locks.
    func play() {
        guard filePlayer != nil || (export != nil && export?.articleID == articleID) else { return }
        guard !chunks.isEmpty else { return }

        if hasFinished || currentIndex >= chunks.count {
            currentIndex = 0
        }
        hasFinished = false
        speakCurrentChunk()
    }

    func pause() {
        player?.stop()
        sink.shutdown()
        filePlayer?.pause()
        sentencePlayer?.stop()
        sentencePlayer = nil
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
        changeVoice(to: voice.name) {
            selectedVoice = voice
            voiceSelection.set(voice.id)
            KokoroVoiceStore.save(voice)
        }
    }

    func selectPhononVoice(_ voice: String) {
        guard voice != phononVoice else { return }
        changeVoice(to: PhononVoice.name(of: voice)) { setPhononVoice(voice) }
    }

    private func setPhononVoice(_ voice: String) {
        phononVoice = voice
        phononSelection.set(voice)
        PhononVoice.save(voice: voice)
    }

    private func changeVoice(to name: String, _ change: () -> Void) {
        let wasPlaying = isPlaying
        pause()
        change()

        guard modelState == .ready else { return }
        if wasPlaying {
            speakCurrentChunk()
        } else {
            detail = "Voice set to \(name)."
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
            cueSavedAudio()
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
            cueSavedAudio()
        }
    }

    func seek(to index: Int) {
        guard !chunks.isEmpty else { return }
        let wasPlaying = isPlaying
        currentIndex = min(max(0, index), chunks.count - 1)
        hasFinished = false
        if wasPlaying {
            speakCurrentChunk()
        } else {
            cueSavedAudio()
        }
    }

    /// A drag on the lock screen bar. While paused it snaps to the start of
    /// the sentence, which is where Play resumes.
    private func seek(toTime time: Double) {
        guard let filePlayer, !chunks.isEmpty, sentenceStarts.count == chunks.count else { return }
        let target = min(max(0, time), filePlayer.duration)
        currentIndex = sentenceStarts.lastIndex { $0 <= target } ?? 0
        hasFinished = false
        if isPlaying {
            playSavedAudio(filePlayer, offset: max(0, target - sentenceStarts[currentIndex]))
        } else {
            cueSavedAudio()
        }
    }

    /// Moves the paused file to the current sentence, so the lock screen shows it.
    private func cueSavedAudio() {
        guard let filePlayer, sentenceStarts.indices.contains(currentIndex) else { return }
        filePlayer.currentTime = sentenceStarts[currentIndex]
        updateNowPlaying()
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
        testAudioSeconds = 0
        testComputeSeconds = 0
        player.speak(Self.testText)
        let name = engine == .kokoro ? selectedVoice.name : PhononVoice.name(of: phononVoice)
        detail = "Playing the test sentence in \(name)."
    }

    private func speakCurrentChunk() {
        guard chunks.indices.contains(currentIndex) else { return }
        if let filePlayer {
            playSavedAudio(filePlayer)
        } else {
            playReadySentence()
        }
    }

    /// Plays the current sentence while the export is still running. If it is
    /// not ready yet, playback waits and the export calls back here.
    private func playReadySentence() {
        sentencePlayer?.stop()
        sentencePlayer = nil
        guard export != nil, export?.articleID == articleID else {
            isPlaying = false
            return
        }

        // Someone is listening now, so other requests must not cancel it.
        isAutoExport = false
        configureAudioSession()
        isTestPlayback = false
        isPlaying = true
        hasFinished = false
        updateNowPlaying()

        guard let ready = readySentences[currentIndex] else {
            detail = "Preparing sentence \(currentIndex + 1) of \(chunks.count)."
            return
        }
        guard let url = ready, let next = try? AVAudioPlayer(contentsOf: url) else {
            advanceAfterFinish()
            return
        }
        next.enableRate = true
        next.rate = speed
        next.delegate = fileEnd
        sentencePlayer = next
        next.play()
        detail = "Speaking sentence \(currentIndex + 1) of \(chunks.count)."
    }

    /// The live voice only speaks the test sentence.
    private func playerStateChanged(_ state: StreamingSpeechPlayer.State) {
        guard isTestPlayback else { return }

        switch state {
        case .speaking:
            isPlaying = true
        case .idle:
            isTestPlayback = false
            isPlaying = false
            sink.shutdown()
            detail = "Finished the test sentence: \(Self.seconds(testAudioSeconds)) of audio made in \(Self.seconds(testComputeSeconds))."
        case .stopped:
            if let error = player?.lastError {
                isTestPlayback = false
                isPlaying = false
                detail = "Speech error: \(error.localizedDescription)"
            }
        }
    }

    private func advanceAfterFinish() {
        if currentIndex + 1 < chunks.count {
            currentIndex += 1
            speakCurrentChunk()
        } else {
            sentencePlayer = nil
            isPlaying = false
            hasFinished = true
            updateNowPlaying()
            detail = "Finished the article."
            if let articleID { onFinished?(articleID) }
        }
    }

    // MARK: - Saved audio

    /// Points playback at the article's saved file, or back at the live voice
    /// when there is none. Call after `prepare`.
    func useSavedAudio(_ url: URL?, starts: [Double]?) {
        if filePlayer?.url == url { return }
        // The export can finish mid-sentence; carry on from the same spot.
        let wasPlaying = isPlaying
        let offset = sentencePlayer?.currentTime ?? 0
        pause()
        filePlayer = nil
        guard let url, let starts, starts.count == chunks.count,
              let loaded = try? AVAudioPlayer(contentsOf: url)
        else { return }

        loaded.enableRate = true
        loaded.delegate = fileEnd
        sentenceStarts = starts
        filePlayer = loaded
        if wasPlaying {
            playSavedAudio(loaded, offset: offset)
        } else if sentenceStarts.indices.contains(currentIndex) {
            loaded.currentTime = sentenceStarts[currentIndex]
        }
    }

    func exportAudio(
        _ article: Article,
        chunks: [String],
        into library: LibraryStore,
        auto: Bool = false,
        thenPlay: Bool = false
    ) {
        // Asking for the article already being prepared keeps its progress.
        if !auto, isAutoExport, export?.articleID == article.id {
            isAutoExport = false
            if thenPlay { play() }
            return
        }
        // The user's request goes ahead of series preparation.
        if !auto, let running = stopAutoExport() {
            Task {
                await running.value
                exportAudio(article, chunks: chunks, into: library, thenPlay: thenPlay)
            }
            return
        }
        guard var model = synthesize, isReady, export == nil, !chunks.isEmpty else { return }
        // The voice chosen now is kept for the whole article, even if the
        // picker changes during the export.
        if engine == .kokoro, let tts {
            let voice = selectedVoice.id
            model = { text in try await runningMLXOnCPU { try await tts.synthesize(text, voice: voice) } }
        } else if engine == .phonon, let phonon {
            let voice = phononVoice
            model = { KokoroAudio(samples: try await phonon.synthesize($0, voice: voice)) }
        }
        let speak = model
        isAutoExport = auto
        // Saving some other article leaves the current one playing.
        if articleID == article.id || isTestPlayback { pause() }
        readySentences = [:]
        export = Export(articleID: article.id, progress: 0)
        // iOS suspends the work if the screen locks.
        UIApplication.shared.isIdleTimerDisabled = true

        let splitLongSentences = UserDefaults.standard.bool(forKey: "splitLongSentences")
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(article.id.uuidString).m4a")
        let parts = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(article.id.uuidString)-parts", isDirectory: true)
        exportTask = Task {
            do {
                try FileManager.default.createDirectory(at: parts, withIntermediateDirectories: true)
                let starts = try await AudioExporter.export(
                    chunks,
                    to: temporary,
                    parts: parts,
                    splitLongSentences: splitLongSentences,
                    synthesize: { text in
                        var failures = 0
                        while true {
                            // Running the voice off screen crashes the app, so wait.
                            while await MainActor.run(body: { UIApplication.shared.applicationState }) != .active {
                                try await Task.sleep(for: .seconds(1))
                            }
                            do {
                                return try await speak(text)
                            } catch {
                                // Locking the phone mid-sentence can fail it,
                                // so try the sentence again.
                                failures += 1
                                if failures > 2 || Task.isCancelled { throw error }
                                try await Task.sleep(for: .seconds(1))
                            }
                        }
                    },
                    playhead: { [weak self] in
                        guard let self, self.articleID == article.id else { return 0 }
                        return self.currentIndex
                    },
                    rendered: { [weak self] index, url in self?.sentenceReady(index, url, of: chunks.count) }
                )
                try library.attachAudio(from: temporary, starts: starts, to: article.id)
                if articleID == article.id {
                    useSavedAudio(library.audioURL(for: article), starts: starts)
                }
            } catch {
                if articleID == article.id { pause() }
                if !Task.isCancelled {
                    skippedExports.insert(article.id)
                    exportError = "Could not save the audio: \(error.localizedDescription)"
                }
            }
            try? FileManager.default.removeItem(at: temporary)
            try? FileManager.default.removeItem(at: parts)
            readySentences = [:]
            export = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
        // Playback starts as soon as the first sentence is ready.
        if thenPlay, articleID == article.id { play() }
    }

    func cancelExport() {
        if let id = export?.articleID { skippedExports.insert(id) }
        if export?.articleID == articleID { pause() }
        exportTask?.cancel()
    }

    private func sentenceReady(_ index: Int, _ url: URL?, of total: Int) {
        readySentences.updateValue(url, forKey: index)
        export?.progress = Double(readySentences.count) / Double(total)
        // Playback was waiting for this one.
        if isPlaying, sentencePlayer == nil, index == currentIndex, export?.articleID == articleID {
            playReadySentence()
        }
    }

    private func playSavedAudio(_ file: AVAudioPlayer, offset: Double = 0) {
        configureAudioSession()
        isTestPlayback = false
        isPlaying = true
        hasFinished = false
        file.currentTime = sentenceStarts[currentIndex] + offset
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
        if let articleID { onFinished?(articleID) }
    }

    // MARK: - Series

    /// Plays a series from the given article, or from the first unfinished one.
    func play(_ series: Series, from start: UUID? = nil, in library: LibraryStore) {
        let id = start
            ?? series.next(after: nil) { library.isReadyToPlay($0) }
            // Everything has been heard, so start over.
            ?? series.next(after: nil) { library.article($0)?.audioStarts != nil }
        guard let id, let article = library.article(id), article.audioStarts != nil else { return }
        seriesLibrary = library

        let chunks = ReadingText.chunks(from: library.text(for: article))
        pause()
        prepare(
            articleID: id,
            title: article.displayTitle,
            chunks: chunks,
            startIndex: article.isFinished ? 0 : article.position
        )
        seriesID = series.id
        useSavedAudio(library.audioURL(for: article), starts: article.audioStarts)
        if article.isFinished { currentIndex = 0 }
        play()
    }

    /// Moves a series on and applies the delete setting. Returns the article
    /// that started playing, if any. Runs with the screen locked.
    func finish(_ id: UUID, in library: LibraryStore) -> UUID? {
        library.markFinished(id)

        var next: UUID?
        // Any article in a series moves on, however it was started, and a next
        // article that was heard before plays again.
        if let series = series(holding: id, preferring: seriesID, in: library),
           let upNext = series.next(after: id, where: { library.article($0)?.audioStarts != nil }) {
            play(series, from: upNext, in: library)
            next = upNext
        }

        if UserDefaults.standard.bool(forKey: "deleteFinished") {
            if export?.articleID == id { cancelExport() }
            forget(id)
            library.delete(id)
        }
        return next
    }

    /// Puts the loaded article in its series, preferring the one it was opened from.
    func join(_ preferred: UUID?, in library: LibraryStore) {
        guard let articleID, let found = series(holding: articleID, preferring: preferred, in: library)
        else { return }
        seriesLibrary = library
        seriesID = found.id
    }

    /// An article can be in several series: the preferred one, else the one
    /// already playing, else the first.
    private func series(holding id: UUID, preferring preferred: UUID?, in library: LibraryStore) -> Series? {
        let holding = library.series.filter { $0.articleIDs.contains(id) }
        return holding.first { $0.id == preferred }
            ?? holding.first { $0.id == seriesID }
            ?? holding.first
    }

    /// Drops the article from the player, if it is the one loaded.
    func forget(_ id: UUID) {
        if articleID == id { unload() }
    }

    private func unload() {
        pause()
        filePlayer = nil
        articleID = nil
        seriesID = nil
        chunks = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// Saves audio for the next series article that lacks it. Does nothing
    /// while the voice is busy, and stops if the setting is off.
    func prepareSeriesAudio(in library: LibraryStore, unless busy: Bool) {
        guard UserDefaults.standard.object(forKey: "prepareSeriesAudio") as? Bool ?? true else {
            stopAutoExport()
            return
        }
        guard !busy, isReady, export == nil, !isTestPlayback,
              UIApplication.shared.applicationState == .active
        else { return }

        for id in library.series.flatMap(\.articleIDs) where !skippedExports.contains(id) {
            guard let article = library.article(id), article.audioStarts == nil, !article.isFinished
            else { continue }
            let chunks = ReadingText.chunks(from: library.text(for: article))
            if chunks.isEmpty { continue }
            exportAudio(article, chunks: chunks, into: library, auto: true)
            return
        }
    }

    /// Frees the voice for something the user asked for. The series article is
    /// picked up again later. Returns the task to wait on, if one was stopped.
    @discardableResult
    func stopAutoExport() -> Task<Void, Never>? {
        guard isAutoExport, export != nil else { return nil }
        if export?.articleID == articleID { pause() }
        exportTask?.cancel()
        return exportTask
    }

    // MARK: - Import from Safari

    func handle(url: URL) {
        guard url.scheme == "readaloud" else { return }

        if url.host == "read" {
            fetchArticle(from: url)
            return
        }

        guard url.host == "import" else { return }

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

    /// Saves and opens a page the reader's web view browsed to.
    func open(_ payload: ImportPayload) {
        accept(payload, handoff: "Web page")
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

    /// "Series name · 2 of 5" while playing through a series.
    var seriesLabel: String? {
        guard let articleID, let series = seriesLibrary?.series.first(where: { $0.id == seriesID }),
              let index = series.articleIDs.firstIndex(of: articleID)
        else { return nil }
        return "\(series.name) · \(index + 1) of \(series.articleIDs.count)"
    }

    private func updateNowPlaying() {
        guard !chunks.isEmpty else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: articleTitle,
            MPMediaItemPropertyArtist: seriesLabel ?? "Sentence \(currentIndex + 1) of \(chunks.count)",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(speed) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        info[MPMediaItemPropertyArtwork] = Self.artwork
        // Without a saved file the total length is unknown, so no progress bar.
        if let filePlayer {
            info[MPMediaItemPropertyPlaybackDuration] = filePlayer.duration
            // A finished player rewinds itself to zero.
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = hasFinished ? filePlayer.duration : filePlayer.currentTime
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private static let artwork = makeArtwork()

    /// Not main-actor isolated: the system asks for the image on its own queue.
    private nonisolated static func makeArtwork() -> MPMediaItemArtwork? {
        guard let image = UIImage(named: "NowPlayingArt") else { return nil }
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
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
    var onFinish: (@MainActor (AVAudioPlayer) -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.onFinish?(player) }
    }
}

/// Holds the selected voice where the streaming player's sendable synthesis
/// closure can read it without hopping to the main actor for every sentence.
private final class VoiceSelection<Voice>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Voice

    init(_ voice: Voice) {
        value = voice
    }

    var current: Voice {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ voice: Voice) {
        lock.lock()
        value = voice
        lock.unlock()
    }
}

/// Which voice model reads. Kokoro ships in the app; Phonon is downloaded.
enum VoiceEngine: String, CaseIterable {
    case kokoro, phonon

    static let key = "voice.engine"
    static var saved: VoiceEngine {
        VoiceEngine(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .kokoro
    }

    var name: String {
        self == .kokoro ? "Kokoro-82M" : "Phonon 31M (beta)"
    }
}

private enum VoiceBundleError: LocalizedError {
    case missing

    var errorDescription: String? {
        "The KokoroRuntime bundle is missing from the app. Rebuild it with the Kokoro voice bundle workflow."
    }
}
