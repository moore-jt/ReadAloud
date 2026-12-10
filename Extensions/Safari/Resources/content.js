(() => {
  const api = globalThis.browser ?? globalThis.chrome;

  // The app's in-app web view runs this file too and calls the function directly.
  globalThis.readAloudExtract = extractArticle;

  if (!api?.runtime?.onMessage) {
    return;
  }

  function extractArticle() {
    const selection = (window.getSelection()?.toString() || "").trim();
    if (selection.length >= 200) {
      return {
        title: document.title,
        byline: "",
        text: selection,
        url: location.href,
        source: "selection"
      };
    }

    try {
      const ReadabilityCtor = globalThis.Readability;
      if (typeof ReadabilityCtor !== "function") {
        return { error: "Readability did not load in this page." };
      }

      const clone = document.cloneNode(true);
      const article = new ReadabilityCtor(clone).parse();
      const fallback = (document.body?.innerText || "").trim();
      const text = (article?.textContent || fallback).trim();

      if (!text) {
        return { error: "No readable text found on this page." };
      }

      return {
        title: article?.title || document.title,
        byline: article?.byline || "",
        text,
        url: location.href
      };
    } catch (error) {
      return { error: String(error) };
    }
  }

  api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (!message || message.type !== "readaloud.extract") {
      return;
    }
    sendResponse(extractArticle());
  });
})();
