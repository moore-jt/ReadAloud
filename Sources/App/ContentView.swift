import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var speech: SpeechController

    @State private var path: [UUID] = []
    @State private var tab = AppTab.library

    private enum AppTab {
        case library, voice
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Library", systemImage: "books.vertical", value: AppTab.library) {
                NavigationStack(path: $path) {
                    LibraryView(path: $path)
                        .safeAreaInset(edge: .bottom) { miniPlayer }
                        .navigationDestination(for: UUID.self) { id in
                            // A new article gets a fresh reader and web view.
                            ReaderView(articleID: id)
                                .id(id)
                        }
                }
            }

            Tab("Voice", systemImage: "waveform", value: AppTab.voice) {
                VoiceSettingsView()
                    .safeAreaInset(edge: .bottom) { miniPlayer }
            }
        }
        .alert("Audio problem", isPresented: Binding(
            get: { speech.exportError != nil },
            set: { presented in if !presented { speech.exportError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(speech.exportError ?? "")
        }
        .onChange(of: speech.pendingImport) { _, _ in
            openPendingImport()
        }
        .onAppear {
            speech.onPositionChange = { [library] id, index in
                MainActor.assumeIsolated { library.setPosition(index, for: id) }
            }
            // A URL handed over at cold launch can arrive before this view.
            openPendingImport()
            speech.loadModel()
        }
    }

    private func openPendingImport() {
        guard let payload = speech.pendingImport else { return }
        speech.clearPendingImport()

        guard let article = library.add(
            title: payload.title,
            byline: payload.byline,
            text: payload.text,
            url: payload.url,
            source: payload.source
        ) else {
            return
        }

        tab = .library
        path = [article.id]
    }

    /// Shown only when there is audio that Play can actually start.
    @ViewBuilder
    private var miniPlayer: some View {
        if let id = speech.articleID,
           speech.filePlayer != nil || speech.export?.articleID == id,
           let article = library.article(id) {
            HStack(spacing: 8) {
                Button {
                    tab = .library
                    path = [id]
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(article.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("Sentence \(speech.currentIndex + 1) of \(speech.chunks.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the article")

                Button {
                    speech.togglePlayback()
                } label: {
                    Image(systemName: speech.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(speech.isPlaying ? "Pause" : "Play")
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(LibraryStore())
        .environmentObject(SpeechController())
        .environmentObject(TextCleaner())
}
