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

private enum WebPageError: LocalizedError {
    case noText
    case missingScript(String)

    var errorDescription: String? {
        switch self {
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
