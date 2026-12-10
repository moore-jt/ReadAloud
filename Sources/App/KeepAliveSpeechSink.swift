import AVFoundation
import KokoroTTS

/// Audio output that stays running between sentences. The package's own sink
/// stops the engine after every request, and a backgrounded app that is not
/// producing audio gets suspended before the next sentence is ready.
@MainActor
final class KeepAliveSpeechSink: SpeechPlaybackSink {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()

    func start() throws {
        if node.engine == nil {
            engine.attach(node)
            // Kokoro produces 24 kHz mono.
            engine.connect(node, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        }
        if !engine.isRunning { try engine.start() }
    }

    func enqueue(_ audio: KokoroAudio, played: @escaping @MainActor @Sendable () -> Void) throws {
        guard audio.sampleRate == 24_000, !audio.samples.isEmpty else { throw KokoroError.invalidAudioOutput }
        let buffer = try audio.makePCMBuffer()
        try start()
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable _ in
            Task { @MainActor in played() }
        }
        if !node.isPlaying { node.play() }
    }

    /// Drops queued audio but leaves the engine running.
    func stop() {
        if node.engine != nil {
            node.stop()
            node.reset()
        }
    }

    /// For a real pause or the end of an article.
    func shutdown() {
        stop()
        engine.stop()
    }
}
