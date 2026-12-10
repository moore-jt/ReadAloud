import SwiftUI

struct VoiceSettingsView: View {
    @EnvironmentObject private var speech: SpeechController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    voiceSection
                    voicePicker
                    testSection
                    safariInstructions
                }
                .padding()
            }
            .navigationTitle("Voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var voiceSection: some View {
        GroupBox("Kokoro-82M") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(speech.modelState.label)
                        .font(.headline)
                    Spacer()
                    if speech.isLoadingModel {
                        ProgressView()
                    }
                }

                Text(speech.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Button {
                    speech.loadModel()
                } label: {
                    Label(
                        speech.isReady ? "Voice ready" : "Load Kokoro voice",
                        systemImage: "waveform"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(speech.isLoadingModel || speech.isReady)

                if speech.isPlaying {
                    Button(role: .destructive) {
                        speech.pause()
                    } label: {
                        Label("Stop speaking", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.top, 4)
        }
    }

    private var voicePicker: some View {
        GroupBox("Voice") {
            VStack(alignment: .leading, spacing: 14) {
                Text("Kokoro ships 28 English voices. A switch takes effect on the next sentence.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                ForEach(KokoroVoice.sections) { section in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(section.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(section.voices) { voice in
                            voiceRow(voice)
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private func voiceRow(_ voice: KokoroVoice) -> some View {
        let isSelected = speech.selectedVoice.id == voice.id

        return Button {
            speech.selectVoice(voice)
            if speech.isReady {
                speech.playTestSentence()
            }
        } label: {
            HStack(spacing: 8) {
                Text(voice.name)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))

                Spacer()

                Text(voice.id.rawValue)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(voice.name), \(voice.sectionTitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var testSection: some View {
        GroupBox("Quick test") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Speaks a fixed sentence in \(speech.selectedVoice.name) to prove the voice works before debugging an import.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Button {
                    speech.playTestSentence()
                } label: {
                    Label("Speak test sentence", systemImage: "speaker.wave.2.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!speech.isReady)
            }
            .padding(.top, 4)
        }
    }

    private var safariInstructions: some View {
        GroupBox("Safari handoff") {
            VStack(alignment: .leading, spacing: 8) {
                instruction(1, "Enable ReadAloud in Settings → Apps → Safari → Extensions, and allow access to the website.")
                instruction(2, "Open an article in Safari and tap the ReadAloud button in the toolbar (or the Aa menu).")
                instruction(3, "The article opens in the reader and is saved in the library.")
                instruction(4, "If Safari cannot hand it over, copy the text and use + → Paste text from clipboard.")

                Text("The extension needs the page reloaded once after installation so its content script is injected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .padding(.top, 4)
        }
    }

    private func instruction(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number).")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)
            Text(text)
                .font(.footnote)
        }
    }
}

#Preview {
    VoiceSettingsView()
        .environmentObject(SpeechController())
}
