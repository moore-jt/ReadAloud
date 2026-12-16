import SwiftUI
import WebKit

/// Owns one web view so SwiftUI redraws do not reload the page.
@MainActor
final class BrowserPage: ObservableObject {
    let webView: WKWebView

    init() {
        webView = WKWebView()
        webView.allowsBackForwardNavigationGestures = true
    }

    /// Accepts "example.com/page" as well as a full http(s) address.
    nonisolated static func url(from address: String) -> URL? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let full = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: full),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil
        else { return nil }
        return url
    }

    func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    /// True once the user has browsed away from the page first loaded. Redirects
    /// add no history, so they do not count.
    var hasBrowsedAway: Bool {
        let history = webView.backForwardList
        guard let first = history.backList.first?.url, let current = history.currentItem?.url else { return false }
        // shortcut: a link that only changes "#..." counts as the same page, so
        // sites that route on it are not followed.
        return current.absoluteString.prefix { $0 != "#" } != first.absoluteString.prefix { $0 != "#" }
    }

    /// A chapter read in a hidden web view, and the link to the one after it.
    struct Chapter {
        let article: ImportPayload
        let next: URL?
    }

    /// Loads a page in a web view nobody sees and reads it. It shares the app's
    /// cookies, runs the page's scripts, and is thrown away afterwards.
    static func chapter(at url: URL) async throws -> Chapter {
        let page = BrowserPage()
        try await page.loadAndWait(url)
        // shortcut: a fixed pause for pages that build their text with scripts,
        // wait for the text to appear instead if a site needs longer.
        try await Task.sleep(for: .seconds(1.5))
        // A bot check loads fine but holds none of the chapter.
        if page.webView.title?.localizedCaseInsensitiveContains("just a moment") == true {
            throw WebPageError.blocked
        }
        return Chapter(article: try await page.extractArticle(), next: try await page.findNext())
    }

    /// The link to the next chapter, found by the extension's own finder.
    func findNext() async throws -> URL? {
        let body = "\(try Self.script("content"))\nreturn globalThis.readAloudFindNext();"
        let result = try await webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .defaultClient)
        return (result as? String).flatMap(URL.init(string:))
    }

    private let waiter = LoadWaiter()

    /// Returns once the page has loaded, or throws if it fails or takes too long.
    private func loadAndWait(_ url: URL, timeout: TimeInterval = 30) async throws {
        webView.navigationDelegate = waiter
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            waiter.onDone = { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
            webView.load(URLRequest(url: url))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                self?.waiter.done(WebPageError.timedOut)
                self?.webView.stopLoading()
            }
        }
    }

    /// Runs the Safari extension's own extractor on the page as it is shown,
    /// in an isolated world so the page's scripts cannot interfere.
    func extractArticle() async throws -> ImportPayload {
        let readability = try Self.script("Readability")
        let content = try Self.script("content")
        let body = """
        \(readability)
        globalThis.Readability = Readability;
        \(content)
        return globalThis.readAloudExtract();
        """

        let result = try await webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .defaultClient)

        guard let page = result as? [String: Any],
              let text = page["text"] as? String, !text.isEmpty
        else { throw WebPageError.noText }

        return ImportPayload(
            title: page["title"] as? String ?? "",
            byline: page["byline"] as? String,
            text: text,
            url: webView.url?.absoluteString,
            source: "web"
        )
    }

    private static func script(_ name: String) throws -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js") else {
            throw WebPageError.missingScript(name)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}

/// Reports how one load ended, once.
private final class LoadWaiter: NSObject, WKNavigationDelegate {
    var onDone: ((Error?) -> Void)?

    func done(_ error: Error?) {
        onDone?(error)
        onDone = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done(nil) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { done(error) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        done(error)
    }
}

private enum WebPageError: LocalizedError {
    case noText
    case timedOut
    case blocked
    case missingScript(String)

    var errorDescription: String? {
        switch self {
        case .timedOut:
            return "The page took too long to load."
        case .blocked:
            return "The site asked for a human check instead of showing the page."
        case .noText:
            return "No readable text was found on this page. Wait for it to finish loading, or select the text you want and try again."
        case .missingScript(let name):
            return "\(name).js is missing from the app."
        }
    }
}

struct PageWebView: UIViewRepresentable {
    let page: BrowserPage

    func makeUIView(context: Context) -> WKWebView { page.webView }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Type an address, browse, then turn the page on screen into a saved article.
struct WebBrowserView: View {
    let onListen: (ImportPayload) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var page = BrowserPage()
    @State private var address = ""
    @State private var errorMessage: String?
    @State private var isExtracting = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextField("Enter a web address", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(go)
                    .padding()

                PageWebView(page: page)
            }
            .navigationTitle("Web page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listen") { listen() }
                        .disabled(isExtracting)
                }
            }
            .alert("Web page problem", isPresented: Binding(
                get: { errorMessage != nil },
                set: { presented in if !presented { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Unknown error.")
            }
        }
    }

    private func go() {
        guard let url = BrowserPage.url(from: address) else {
            errorMessage = "That does not look like a web address."
            return
        }
        page.load(url)
    }

    private func listen() {
        guard page.webView.url != nil else {
            errorMessage = "Open a page first."
            return
        }
        isExtracting = true
        Task {
            do {
                let article = try await page.extractArticle()
                dismiss()
                onListen(article)
            } catch {
                errorMessage = error.localizedDescription
            }
            isExtracting = false
        }
    }
}
