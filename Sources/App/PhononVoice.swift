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

    private static let voiceKey = "phonon.voice"
    static var savedVoice: String { UserDefaults.standard.string(forKey: voiceKey) ?? "default" }
    static func save(voice: String) { UserDefaults.standard.set(voice, forKey: voiceKey) }

    /// Picker groups by file name prefix. The pack also holds voices for other
    /// languages, which this English model is not offered with.
    private static let groups = [
        (prefix: "default", title: "Standard"),
        (prefix: "en_us_", title: "American English"),
        (prefix: "en_gb_", title: "British English"),
        (prefix: "characters_", title: "Characters")
    ]

    static func sections(of voices: [String]) -> [(title: String, voices: [String])] {
        groups.compactMap { group in
            let members = voices.filter { $0.hasPrefix(group.prefix) }
            return members.isEmpty ? nil : (title: group.title, voices: members)
        }
    }

    static func name(of voice: String) -> String {
        guard voice != "default", let group = groups.first(where: { voice.hasPrefix($0.prefix) })
        else { return "Default" }
        return String(voice.dropFirst(group.prefix.count))
    }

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

    /// The voices in the downloaded pack.
    func voices() async throws -> [String] {
        try await manager.availableVoices()
    }

    /// FluidAudio splits long text itself.
    func synthesize(_ text: String, voice: String) async throws -> [Float] {
        try Task.checkCancellation()
        return try await manager.synthesizeSamples(text: text, voice: voice, seed: Self.seed)
    }
}
