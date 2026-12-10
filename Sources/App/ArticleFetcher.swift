import Foundation

enum ArticleFetcherError: LocalizedError {
    case unsupportedScheme
    case badStatus(Int)
    case notText
    case empty

    var errorDescription: String? {
        switch self {
        case .unsupportedScheme:
            return "Only public http and https pages can be fetched."
        case .badStatus(let code):
            return "The page returned HTTP \(code)."
        case .notText:
            return "The page was not readable text."
        case .empty:
            return "No article text could be extracted from the page."
        }
    }
}

/// Fallback for public pages when the App Group handoff is unavailable.
///
/// This is deliberately simple: it fetches the page and strips markup. It does
/// not share Safari's cookies, so logged-in and paywalled pages will fail and
/// should use the manual paste path instead.
enum ArticleFetcher {
    static func fetch(_ url: URL) async throws -> (title: String, text: String) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw ArticleFetcherError.unsupportedScheme
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )

        let (data, response) = try await URLSession.shared.data(for: request)

        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            throw ArticleFetcherError.badStatus(http.statusCode)
        }

        guard let html = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
        else {
            throw ArticleFetcherError.notText
        }

        let title = extractTitle(from: html) ?? url.host ?? "Imported article"
        let text = htmlToText(html)

        guard !text.isEmpty else {
            throw ArticleFetcherError.empty
        }

        return (title, text)
    }

    private static func extractTitle(from html: String) -> String? {
        guard let range = html.range(
            of: "<title[^>]*>(.*?)</title>",
            options: [.regularExpression, .caseInsensitive]
        ) else {
            return nil
        }

        let raw = String(html[range])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let decoded = decodeEntities(raw)
        return decoded.isEmpty ? nil : decoded
    }

    private static func htmlToText(_ html: String) -> String {
        var text = html
        text = text.replacingOccurrences(
            of: "<script[^>]*>[\\s\\S]*?</script>",
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(
            of: "<style[^>]*>[\\s\\S]*?</style>",
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )
        // Line breaks in the source mean nothing; only block tags separate paragraphs.
        text = text.replacingOccurrences(
            of: "\\s+",
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "</?(address|article|aside|blockquote|br|caption|dd|div|dl|dt|figcaption|figure|footer|h[1-6]|header|hr|li|main|nav|ol|p|pre|section|table|td|th|tr|ul)\\b[^>]*>",
            with: "\n\n",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(
            of: "<[^>]+>",
            with: " ",
            options: .regularExpression
        )
        text = decodeEntities(text)
        text = text.replacingOccurrences(
            of: "[ \\t]+",
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: " ?\\n[ \\n]*",
            with: "\n\n",
            options: .regularExpression
        )
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ text: String) -> String {
        let entities = [
            "&nbsp;": " ",
            "&amp;": "&",
            "&lt;": "<",
            "&gt;": ">",
            "&quot;": "\"",
            "&#39;": "'",
            "&apos;": "'",
            "&mdash;": "—",
            "&ndash;": "–",
            "&hellip;": "…",
            "&rsquo;": "’",
            "&lsquo;": "‘",
            "&ldquo;": "“",
            "&rdquo;": "”"
        ]

        var result = text
        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result
    }
}
