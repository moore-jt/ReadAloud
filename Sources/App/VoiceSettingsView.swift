import SwiftUI

struct VoiceSettingsView: View {
    @EnvironmentObject private var speech: SpeechController
    @Environment(\.dismiss) private var dismiss
    @AppStorage("deleteFinished") private var deleteFinished = false
    @AppStorage("splitLongSentences") private var splitLongSentences = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Delete finished articles", isOn: $deleteFinished)
                } footer: {
                    Text("When an article plays to the end, remove it from the library along with its text and saved audio. This cannot be undone.")
                }
                Section {
                    Toggle("Smoother long sentences", isOn: $splitLongSentences)
                } footer: {
                    Text("Breaks long sentences at natural pauses so the voice does not stop partway through. Applies to audio prepared from now on. To redo an article, open it and choose Delete saved audio.")
                }
                voiceSection
                voicePicker
                safariInstructions
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var voiceSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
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
            }

            if !speech.isReady {
                Button {
                    speech.loadModel()
                } label: {
                    Label("Load Kokoro voice", systemImage: "waveform")
                }
                .disabled(speech.isLoadingModel)
            }

            Button {
                speech.playTestSentence()
            } label: {
                Label("Speak test sentence", systemImage: "speaker.wave.2.fill")
            }
            .disabled(!speech.isReady)

            if speech.isPlaying {
                Button(role: .destructive) {
                    speech.pause()
                } label: {
                    Label("Stop speaking", systemImage: "stop.fill")
                }
            }
        } header: {
            Text("Kokoro-82M")
        } footer: {
            Text("Kokoro ships 28 English voices. A switch takes effect on the next sentence.")
        }
    }

    @ViewBuilder
    private var voicePicker: some View {
        ForEach(KokoroVoice.sections) { section in
            Section(section.title) {
                ForEach(section.voices) { voice in
                    voiceRow(voice)
                }
            }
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
                    .font(.body.weight(isSelected ? .semibold : .regular))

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
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(voice.name), \(voice.sectionTitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var safariInstructions: some View {
        Section("Safari handoff") {
            instruction(1, "Enable Lectern in Settings → Apps → Safari → Extensions, and allow access to the website.")
            instruction(2, "Open an article in Safari and tap Lectern in the toolbar's extensions menu.")
            instruction(3, "Tap Open in Lectern. The article is saved in the library.")
            instruction(4, "If Safari cannot hand it over, copy the link and use + → Open web page.")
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
