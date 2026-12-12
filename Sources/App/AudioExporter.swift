import AVFoundation
import KokoroTTS

/// Renders an article one sentence at a time, so listening can start right away,
/// then joins the sentences into one AAC (.m4a) file. Returns the time each
/// sentence starts, which keeps highlighting and tap-to-jump working on it.
enum AudioExporter {
    private static let sampleRate = 24_000.0

    static func export(
        _ chunks: [String],
        to url: URL,
        parts folder: URL,
        splitLongSentences: Bool,
        synthesize: @Sendable (String) async throws -> KokoroAudio,
        playhead: @MainActor @Sendable () -> Int,
        rendered: @MainActor @Sendable (Int, URL?) -> Void
    ) async throws -> [Double] {
        var parts: [Int: URL?] = [:]
        // The listener's position is asked every time, so a jump is served next.
        while let index = ReadingText.nextToRender(from: await playhead(), count: chunks.count, isDone: { parts.index(forKey: $0) != nil }) {
            try Task.checkCancellation()
            var part: URL?
            // A divider such as "* * *" has nothing to say and would fail.
            if chunks[index].contains(where: { $0.isLetter || $0.isNumber }) {
                // The pieces stay in one part, so sentence numbers do not change.
                let pieces = splitLongSentences ? LongSentence.pieces(of: chunks[index]) : [chunks[index]]
                let spoken = pieces.filter { $0.contains { $0.isLetter || $0.isNumber } }
                var samples: [Float] = []
                for (number, piece) in spoken.enumerated() {
                    try Task.checkCancellation()
                    let audio = try await synthesize(piece)
                    samples += LongSentence.trimmingSilence(
                        audio.samples, leading: number > 0, trailing: number < spoken.count - 1
                    )
                }
                let buffer = try KokoroAudio(samples: Loudness.boosted(samples)).makePCMBuffer()
                let file = folder.appendingPathComponent("\(index).caf")
                let writer = try AVAudioFile(forWriting: file, settings: buffer.format.settings)
                try writer.write(from: buffer)
                writer.close()
                part = file
            }
            parts.updateValue(part, forKey: index)
            await rendered(index, part)
        }
        return try join(chunks.indices.map { parts[$0] ?? nil }, to: url)
    }

    private static func join(_ parts: [URL?], to url: URL) throws -> [Double] {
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
        for part in parts {
            try Task.checkCancellation()
            starts.append(Double(frames) / sampleRate)
            guard let part else { continue }
            let input = try AVAudioFile(forReading: part)
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: input.processingFormat,
                frameCapacity: AVAudioFrameCount(input.length)
            ) else { throw CocoaError(.fileReadCorruptFile) }
            try input.read(into: buffer)
            try file.write(from: buffer)
            frames += Int(buffer.frameLength)
        }
        return starts
    }
}
