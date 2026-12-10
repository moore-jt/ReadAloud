import Foundation
import KokoroTTS

/// One voice the bundled Kokoro runtime ships and the picker can select.
///
/// The pinned SDK accepts only the English prefixes `af`, `am`, `bf` and `bm`;
/// every other Kokoro voice (`jf_`, `zm_`, `ef_`, …) is rejected with
/// `unsupportedVoice`, so this catalogue stops at the 28 English voices.
struct KokoroVoice: Identifiable, Hashable {
    enum Accent: Hashable {
        case american
        case british

        var label: String {
            self == .american ? "American English" : "British English"
        }
    }

    enum Gender: Hashable {
        case female
        case male

        var label: String {
            self == .female ? "Female" : "Male"
        }
    }

    let id: KokoroVoiceID
    let name: String
    let accent: Accent
    let gender: Gender

    var sectionTitle: String {
        "\(accent.label) · \(gender.label)"
    }
}

extension KokoroVoice {
    /// Every English voice in the Kokoro full profile, in the order the model
    /// manifest lists them.
    static let catalog: [KokoroVoice] = [
        make("af_alloy", "Alloy", .female),
        make("af_aoede", "Aoede", .female),
        make("af_bella", "Bella", .female),
        make("af_heart", "Heart", .female),
        make("af_jessica", "Jessica", .female),
        make("af_kore", "Kore", .female),
        make("af_nicole", "Nicole", .female),
        make("af_nova", "Nova", .female),
        make("af_river", "River", .female),
        make("af_sarah", "Sarah", .female),
        make("af_sky", "Sky", .female),
        make("am_adam", "Adam", .male),
        make("am_echo", "Echo", .male),
        make("am_eric", "Eric", .male),
        make("am_fenrir", "Fenrir", .male),
        make("am_liam", "Liam", .male),
        make("am_michael", "Michael", .male),
        make("am_onyx", "Onyx", .male),
        make("am_puck", "Puck", .male),
        make("am_santa", "Santa", .male),
        make("bf_alice", "Alice", .female),
        make("bf_emma", "Emma", .female),
        make("bf_isabella", "Isabella", .female),
        make("bf_lily", "Lily", .female),
        make("bm_daniel", "Daniel", .male),
        make("bm_fable", "Fable", .male),
        make("bm_george", "George", .male),
        make("bm_lewis", "Lewis", .male)
    ]

    /// The voice the app starts on, and the one the starter bundle shipped.
    static var `default`: KokoroVoice {
        catalog.first { $0.id == .afHeart } ?? catalog[0]
    }

    static func voice(id rawValue: String) -> KokoroVoice? {
        catalog.first { $0.id.rawValue == rawValue }
    }

    /// Picker sections: accent and gender, in a stable order.
    static let sections: [KokoroVoiceSection] = {
        var sections: [KokoroVoiceSection] = []
        for accent in [Accent.american, .british] {
            for gender in [Gender.female, .male] {
                let voices = catalog.filter { $0.accent == accent && $0.gender == gender }
                guard !voices.isEmpty else { continue }
                let title = "\(accent.label) · \(gender.label)"
                sections.append(KokoroVoiceSection(id: title, title: title, voices: voices))
            }
        }
        return sections
    }()

    private static func make(_ id: String, _ name: String, _ gender: Gender) -> KokoroVoice {
        KokoroVoice(
            id: KokoroVoiceID(id),
            name: name,
            accent: id.hasPrefix("b") ? .british : .american,
            gender: gender
        )
    }
}

/// One picker section: an accent and gender pair with its voices.
struct KokoroVoiceSection: Identifiable {
    let id: String
    let title: String
    let voices: [KokoroVoice]
}

/// Remembers the chosen voice across launches.
enum KokoroVoiceStore {
    private static let key = "kokoro.voiceID"

    static var saved: KokoroVoice {
        guard let rawValue = UserDefaults.standard.string(forKey: key),
              let voice = KokoroVoice.voice(id: rawValue)
        else {
            return .default
        }
        return voice
    }

    static func save(_ voice: KokoroVoice) {
        UserDefaults.standard.set(voice.id.rawValue, forKey: key)
    }
}
