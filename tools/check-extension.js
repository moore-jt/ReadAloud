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

  // The next-chapter finder, on the markup of Novelfull and Royal Road.
  const finder = vm.createContext({ URL, document: {}, location: { href: "https://example.com" } });
  vm.runInContext(`${read("content.js")}`, finder);
  const el = (text, attrs = {}) => ({
    textContent: text,
    id: attrs.id || "",
    classList: { contains: (name) => (attrs.class || "").split(" ").includes(name) },
    hasAttribute: (name) => name in attrs,
    getAttribute: (name) => attrs[name] ?? null
  });
  const next = (page, base) => finder.readAloudFindNext({ querySelectorAll: () => page }, base);
  const rr = "https://www.royalroad.com/fiction/1/x/chapter/2/chapter-103";
  const royal = [
    el("\n Previous \nChapter", { href: "/fiction/1/x/chapter/1/chapter-102", class: "btn btn-primary" }),
    el("\n Next \nChapter ", { href: "/fiction/1/x/chapter/3/chapter-104", class: "btn btn-primary" })
  ];
  assert.strictEqual(next(royal, rr), "https://www.royalroad.com/fiction/1/x/chapter/3/chapter-104");
  const nf = "https://novelfull.com/s/chapter-4701.html";
  const novel = [
    el("Prev Chapter", { href: "/s/chapter-4700.html", id: "prev_chap" }),
    el("Next Chapter", { href: "/s/chapter-4702.html", id: "next_chap" }),
    el("Next Chapter", { href: "/s/chapter-4702.html", id: "next_chap" })
  ];
  assert.strictEqual(next(novel, nf), "https://novelfull.com/s/chapter-4702.html");
  // The last chapter: Novelfull's disabled button has no href, and a later "Next" link must not be used.
  const last = [el("Next Chapter", { id: "next_chap", class: "btn disabled", disabled: "" }), el("Next Chapter", { href: "/other" })];
  assert.strictEqual(next(last, nf), null);
  assert.strictEqual(next([el("Previous Chapter", { href: "/p" })], nf), null);
  assert.strictEqual(next([el("rel", { rel: "next", href: "https://evil.example/c" })], nf), null);
  assert.strictEqual(next([el("Next Chapter", { href: "/s/chapter-4701.html#top" })], nf), null);

  console.log("extension checks passed");
})();
