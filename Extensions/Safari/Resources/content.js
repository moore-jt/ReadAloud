(() => {
  const api = globalThis.browser ?? globalThis.chrome;

  // The app's in-app web view runs this file too and calls the function directly.
  globalThis.readAloudExtract = extractArticle;
  globalThis.readAloudFindNext = findNext;

  if (!api?.runtime?.onMessage) {
    return;
  }

  // The next chapter's address, or null when there is none. Takes the first match
  // from the most specific rule and stops there, so a disabled "Next" on the last
  // chapter never falls through to some other link.
  function findNext(doc = document, base = location.href) {
    const label = (e) => (e.textContent || "").replace(/\s+/g, " ").trim().toLowerCase();
    const items = [...doc.querySelectorAll("a, link")];
    const rules = [
      (e) => (e.getAttribute("rel") || "").toLowerCase().split(/\s+/).includes("next"),
      (e) => e.id === "next_chap", // Novelfull
      // Royal Road's text is "Next <br> Chapter", so whitespace is collapsed first.
      (e) => !label(e).includes("prev") && /^next\b.*\bchapter\b/.test(label(e)),
      (e) => ["next", "›", "»", "→"].includes(label(e))
    ];
    const link = rules.map((rule) => items.find(rule)).find(Boolean);
    const href = link?.getAttribute("href");
    if (!href || href.startsWith("#") || link.hasAttribute("disabled") ||
        link.getAttribute("aria-disabled") === "true" || link.classList?.contains("disabled")) {
      return null;
    }

    let target;
    try {
      target = new URL(href, base);
    } catch {
      return null;
    }
    const here = new URL(base);
    target.hash = here.hash = "";
    const sameSite = target.host === here.host && /^https?:$/.test(target.protocol);
    return sameSite && target.href !== here.href ? target.href : null;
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
      // The serializer hands back the article as elements instead of HTML.
      const article = new ReadabilityCtor(clone, { serializer: (element) => element }).parse();
      // textContent glues neighboring blocks into "end.Next", so mark where each one starts and ends.
      const blocks = "address,article,aside,blockquote,br,caption,dd,div,dl,dt,figcaption,figure," +
        "footer,h1,h2,h3,h4,h5,h6,header,hr,li,main,nav,ol,p,pre,section,table,td,th,tr,ul";
      article?.content.querySelectorAll(blocks).forEach((element) => {
        element.before("\n\n");
        element.after("\n\n");
      });
      const fallback = (document.body?.innerText || "").trim();
      const text = (article?.content.textContent || fallback).trim();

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
