import SwiftUI

/// One article: sentence-by-sentence highlighting, tap-to-jump, and transport
/// controls. The current sentence is the single source of truth for position,
/// which is saved to the library as it changes.
struct ReaderView: View {
    let articleID: UUID
    /// The series this article was opened from, if any.
    var seriesID: UUID? = nil

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var speech: SpeechController
    @EnvironmentObject private var cleaner: TextCleaner
    @Environment(\.colorScheme) private var colorScheme

    @State private var chunks: [String] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var showVoice = false
    @State private var showOriginal = false
    @State private var showSpeed = false
    @State private var isFollowingPage = false
    @State private var pageError: String?
    @StateObject private var page = BrowserPage()

    private var pageURL: URL? {
        article?.url.flatMap(BrowserPage.url(from:))
    }

    private var article: Article? {
        library.article(articleID)
    }

    /// Whether the player holds this article. Another one may be playing while
    /// this one is only being read.
    private var isCurrent: Bool {
        speech.articleID == articleID
    }

    private var highlightIndex: Int? {
        isCurrent ? speech.currentIndex : article?.position
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("Loading article…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let loadError {
                ContentUnavailableView(
                    "Could not open this article",
                    systemImage: "text.slash",
                    description: Text(loadError)
                )
            } else if chunks.isEmpty {
                ContentUnavailableView(
                    "No readable text",
                    systemImage: "text.slash",
                    description: Text("This article was saved without text.")
                )
            } else {
                reader
            }
        }
        .navigationTitle(article?.displayTitle ?? "Reader")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: articleID) {
            await load()
        }
        .onChange(of: article?.audioStarts) { _, _ in
            // A series may have moved the player on to another article.
            guard !isLoading, speech.articleID == articleID else { return }
            useSavedAudio()
        }
        // Cleanup replaces the text, so read it again when it finishes.
        .onChange(of: cleaner.job == nil) { _, idle in
            if idle { Task { await load() } }
        }
        .onChange(of: showOriginal) { _, original in
            if !original { followPage() }
        }
        .alert("Web page problem", isPresented: Binding(
            get: { pageError != nil },
            set: { presented in if !presented { pageError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(pageError ?? "")
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let article, !chunks.isEmpty {
                    actions(article)
                }
            }
        }
        .sheet(isPresented: $showVoice) {
            VoiceSettingsView()
        }
        .alert("Text cleanup", isPresented: Binding(
            get: { cleaner.message != nil },
            set: { presented in if !presented { cleaner.message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(cleaner.message ?? "")
        }
    }

    private func actions(_ article: Article) -> some View {
        Menu {
            Button {
                // Playing audio would keep the app, and the model, running locked.
                speech.pause()
                Task {
                    // The voice and the cleanup model must not run together.
                    while let running = speech.stopAutoExport() { await running.value }
                    cleaner.clean(article, in: library, speech: speech)
                }
            } label: {
                Label("Clean up text", systemImage: "wand.and.sparkles")
            }
            .disabled(cleaner.job != nil || isVoiceBusy)

            if article.audioStarts == nil {
                Button {
                    if speech.isReady {
                        speech.exportAudio(article, chunks: chunks, into: library)
                    } else {
                        showVoice = true
                    }
                } label: {
                    Label(speech.isReady ? "Save as audio" : "Load the voice to save audio", systemImage: "square.and.arrow.down")
                }
                .disabled(isVoiceBusy || speech.isLoadingModel || cleaner.job != nil)
            } else {
                ShareLink(item: library.audioURL(for: article)) {
                    Label("Share audio file", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    library.removeAudio(for: article.id)
                } label: {
                    Label("Delete saved audio", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Article actions")
    }

    private func useSavedAudio() {
        guard let article else { return }
        speech.useSavedAudio(
            article.audioStarts == nil ? nil : library.audioURL(for: article),
            starts: article.audioStarts
        )
    }

    private var reader: some View {
        VStack(spacing: 0) {
            if let pageURL {
                Picker("View", selection: $showOriginal) {
                    Text("Text").tag(false)
                    Text("Original").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                if showOriginal {
                    PageWebView(page: page)
                        .onAppear {
                            if page.webView.url == nil { page.load(pageURL) }
                        }
                } else if isFollowingPage {
                    ProgressView("Loading this page…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    textView
                }
            } else {
                textView
            }
        }
        .background(Color("ReaderBackground"))
        .safeAreaInset(edge: .bottom) {
            controls
        }
    }

    /// After browsing in the Original view, the Text view shows the new page,
    /// saved as its own article.
    private func followPage() {
        guard page.hasBrowsedAway, !isFollowingPage else { return }
        isFollowingPage = true
        Task {
            // Give a page that is still loading a few seconds to fill in.
            for _ in 0..<50 where page.webView.isLoading {
                try? await Task.sleep(for: .milliseconds(100))
            }
            do {
                speech.open(try await page.extractArticle())
            } catch {
                pageError = error.localizedDescription
            }
            isFollowingPage = false
        }
    }

    private var textView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    header
                    ForEach(chunks.indices, id: \.self) { index in
                        sentenceRow(index)
                            .id(index)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
            .onAppear {
                // Coming back from the Original view lands on the spoken sentence.
                if let highlightIndex, highlightIndex > 0 {
                    proxy.scrollTo(highlightIndex, anchor: .center)
                }
            }
            .onChange(of: speech.currentIndex) { _, index in
                guard speech.articleID == articleID, speech.isPlaying else { return }

                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let byline = article?.byline, !byline.isEmpty {
                Text(byline)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                Text(article?.sourceLabel ?? "Article")
                if let host = article?.host {
                    Text("·")
                    Text(host)
                }
                Text("·")
                Text("\(chunks.count) sentences")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.bottom, 6)
    }

    private func sentenceRow(_ index: Int) -> some View {
        let isCurrent = highlightIndex == index

        return Text(chunks[index])
            .font(.body)
            .lineSpacing(3)
            .foregroundStyle(isCurrent ? Color.primary : Color.primary.opacity(0.7))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isCurrent ? Color.accentColor.opacity(colorScheme == .dark ? 0.32 : 0.2) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                if isCurrent {
                    speech.seek(to: index)
                } else {
                    // Sets where Play will start, without interrupting.
                    library.setPosition(index, for: articleID)
                }
            }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if let export = speech.export, export.articleID == articleID {
                HStack {
                    ProgressView(value: export.progress) {
                        Text("Preparing audio… keep Lectern on screen")
                            .font(.footnote)
                    }
                    Button("Cancel") {
                        speech.cancelExport()
                    }
                    .font(.footnote)
                }
                .padding(.horizontal)
            }

            if let job = cleaner.job, job.articleID == articleID {
                HStack {
                    ProgressView(value: job.progress) {
                        Text("\(job.status). Keep Lectern open.")
                            .font(.footnote)
                    }
                    Button("Cancel") {
                        cleaner.cancel()
                    }
                    .font(.footnote)
                }
                .padding(.horizontal)
            }

            if !canPlayThis {
                Button {
                    showVoice = true
                } label: {
                    Label(
                        speech.isLoadingModel ? "Loading the voice…" : "Load the voice to play",
                        systemImage: "waveform"
                    )
                    .font(.footnote)
                }
                .disabled(speech.isLoadingModel)
            }

            HStack {
                speedButton

                Spacer()

                HStack(spacing: 24) {
                    Button {
                        speech.previous()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                    }
                    .disabled(speech.currentIndex <= 0 || !isCurrent)
                    .accessibilityLabel("Previous sentence")

                    Button {
                        // Pressing Play here is what moves the player to this article.
                        if !isCurrent { claim() }
                        if speech.filePlayer != nil || isPreparingThis {
                            speech.togglePlayback()
                        } else if let article {
                            speech.exportAudio(article, chunks: chunks, into: library, thenPlay: true)
                        }
                    } label: {
                        Image(systemName: isPlayingThis ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 56))
                    }
                    .disabled(
                        !canPlayThis
                            || (article?.audioStarts == nil && !isPreparingThis && (isVoiceBusy || cleaner.job != nil))
                    )
                    .accessibilityLabel(isPlayingThis ? "Pause" : "Play")

                    Button {
                        speech.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                    }
                    .disabled(speech.currentIndex >= chunks.count - 1 || !isCurrent)
                    .accessibilityLabel("Next sentence")
                }
                .buttonStyle(.borderless)

                Spacer()

                // Balances the speed button so Play stays centered.
                Color.clear.frame(width: 56, height: 1)
            }
            .padding(.horizontal)

            Text(progressText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var speedButton: some View {
        Button {
            showSpeed = true
        } label: {
            Text(speedText(speech.speed))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .frame(width: 56, height: 44)
        }
        .accessibilityLabel("Reading speed")
        .accessibilityValue(speedText(speech.speed))
        .popover(isPresented: $showSpeed) {
            speedSlider
                .presentationCompactAdaptation(.popover)
        }
    }

    private var speedSlider: some View {
        VStack(spacing: 8) {
            Text(speedText(speech.speed))
                .font(.title3.weight(.semibold).monospacedDigit())
                .accessibilityHidden(true)

            // Rounded here because a stepped Slider draws a tick for every step.
            Slider(
                value: Binding(
                    get: { speech.speed },
                    set: { speech.speed = ($0 * 20).rounded() / 20 }
                ),
                in: 0.5...2
            ) {
                Text("Reading speed")
            } minimumValueLabel: {
                Text("0.5×")
            } maximumValueLabel: {
                Text("2×")
            }
            .font(.caption)
            .accessibilityValue(speedText(speech.speed))
        }
        .padding()
        .frame(width: 300)
    }

    /// Series preparation gives way, so it does not count.
    private var isVoiceBusy: Bool {
        speech.export != nil && !speech.isAutoExport
    }

    private var isPreparingThis: Bool {
        speech.export?.articleID == articleID
    }

    private var isPlayingThis: Bool {
        isCurrent && speech.isPlaying
    }

    private var canPlayThis: Bool {
        speech.isReady || article?.audioStarts != nil
    }

    /// Points the player at this article, which stops whatever else it held.
    private func claim() {
        guard let article else { return }
        speech.prepare(
            articleID: articleID,
            title: article.displayTitle,
            chunks: chunks,
            startIndex: min(article.position, max(0, chunks.count - 1))
        )
        speech.join(seriesID, in: library)
        useSavedAudio()
    }

    private func speedText(_ speed: Float) -> String {
        String(format: "%g×", speed)
    }

    private var progressText: String {
        let total = chunks.count
        guard total > 0 else { return "" }

        let index = min(highlightIndex ?? 0, total - 1)
        let percent = Int((Double(index) / Double(total) * 100).rounded())
        return "Sentence \(index + 1) of \(total) · \(percent)%"
    }

    private func load() async {
        isLoading = true
        loadError = nil

        guard let article = library.article(articleID) else {
            loadError = "This article is no longer in the library."
            isLoading = false
            return
        }

        let text = library.text(for: article)
        guard !text.isEmpty else {
            loadError = "The saved text for this article is missing."
            isLoading = false
            return
        }

        let computed = await Task.detached(priority: .userInitiated) {
            ReadingText.chunks(from: text)
        }.value

        // A series can move on while the text is being split.
        guard !Task.isCancelled else { return }
        chunks = computed
        // Opening an article must not push another out of the player.
        if isCurrent || !speech.holdsAudio { claim() }
        isLoading = false
    }
}

#Preview {
    NavigationStack {
        ReaderView(articleID: UUID())
            .environmentObject(LibraryStore())
            .environmentObject(SpeechController())
            .environmentObject(TextCleaner())
    }
}
