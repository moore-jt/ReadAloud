import AVFoundation
import KokoroTTS

/// Writes an article to one AAC (.m4a) file and returns the time each sentence
/// starts, which keeps highlighting and tap-to-jump working on the saved file.
enum AudioExporter {
    private static let sampleRate = 24_000.0

    static func export(
        _ chunks: [String],
        to url: URL,
        synthesize: @Sendable (String) async throws -> KokoroAudio,
        progress: @MainActor @Sendable (Double) -> Void
    ) async throws -> [Double] {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 48_000
        ])
        // The m4a is only playable once the file is closed.
        defer { file.close() }

        var starts: [Double] = []
        var frames = 0
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            starts.append(Double(frames) / sampleRate)
            // A divider such as "* * *" has nothing to say and would fail.
            if chunk.contains(where: { $0.isLetter || $0.isNumber }) {
                let audio = try await synthesize(chunk)
                try file.write(from: audio.makePCMBuffer())
                frames += audio.samples.count
            }
            await progress(Double(index + 1) / Double(chunks.count))
        }
        return starts
    }
}
