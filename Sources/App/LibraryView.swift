import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var speech: SpeechController

    @Binding var path: [UUID]
    @Binding var showVoice: Bool

    @State private var isImporting = false
    @State private var importError: String?
    @State private var isBrowsing = false

    var body: some View {
        List {
            Section {
                voiceRow
            }

            Section {
                if library.articles.isEmpty {
                    Text("No articles yet. Tap + to open a web page, or import a PDF, a Word .docx or pasted text. Articles sent from Safari land here automatically.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(library.articles) { article in
                        NavigationLink(value: article.id) {
                            row(article)
                        }
                    }
                    .onDelete(perform: library.delete)
                }
            } header: {
                Text("Library")
            } footer: {
                Text(speech.handoffDescription)
            }

            if let loadError = library.loadError {
                Section {
                    Text(loadError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("ReadAloud")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showVoice = true
                } label: {
                    Image(systemName: speech.isReady ? "waveform.circle.fill" : "waveform")
                }
                .accessibilityLabel("Voice settings")
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        isBrowsing = true
                    } label: {
                        Label("Open web page", systemImage: "globe")
                    }

                    Button {
                        isImporting = true
                    } label: {
                        Label("Import PDF or Word file", systemImage: "doc.badge.plus")
                    }

                    Button {
                        speech.importClipboard()
                    } label: {
                        Label("Paste text from clipboard", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add an article")
            }
        }
        .sheet(isPresented: $isBrowsing) {
            WebBrowserView { page in
                if let article = library.add(
                    title: page.title,
                    byline: page.byline,
                    text: page.text,
                    url: page.url,
                    source: page.source
                ) {
                    path = [article.id]
                }
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: DocumentImporter.readableTypes
        ) { (result: Result<URL, Error>) in
            handleFileImport(result)
        }
        .alert("Import problem", isPresented: Binding(
            get: { importError != nil },
            set: { presented in if !presented { importError = nil } }
        )) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "Unknown error.")
        }
    }

    private var voiceRow: some View {
        Button {
            showVoice = true
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: speech.isReady ? "waveform.circle.fill" : "waveform.circle")
                    .font(.title2)
                    .foregroundStyle(speech.isReady ? Color.accentColor : Color.secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(speech.modelState.label)
                        .font(.subheadline.weight(.semibold))
                    Text(speech.isReady ? "\(speech.selectedVoice.name) · runs entirely on this iPhone." : "Tap to load the on-device voice.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if speech.isLoadingModel {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private func row(_ article: Article) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(article.displayTitle)
                .font(.headline)
                .lineLimit(2)

            HStack(spacing: 6) {
                if article.audioStarts != nil {
                    Image(systemName: "headphones")
                        .accessibilityLabel("Saved audio")
                }
                Text(article.hostLabel)
                Text("·")
                Text(article.progressLabel)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func handleFileImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                let document = try DocumentImporter.load(from: url)
                guard let article = library.add(
                    title: document.title,
                    text: document.text,
                    source: document.source
                ) else {
                    importError = "No readable text was found in \(url.lastPathComponent)."
                    return
                }
                path = [article.id]
            } catch {
                importError = error.localizedDescription
            }
        case .failure(let error):
            importError = error.localizedDescription
        }
    }
}

#Preview {
    NavigationStack {
        LibraryView(path: .constant([UUID]()), showVoice: .constant(false))
            .environmentObject(LibraryStore())
            .environmentObject(SpeechController())
    }
}
