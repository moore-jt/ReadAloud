import SwiftUI

struct VoiceSettingsView: View {
    @EnvironmentObject private var speech: SpeechController
    @Environment(\.dismiss) private var dismiss
    @AppStorage("deleteFinished") private var deleteFinished = false
    @AppStorage("splitLongSentences") private var splitLongSentences = false
    @AppStorage("prepareSeriesAudio") private var prepareSeriesAudio = true
    @AppStorage("loadChaptersAhead") private var loadChaptersAhead = false
    @AppStorage("chaptersAhead") private var chaptersAhead = 2

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Load next chapters automatically", isOn: $loadChaptersAhead)
                    if loadChaptersAhead {
                        Stepper("Keep \(chaptersAhead) chapter\(chaptersAhead == 1 ? "" : "s") ahead", value: $chaptersAhead, in: 1...10)
                    }
                } footer: {
                    Text("For a series made of web pages, finds the page's Next Chapter link and saves that chapter, so the series never runs out. Each chapter is a page load, so it uses data. You can turn it off for a single series.")
                }
                Section {
                    Toggle("Save series audio automatically", isOn: $prepareSeriesAudio)
                } footer: {
                    Text("While Lectern is on screen, it saves audio for unfinished articles in your series. When off, save each article yourself.")
                }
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
                enginePicker
                voiceSection
                if speech.engine == .kokoro {
                    voicePicker
                } else {
                    phononPicker
                }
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

    private var enginePicker: some View {
        Section {
            Picker("Voice model", selection: Binding(get: { speech.engine }, set: { speech.selectEngine($0) })) {
                ForEach(VoiceEngine.allCases, id: \.self) { engine in
                    Text(engine.name).tag(engine)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .disabled(speech.isLoadingModel || (speech.export != nil && !speech.isAutoExport))
        } header: {
            Text("Voice model")
        } footer: {
            Text("Saved audio keeps the voice it was made with. To redo an article, open it and choose Delete saved audio.")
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
                    speech.loadModel(requested: true)
                } label: {
                    if speech.engine == .phonon && !PhononVoice.isDownloaded {
                        Label("Download voice (about 170 MB)", systemImage: "arrow.down.circle")
                    } else {
                        Label("Load voice", systemImage: "waveform")
                    }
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
            Text(speech.engine.name)
        } footer: {
            Text(speech.engine == .kokoro
                ? "Kokoro ships 28 English voices. A switch takes effect on the next sentence."
                : "Load the voice to see Phonon's voices. A switch takes effect on the next sentence. Preparing audio needs Lectern on screen.")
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

    private var phononPicker: some View {
        ForEach(PhononVoice.sections(of: speech.phononVoices), id: \.title) { section in
            Section(section.title) {
                ForEach(section.voices, id: \.self) { voice in
                    let isSelected = speech.phononVoice == voice

                    Button {
                        speech.selectPhononVoice(voice)
                        if speech.isReady {
                            speech.playTestSentence()
                        }
                    } label: {
                        HStack {
                            Text(PhononVoice.name(of: voice))
                                .font(.body.weight(isSelected ? .semibold : .regular))
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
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
