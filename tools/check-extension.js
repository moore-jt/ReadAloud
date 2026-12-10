// Self-check for the extension scripts: node tools/check-extension.js
const assert = require("node:assert");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const dir = path.join(__dirname, "..", "Extensions", "Safari", "Resources");
const read = (name) => fs.readFileSync(path.join(dir, name), "utf8");

async function popup({ reply, hasContentScript = true }) {
  const elements = { status: { textContent: "" }, open: { hidden: true } };
  let injected = false;
  const context = vm.createContext({
    document: { getElementById: (id) => elements[id] },
    browser: {
      tabs: {
        query: async () => [{ id: 1, title: "T", url: "https://example.com" }],
        sendMessage: async () => {
          if (!hasContentScript && !injected) throw new Error("no receiver");
          return { text: "Body" };
        }
      },
      scripting: { executeScript: async () => { injected = true; } },
      runtime: { sendNativeMessage: async () => reply }
    }
  });
  vm.runInContext(read("popup.js"), context);
  await new Promise((resolve) => setTimeout(resolve, 10));
  return elements;
}

(async () => {
  let ui = await popup({ reply: { openURL: "readaloud://import/x" } });
  assert.strictEqual(ui.open.hidden, false);
  assert.strictEqual(ui.open.href, "readaloud://import/x");

  ui = await popup({ reply: { openURL: "readaloud://import/x" }, hasContentScript: false });
  assert.strictEqual(ui.open.hidden, false);

  ui = await popup({ reply: { error: "boom" } });
  assert.strictEqual(ui.open.hidden, true);
  assert.match(ui.status.textContent, /boom/);

  // The same steps BrowserPage.swift runs: a function body, no extension APIs.
  const body = `${read("Readability.js")}\nglobalThis.Readability = Readability;\n${read("content.js")}\nreturn globalThis.readAloudExtract();`;
  const selected = "word ".repeat(60);
  const context = vm.createContext({
    window: { getSelection: () => ({ toString: () => selected }) },
    document: { title: "Page" },
    location: { href: "https://example.com" }
  });
  const result = vm.runInContext(`(function () {\n${body}\n})()`, context);
  assert.strictEqual(result.text, selected.trim());

  console.log("extension checks passed");
})();
