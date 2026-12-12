import Foundation

/// The voice model speaks far below podcast level, and the players cannot go
/// above full volume, so the boost goes into the samples. Foundation only, so
/// CI can run tools/check-cleanup.
enum Loudness {
    /// Average level of the spoken samples: -16 dBFS, near podcast loudness.
    private static let target: Float = 0.158
    /// At most +12 dB, so a near-silent piece does not turn into noise.
    private static let maximumGain: Float = 4
    /// -1 dBFS, which leaves the AAC encoder room.
    static let ceiling: Float = 0.891
    /// Peaks above this are bent toward the ceiling.
    private static let knee: Float = 0.6

    static func boosted(_ samples: [Float]) -> [Float] {
        // Pauses are left out, or a sentence with long ones would get too loud.
        var sum: Float = 0
        var count = 0
        for sample in samples where abs(sample) > 0.01 {
            sum += sample * sample
            count += 1
        }
        guard count > 0 else { return samples }
        let gain = min(maximumGain, max(1, target / (sum / Float(count)).squareRoot()))
        // shortcut: bends each peak on its own, use a look-ahead limiter if loud syllables sound rough.
        return samples.map { sample in
            let level = abs(sample * gain)
            guard level > knee else { return sample * gain }
            let room = ceiling - knee
            let bent = knee + room * tanh((level - knee) / room)
            return sample < 0 ? -bent : bent
        }
    }
}
