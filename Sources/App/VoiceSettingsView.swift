import SwiftUI

struct VoiceSettingsView: View {
    @EnvironmentObject private var speech: SpeechController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    voiceSection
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

    private var testSection: some View {
        GroupBox("Quick test") {
            VStack(alignment: .leading, spacing: 10) {
                Text("A fixed sentence proves the voice works before debugging an import.")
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
