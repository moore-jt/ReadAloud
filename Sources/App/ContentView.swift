import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var speech: SpeechController
    @EnvironmentObject private var cleaner: TextCleaner
    @Environment(\.scenePhase) private var scenePhase

    @State private var path: [UUID] = []
    @State private var showVoice = false

    var body: some View {
        NavigationStack(path: $path) {
            LibraryView(path: $path, showVoice: $showVoice)
                .safeAreaInset(edge: .bottom) { miniPlayer }
                .navigationDestination(for: UUID.self) { id in
                    // A new article gets a fresh reader and web view.
                    ReaderView(articleID: id)
                        .id(id)
                }
        }
        .sheet(isPresented: $showVoice) {
            VoiceSettingsView()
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
        .onChange(of: audioQueueState) { _, _ in
            speech.prepareSeriesAudio(in: library, unless: cleaner.job != nil)
        }
        .onAppear {
            speech.onFinished = { [library, speech] id in
                MainActor.assumeIsolated {
                    let next = speech.finish(id, in: library)
                    // An open reader follows the series, or closes if its article is gone.
                    guard path.last == id else { return }
                    if let next {
                        path = [next]
                    } else if library.article(id) == nil {
                        path = []
                    }
                }
            }
            speech.onPositionChange = { [library] id, index in
                MainActor.assumeIsolated { library.setPosition(index, for: id) }
            }
            // A URL handed over at cold launch can arrive before this view.
            openPendingImport()
            speech.loadModel()
        }
    }

    /// Anything that can free the voice or give it more to prepare.
    private var audioQueueState: [AnyHashable] {
        [
            speech.isReady,
            speech.isPlaying,
            speech.export?.articleID,
            cleaner.job == nil,
            scenePhase == .active,
            library.series.flatMap(\.articleIDs),
            library.articles.filter { $0.audioStarts != nil }.count
        ]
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
                    path = [id]
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(article.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(speech.seriesLabel ?? "Sentence \(speech.currentIndex + 1) of \(speech.chunks.count)")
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
