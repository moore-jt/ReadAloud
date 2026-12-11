import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var speech: SpeechController
    @EnvironmentObject private var cleaner: TextCleaner

    @Binding var path: [UUID]
    @Binding var readerSeries: UUID?
    @Binding var showVoice: Bool

    @State private var isImporting = false
    @State private var importError: String?
    @State private var isBrowsing = false
    @State private var showSeries = false
    /// The article waiting to go into a series that is being named.
    @State private var newSeriesArticle: UUID?
    @State private var newSeriesName = ""
    @State private var expanded: Set<UUID> = []

    /// Articles that are not in any series.
    private var soloArticles: [Article] {
        let grouped = Set(library.series.flatMap(\.articleIDs))
        return library.articles.filter { !grouped.contains($0.id) }
    }

    var body: some View {
        List {
            if !library.series.isEmpty {
                Section("Series") {
                    ForEach(library.series) { series in
                        seriesGroup(series)
                    }
                }
            }

            Section {
                if library.articles.isEmpty {
                    ContentUnavailableView {
                        Label("No articles yet", systemImage: "book")
                    } description: {
                        Text("Open a web page, import a PDF or Word file, or paste text. Articles sent from Safari land here automatically.")
                    } actions: {
                        Menu("Add article") { addActions }
                            .buttonStyle(.borderedProminent)
                            // White on the light accent, black on the dark one.
                            .foregroundStyle(Color(.systemBackground))
                    }
                } else {
                    ForEach(soloArticles) { article in
                        NavigationLink(value: article.id) {
                            row(article)
                        }
                        .modifier(articleActions(article))
                    }
                }
            } header: {
                if !library.series.isEmpty && !soloArticles.isEmpty {
                    Text("Articles")
                }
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
        .navigationTitle("Lectern")
        .navigationSubtitle("Offline Read Aloud")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showVoice = true
                } label: {
                    Image(systemName: speech.isReady ? "waveform.circle.fill" : "waveform")
                }
                .accessibilityLabel("Settings")
            }

            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showSeries = true
                } label: {
                    Image(systemName: "list.bullet")
                }
                .accessibilityLabel("Series")
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    addActions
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
        .sheet(isPresented: $showSeries) {
            SeriesListView()
        }
        .alert("New series", isPresented: Binding(
            get: { newSeriesArticle != nil },
            set: { presented in if !presented { newSeriesArticle = nil } }
        )) {
            TextField("Name", text: $newSeriesName)
            Button("Create") {
                library.addSeries(named: newSeriesName, with: newSeriesArticle)
            }
            Button("Cancel", role: .cancel) {}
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

    @ViewBuilder
    private var addActions: some View {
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
    }

    private func seriesGroup(_ series: Series) -> some View {
        let members = series.articleIDs.compactMap { library.article($0) }

        return DisclosureGroup(isExpanded: Binding(
            get: { expanded.contains(series.id) },
            set: { isOpen in
                if isOpen { expanded.insert(series.id) } else { expanded.remove(series.id) }
            }
        )) {
            if members.isEmpty {
                Text("No articles yet. Long-press an article to add it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(members) { article in
                Button {
                    readerSeries = series.id
                    path = [article.id]
                } label: {
                    row(article)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .modifier(articleActions(article))
            }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(series.name)
                        .font(.headline)
                        .lineLimit(2)
                    Text(summary(of: members))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                seriesPlayButton(series, members: members)
            }
            .padding(.vertical, 2)
            .swipeActions {
                // Only the series goes; its articles return to the main list.
                Button("Delete series", role: .destructive) {
                    if let index = library.series.firstIndex(where: { $0.id == series.id }) {
                        library.deleteSeries(at: [index])
                    }
                }
            }
        }
    }

    private func seriesPlayButton(_ series: Series, members: [Article]) -> some View {
        let isLoaded = speech.seriesID == series.id && speech.holdsAudio && !speech.hasFinished
        let isPlaying = isLoaded && speech.isPlaying

        return Button {
            if isLoaded {
                speech.togglePlayback()
            } else {
                speech.play(series, in: library)
            }
        } label: {
            Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                .font(.title)
                .frame(width: 44, height: 44)
        }
        // Keeps the tap from also opening or closing the series.
        .buttonStyle(.borderless)
        .disabled(!isLoaded && !members.contains { $0.audioStarts != nil })
        .accessibilityLabel(isPlaying ? "Pause \(series.name)" : "Play \(series.name)")
    }

    private func summary(of members: [Article]) -> String {
        let count = members.count == 1 ? "1 article" : "\(members.count) articles"
        let finished = members.filter(\.isFinished).count
        return finished == 0 ? count : "\(count) · \(finished) finished"
    }

    private func articleActions(_ article: Article) -> ArticleActions<some View> {
        ArticleActions(
            canSave: article.audioStarts == nil,
            save: { saveAudio(article) },
            delete: { delete(article.id) },
            menu: seriesMenu(article)
        )
    }

    private func seriesMenu(_ article: Article) -> some View {
        Menu {
            ForEach(library.series) { series in
                Toggle(series.name, isOn: Binding(
                    get: { series.articleIDs.contains(article.id) },
                    set: { isMember in
                        var changed = series
                        changed.articleIDs.removeAll { $0 == article.id }
                        if isMember { changed.articleIDs.append(article.id) }
                        library.update(changed)
                    }
                ))
            }
            Button {
                newSeriesName = ""
                newSeriesArticle = article.id
            } label: {
                Label("New series…", systemImage: "plus")
            }
        } label: {
            Label("Add to series", systemImage: "text.badge.plus")
        }
    }

    private func saveAudio(_ article: Article) {
        let chunks = ReadingText.chunks(from: library.text(for: article))
        if !speech.isReady {
            speech.exportError = "The voice is not loaded yet. Check Voice settings, then swipe again."
        } else if (speech.export != nil && !speech.isAutoExport) || cleaner.job != nil {
            speech.exportError = "Lectern is busy with another article. Swipe again when it finishes."
        } else if chunks.isEmpty {
            speech.exportError = "The saved text for this article is missing."
        } else {
            speech.exportAudio(article, chunks: chunks, into: library)
        }
    }

    /// Audio keeps playing outside the reader, so deleting has to stop it.
    private func delete(_ id: UUID) {
        if speech.export?.articleID == id { speech.cancelExport() }
        speech.forget(id)
        library.delete(id)
    }

    private func row(_ article: Article) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(article.displayTitle)
                .font(.headline)
                .lineLimit(2)

            HStack(spacing: 6) {
                if speech.isPlaying && speech.articleID == article.id {
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Now playing")
                }
                if article.audioStarts != nil {
                    Image(systemName: "headphones")
                        .accessibilityLabel("Saved audio")
                }
                Text(article.hostLabel)
                Text("·")
                if let export = speech.export, export.articleID == article.id {
                    Text("Saving audio \(Int(export.progress * 100))%, keep app open")
                } else {
                    Text(article.progressLabel)
                }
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

/// Swipe and long-press actions shared by solo rows and rows inside a series.
private struct ArticleActions<MenuContent: View>: ViewModifier {
    let canSave: Bool
    let save: () -> Void
    let delete: () -> Void
    let menu: MenuContent

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading) {
                if canSave {
                    Button(action: save) {
                        Label("Save audio", systemImage: "square.and.arrow.down")
                    }
                    .tint(.accentColor)
                }
            }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive, action: delete) {
                    Label("Delete", systemImage: "trash")
                }
            }
            .contextMenu { menu }
    }
}

#Preview {
    NavigationStack {
        LibraryView(path: .constant([UUID]()), readerSeries: .constant(nil), showVoice: .constant(false))
            .environmentObject(LibraryStore())
            .environmentObject(SpeechController())
            .environmentObject(TextCleaner())
    }
}
