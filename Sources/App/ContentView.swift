import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var speech: SpeechController

    @State private var path: [UUID] = []
    @State private var showVoice = false

    var body: some View {
        NavigationStack(path: $path) {
            LibraryView(path: $path, showVoice: $showVoice)
                .navigationDestination(for: UUID.self) { id in
                    // A new article gets a fresh reader and web view.
                    ReaderView(articleID: id)
                        .id(id)
                }
        }
        .sheet(isPresented: $showVoice) {
            VoiceSettingsView()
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

        path = [article.id]
    }
}

#Preview {
    ContentView()
        .environmentObject(LibraryStore())
        .environmentObject(SpeechController())
        .environmentObject(TextCleaner())
}
