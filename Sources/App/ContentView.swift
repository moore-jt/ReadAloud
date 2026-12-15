import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var speech: SpeechController
    @EnvironmentObject private var cleaner: TextCleaner
    @Environment(\.scenePhase) private var scenePhase

    @State private var path: [UUID] = []
    @State private var showVoice = false
    @AppStorage("prepareSeriesAudio") private var prepareSeriesAudio = true
    @AppStorage("loadChaptersAhead") private var loadChaptersAhead = false
    @AppStorage("chaptersAhead") private var chaptersAhead = 2
    @StateObject private var chapters = ChapterLoader()
    /// The series the open reader was reached through.
    @State private var readerSeries: UUID?
    /// The article in the full-screen player, while it is up.
    @State private var playerID: UUID?
    /// Which mini player the full-screen one grew out of; nil is the library's.
    @State private var playerSource: UUID?
    @Namespace private var playerZoom

    var body: some View {
        NavigationStack(path: $path) {
            LibraryView(path: $path, readerSeries: $readerSeries, showVoice: $showVoice)
                .safeAreaInset(edge: .bottom) { miniPlayer(on: nil) }
                .navigationDestination(for: UUID.self) { id in
                    // A new article gets a fresh reader and web view.
                    ReaderView(articleID: id, seriesID: readerSeries)
                        .id(id)
                        .safeAreaInset(edge: .bottom, spacing: 0) { miniPlayer(on: id) }
                }
        }
        .sheet(isPresented: $showVoice) {
            VoiceSettingsView()
        }
        .environmentObject(chapters)
        .modifier(AudioProblemAlert(isActive: playerID == nil))
        .fullScreenCover(isPresented: Binding(
            get: { playerID != nil },
            set: { presented in if !presented { playerID = nil } }
        )) {
            fullPlayer
        }
        // The full-screen player follows a series to its next article. Cleanup
        // unloads the player but keeps the article, so only deletion closes it.
        .onChange(of: speech.articleID) { _, id in
            guard let shown = playerID else { return }
            if let id {
                playerID = id
            } else if library.article(shown) == nil {
                playerID = nil
            }
        }
        .onChange(of: speech.pendingImport) { _, _ in
            openPendingImport()
        }
        .onChange(of: audioQueueState) { _, _ in
            speech.prepareSeriesAudio(in: library, unless: cleaner.job != nil)
        }
        .onChange(of: chapterQueueState) { _, _ in
            chapters.loadAhead(in: library)
        }
        .onAppear {
            chapters.loadAhead(in: library)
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
            library.articles.filter { $0.audioStarts != nil }.count,
            prepareSeriesAudio
        ]
    }

    /// Anything that can leave a series with fewer unread chapters than wanted.
    private var chapterQueueState: [AnyHashable] {
        [
            library.series.flatMap(\.articleIDs),
            library.series.map(\.loadsChapters),
            library.articles.filter(\.isFinished).count,
            loadChaptersAhead,
            chaptersAhead,
            scenePhase == .active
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

        playerID = nil
        path = [article.id]
    }

    private var fullPlayer: some View {
        NavigationStack {
            if let id = playerID {
                ReaderView(articleID: id, seriesID: speech.seriesID)
                    .id(id)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                playerID = nil
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .accessibilityLabel("Close player")
                        }
                    }
            }
        }
        .modifier(AudioProblemAlert(isActive: true))
        .navigationTransition(.zoom(sourceID: playerSource, in: playerZoom))
    }

    /// Shown only when there is audio that Play can actually start, and not
    /// under the reader that already has the controls for it.
    @ViewBuilder
    private func miniPlayer(on reader: UUID?) -> some View {
        if let id = speech.articleID,
           id != reader,
           speech.holdsAudio,
           let article = library.article(id) {
            HStack(spacing: 8) {
                Button {
                    playerSource = reader
                    playerID = id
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
                .accessibilityHint("Opens the full-screen player")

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
            .matchedTransitionSource(id: reader, in: playerZoom)
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }
}

/// Only the screen on top can present it, so the root stands down while the
/// full-screen player is up.
private struct AudioProblemAlert: ViewModifier {
    let isActive: Bool
    @EnvironmentObject private var speech: SpeechController

    func body(content: Content) -> some View {
        content.alert("Audio problem", isPresented: Binding(
            get: { isActive && speech.exportError != nil },
            set: { presented in if !presented { speech.exportError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(speech.exportError ?? "")
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(LibraryStore())
        .environmentObject(SpeechController())
        .environmentObject(TextCleaner())
}
