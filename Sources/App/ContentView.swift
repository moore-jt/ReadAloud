import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var speech: SpeechController

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("On-device text to speech, powered by Kokoro-82M.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    voiceSection
                    importSection
                    testSection
                    safariInstructions
                }
                .padding()
            }
            .navigationTitle("ReadAloud")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var voiceSection: some View {
        GroupBox("Voice") {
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
                        speech.modelState == .ready ? "Voice ready" : "Load Kokoro voice",
                        systemImage: "waveform"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(speech.isLoadingModel || speech.modelState == .ready)

                if speech.isSpeaking {
                    Button(role: .destructive) {
                        speech.stop()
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

    private var importSection: some View {
        GroupBox("Imported article") {
            VStack(alignment: .leading, spacing: 10) {
                Text(speech.handoffDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if speech.importedText.isEmpty {
                    Text("Open an article in Safari, tap the ReadAloud toolbar button, and this screen will fill in. If the App Group handoff is unavailable, the app fetches the public page instead. For logged-in or paywalled pages, copy the text and use Paste below.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text(speech.importedTitle ?? "Untitled article")
                        .font(.headline)

                    ScrollView {
                        Text(String(speech.importedText.prefix(3_000)))
                            .font(.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 240)
                    .padding(8)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

                    if speech.importedText.count > 3_000 {
                        Text("Previewing the first 3,000 characters. Playback uses the full article.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        speech.speakImportedArticle()
                    } label: {
                        Label("Speak imported article", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!speech.canSpeakImported)
                }

                Button {
                    speech.importClipboard()
                } label: {
                    Label("Paste text from clipboard", systemImage: "doc.on.clipboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .font(.footnote)
            }
            .padding(.top, 4)
        }
    }

    private var testSection: some View {
        GroupBox("Quick test") {
            VStack(alignment: .leading, spacing: 10) {
                Text("A fixed sentence proves the voice works before debugging the extension.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Button {
                    speech.speakTestSentence()
                } label: {
                    Label("Speak test sentence", systemImage: "speaker.wave.2.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(speech.modelState != .ready)
            }
            .padding(.top, 4)
        }
    }

    private var safariInstructions: some View {
        GroupBox("Test the Safari handoff") {
            VStack(alignment: .leading, spacing: 8) {
                instruction(1, "Enable ReadAloud in Settings → Apps → Safari → Extensions, and allow access to the website.")
                instruction(2, "Open an article in Safari and tap the ReadAloud button in the toolbar (or the Aa menu).")
                instruction(3, "The app should open with “App Group handoff” or “URL fetch” above.")
                instruction(4, "Tap “Speak imported article”.")
                instruction(5, "If neither automatic import works, copy the article text in Safari and tap “Paste text from clipboard” here.")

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
    ContentView()
        .environmentObject(SpeechController())
}
