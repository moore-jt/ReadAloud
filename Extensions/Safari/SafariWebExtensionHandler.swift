import SafariServices

/// Receives the extracted article from the Safari web extension and hands it to
/// the containing app. The App Group is the primary path; the URL-fetch
/// fallback is used when free re-signing strips or renames the group.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        guard let item = context.inputItems.first as? NSExtensionItem,
              let message = item.userInfo?[SFExtensionMessageKey] as? [String: Any]
        else {
            finish(context, ["ok": false, "error": "No message received"])
            return
        }

        if (message["type"] as? String) == "ping" {
            finish(context, [
                "ok": true,
                "pong": true,
                "appGroup": SharedContainer.groupID
            ])
            return
        }

        let rawText = (message["text"] as? String) ?? ""
        let text = String(rawText.prefix(2_000_000))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else {
            finish(context, ["ok": false, "error": "The page had no extractable text."])
            return
        }

        let payload = ImportPayload(
            title: (message["title"] as? String) ?? "",
            byline: message["byline"] as? String,
            text: text,
            url: message["url"] as? String,
            source: "safari"
        )

        do {
            let token = try SharedContainer.save(payload)
            var components = URLComponents()
            components.scheme = "readaloud"
            components.host = "import"
            components.path = "/\(token)"
            if let page = payload.url, !page.isEmpty {
                components.queryItems = [URLQueryItem(name: "url", value: page)]
            }
            guard let url = components.url else {
                finish(context, ["ok": false, "error": "Could not build the import URL."])
                return
            }
            open(url, context: context, response: [
                "ok": true,
                "handoff": "appgroup",
                "characters": text.count
            ])
        } catch {
            // UIPasteboard cannot be written from a UI-less app extension, so
            // the fallback asks the app to fetch the public page itself.
            let source = (message["url"] as? String) ?? ""
            guard !source.isEmpty else {
                finish(context, ["ok": false, "error": "The shared container failed and the page URL was missing."])
                return
            }

            var components = URLComponents()
            components.scheme = "readaloud"
            components.host = "read"
            components.queryItems = [URLQueryItem(name: "url", value: source)]

            guard let url = components.url else {
                finish(context, ["ok": false, "error": "Could not build the URL fallback."])
                return
            }

            open(url, context: context, response: [
                "ok": true,
                "handoff": "url",
                "characters": text.count,
                "reason": error.localizedDescription
            ])
        }
    }

    private func open(_ url: URL, context: NSExtensionContext, response: [String: Any]) {
        context.open(url) { [weak self] opened in
            guard let self else { return }
            var body = response
            body["openedApp"] = opened
            self.finish(context, body)
        }
    }

    private func finish(_ context: NSExtensionContext, _ response: [String: Any]) {
        let item = NSExtensionItem()
        item.userInfo = [AnyHashable(SFExtensionMessageKey): response]
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }
}
