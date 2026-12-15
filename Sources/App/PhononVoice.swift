import FluidAudio
import Foundation

/// Gradium's Phonon 31M (Core ML, via FluidAudio) as a second voice model. It
/// hands back 24 kHz samples, the same as Kokoro, and runs on the CPU and Neural
/// Engine only. FluidAudio is imported only here and KokoroTTS is not, because
/// their type names can clash.
struct PhononVoice: Sendable {
    private static let downloadedKey = "phonon.downloaded"
    /// The same take every time, so the voice does not drift between sentences.
    private static let seed: UInt64 = 42

    static var isDownloaded: Bool { UserDefaults.standard.bool(forKey: downloadedKey) }

    private let manager = PocketTtsSmallManager(model: .phonon31m)

    /// Downloads the model on first use (about 170 MB), then loads it.
    static func load(progress: @escaping @Sendable (Double) -> Void) async throws -> PhononVoice {
        let voice = PhononVoice()
        try await voice.manager.initialize(progressHandler: { progress($0.fractionCompleted) })
        UserDefaults.standard.set(true, forKey: downloadedKey)

        // Too big to be worth backing up, and it can be downloaded again.
        var directory = try TtsCacheDirectory.ensure()
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        return voice
    }

    /// FluidAudio splits long text itself.
    func synthesize(_ text: String) async throws -> [Float] {
        try Task.checkCancellation()
        return try await manager.synthesizeSamples(text: text, seed: Self.seed)
    }
}
