const api = globalThis.browser ?? globalThis.chrome;

function log(...args) {
  console.log("[ReadAloud]", ...args);
}

async function extractAndSend(tab) {
  try {
    const response = await api.tabs.sendMessage(tab.id, { type: "readaloud.extract" });
    if (!response || response.error || !response.text) {
      log("No article text returned.", response);
      return;
    }

    const payload = {
      type: "readaloud.import",
      title: response.title || tab.title || "",
      byline: response.byline || "",
      text: response.text,
      url: response.url || tab.url || ""
    };

    const nativeResponse = await api.runtime.sendNativeMessage("application.id", payload);
    log("Native response.", nativeResponse);
  } catch (error) {
    log("Extraction or native message failed. Reload the page and try again.", error?.message || error);
  }
}

if (api?.action?.onClicked) {
  api.action.onClicked.addListener((tab) => {
    if (!tab || typeof tab.id !== "number") {
      log("No active tab to read.");
      return;
    }
    if (!api.tabs?.sendMessage || !api.runtime?.sendNativeMessage) {
      log("The tab or native messaging API is unavailable.");
      return;
    }
    void extractAndSend(tab);
  });
} else {
  log("The toolbar action API is unavailable.");
}
