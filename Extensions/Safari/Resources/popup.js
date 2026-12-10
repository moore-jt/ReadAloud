const api = globalThis.browser ?? globalThis.chrome;
const statusLine = document.getElementById("status");
const openLink = document.getElementById("open");

async function extract(tabId) {
  const ask = () => api.tabs.sendMessage(tabId, { type: "readaloud.extract" });
  try {
    const page = await ask();
    if (page) return page;
  } catch {
    // Falls through to injecting the scripts.
  }
  // A tab opened before the extension was enabled has no content script yet.
  await api.scripting.executeScript({ target: { tabId }, files: ["Readability.js", "content.js"] });
  return ask();
}

async function run() {
  try {
    const [tab] = await api.tabs.query({ active: true, currentWindow: true });
    const page = await extract(tab.id);
    if (!page?.text) {
      throw new Error(page?.error || "No article text found.");
    }

    const reply = await api.runtime.sendNativeMessage("application.id", {
      type: "readaloud.import",
      title: page.title || tab.title || "",
      byline: page.byline || "",
      text: page.text,
      url: page.url || tab.url || ""
    });
    if (!reply?.openURL) {
      throw new Error(reply?.error || "The app extension did not answer.");
    }

    // iOS only lets a direct tap open the app, so the user taps this link.
    openLink.href = reply.openURL;
    openLink.hidden = false;
    statusLine.textContent = "Article captured.";
  } catch (error) {
    statusLine.textContent = `Couldn't read this page: ${error?.message || error}`;
  }
}

run();
