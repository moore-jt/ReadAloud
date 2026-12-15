# Lectern: Offline Read Aloud — 0.5.0

An on-device reader for iPhone. It reads Safari articles, PDFs, Word documents
and pasted text aloud with Kokoro-82M, one sentence at a time, and keeps your
place in a local library. All speech runs on the phone.

The build path from Phase 0 still carries it: GitHub Actions makes an unsigned
IPA, Sideloadly signs it with a free Apple ID, and SideStore or Sideloadly
refreshes it weekly.

Phase 1 adds the reading experience — sentence highlighting and tap-to-jump,
saved reading position, play/pause and previous/next sentence controls, PDF and
`.docx` import, and a library of saved articles. Version 0.3.0 adds the voice
picker: 28 English Kokoro voices, switchable while reading. Still out of scope:
Share Extension.

## Status

**0.5.0 builds but has not been tested on the phone** (see
[PLAN.md](PLAN.md#next-step)). 0.4.2 plays with the screen on but still crashes after a
few sentences with the phone locked, so 0.5.0 plays articles from a saved audio file.

New in 0.5.0:

- **Swipe right** on an article in the library to save its audio.
- **Speed menu** in the reader, 0.5× to 2×, same pitch.
- **Play** first turns the whole article into an `.m4a` in the library, then plays
  that file, so the voice model is not running when the phone is locked. The app
  must stay on screen while the file is being made. The file can be shared.
- **⋯ → Clean up text** repairs messy text with Qwen2.5-1.5B-Instruct (4-bit,
  Apache-2.0, 880 MB downloaded on first use) and saves a "(cleaned)" copy.

0.4.0 (commit `4a1198a`, Actions run `48447034316`) built and runs on the iPhone:

- Works: the Safari extension handoff, and **+ → Open web page**.
- Broken: background playback lasts 3–4 sentences with the phone locked, then
  the app crashes. 0.5.0 targets this.

Features: playback with lock screen controls; a Safari popup with an **Open in
Lectern** button; **+ → Open web page** to browse inside the app; **Text** and
**Original** views for articles with a web address. Check the extension scripts
with `node tools/check-extension.js`. There is no Swift toolchain on the Windows
machine, so CI is the first compile signal.

## What is in the scaffold

- `project.yml` — XcodeGen spec; the Xcode project is generated, never committed.
- `Sources/App` — SwiftUI library and reader, Kokoro loading and voice catalogue,
  sentence playback, import routing, PDF/`.docx` extraction.
- `Sources/Core` — article model, on-disk library, sentence splitter, shared payload
  and App Group resolution (`ALTAppGroups` aware).
- `Extensions/Safari` — native message handler plus the web extension resources.
- `Config` — entitlements for the app and the Safari extension.
- `.github/workflows/ios.yml` — unsigned IPA build; it downloads the voice bundle
  release asset before generating the project.
- `.github/workflows/kokoro-bundle.yml` — run by hand to build and publish that
  bundle (one 15 s bucket, 28 English voices, about 210 MB).
- Kokoro is pinned to commit `6b3bbac077831ff7d4dd68a472c05dd2653237f7`
  (product `KokoroTTS`, iOS 18+).

## Voice

- **Settings → Voice model** switches between Kokoro (default) and Phonon 31M
  (beta, through FluidAudio 0.18.7). Once Phonon is loaded, Settings lists its
  default voice and 37 others: American, British and character voices. Phonon is a
  one-time download of about 170 MB, loads only when tapped, and runs on the CPU
  and Neural Engine. **Speak test sentence** reports how long the audio took to
  make. Not yet tested on the phone.
- Kokoro-82M, 28 English voices: 11 American female, 9 American male, 4 British
  female, 4 British male. The picker groups them by accent and gender, tapping a
  row selects it and auditions the test sentence, and a switch lands on the next
  sentence without reloading the model or losing the reading position.
- The other 26 Kokoro voices are non-English, and this SDK version rejects them
  with `unsupportedVoice` even when their files are present.
- The voices need a runtime bundle that lists them, so `kokoro-bundle.yml` builds
  one — a single 15 s acoustic bucket and all 28 voices, about 210 MB — and
  publishes it as a release asset. The iOS workflow unpacks it to
  `Sources/App/Resources/KokoroRuntime`, which is embedded in the app and not
  committed.
- Core ML compiles those packages on first load into
  `Application Support/KokoroCompiledModels`, so expect roughly 210 MB of app plus
  a similar cache on the phone.
- The choice persists under `kokoro.voiceID` and falls back to `af_heart` if the
  stored voice is unknown.

## What you need to build and sideload it

- A **GitHub account** and a repo you can push this folder to. A **public** repo
  is recommended: macOS runner minutes are free there (private repos get 2,000
  minutes/month, and macOS counts 10×). This repo is currently **private**, so each
  build spends roughly 10× its wall-clock time against that 2,000-minute allowance.
- A **Windows PC with iTunes** installed, a USB cable, and your iPhone.
  Sideloadly runs on Windows; SideStore needs the PC only once for setup.
- Your **free Apple ID**. Do not share the password here — Sideloadly asks for
  it locally. You will also enable **Developer Mode** and trust your developer
  certificate on the phone.
- No Mac and no $99 account required.

## 1. Build the IPA

The app ships a Kokoro runtime bundle that is too large to commit, so build it
first, once:

1. Open **Actions → Kokoro voice bundle → Run workflow**. Wait for the
   **kokoro-bundle-6b3bbac-15s-28v** release to appear with `KokoroRuntime.zip`.
2. Then run the iOS workflow below. Without that asset it stops at
   **Fetch the Kokoro voice bundle**.

If this folder is already a git repository, skip `git init` and just add your
GitHub remote. Otherwise:

```bash
git init
git add .
git commit -m "Phase 0 scaffold"
git branch -M main
git remote add origin https://github.com/<you>/<repo>.git
git push -u origin main
```

Then open **Actions → iOS unsigned IPA → Run workflow** (it also runs on every
push to `main`). When it finishes, download the **ReadAloud-unsigned-ipa**
artifact and unzip it. You should have `ReadAloud-unsigned.ipa`.

If the workflow fails, download the **xcodebuild-log** artifact and send me the
first error, not the whole log.

## 2. Install with Sideloadly

1. Install iTunes and Sideloadly on the Windows PC.
2. Connect the iPhone and trust the computer.
3. Drag `ReadAloud-unsigned.ipa` into Sideloadly.
4. Enter your Apple ID when asked. Use the same Apple ID every time.
5. Start. If iOS blocks the app, go to **Settings → General → VPN & Device
   Management**, trust your developer certificate, then enable **Developer
   Mode** under **Settings → Privacy & Security** and restart.
6. Launch Lectern once.

The free signature lasts **7 days**. Sideloadly can re-install weekly; SideStore
can refresh on-device over Wi-Fi (see below).

### If the install fails on the bundle ID

`com.readaloud.app` may already be taken. Change these consistently:

- `PRODUCT_BUNDLE_IDENTIFIER` for both targets in `project.yml`
- `CFBundleURLName` in `project.yml`
- the App Group in both `Config/*.entitlements`
- `SharedContainer.fallbackGroupID` in `Sources/Core/SharedContainer.swift`

Then commit, let CI rebuild, and reinstall with the same Apple ID.

If signing specifically rejects the **App Group entitlement**, remove the
`entitlements:` lines from both targets in `project.yml`, rebuild, and use the
URL-fetch fallback plus manual paste. The app and extension still work; only
the preferred handoff is lost.

## 3. Enable the Safari extension

1. **Settings → Apps → Safari → Extensions → Lectern** and turn it on.
2. In Safari, open an article and tap **Lectern** in the toolbar's extensions menu.
3. Allow the extension access to the website when Safari asks.
4. In the popup, tap **Open in Lectern**.

## 4. Run the Phase 1 test

1. Launch Lectern → tap the waveform button → **Load Kokoro voice**. Nothing is
   downloaded: the model is inside the app, and the first load compiles it for Core
   ML, which takes a few minutes. Keep the app open.
2. Tap **Speak test sentence**. You should hear Kokoro within roughly a second of
   tapping after warmup. Then pick another voice in the **Voice** list — the same
   sentence should immediately come back in the new voice.
3. Open an article in Safari → tap Lectern → **Open in Lectern**. The article
   opens in the reader and is saved in the library. The footer under the library list
   says which handoff was used: App Group, URL fetch or manual paste.
4. In the reader, tap **play**. The current sentence is highlighted and the view
   follows along. Use pause, previous and next, or tap any sentence to jump there.
5. Go back and reopen the article: it resumes at the sentence you left, and the
   library row shows the same percentage.
6. Tap **+ → Import PDF or Word file** and pick a PDF or `.docx`. It is added to
   the library and opened the same way. Old `.doc`, `.rtf` and password-protected
   files are refused with a message.

If the Safari handoff fails, use **+ → Paste text from clipboard**: copy the
article text in Safari, return to Lectern, and use the menu. The system may ask
for paste permission.

Why not a pasteboard handoff? `UIPasteboard.general` cannot be written from a
UI-less app extension; the write silently fails. The Safari native handler is
exactly that kind of extension, so the second automatic path is URL fetch.

## What to report back

- Did the **Kokoro voice bundle** workflow publish a release asset, and did the
  **iOS unsigned IPA** workflow find it? How big was the IPA?
- Did switching voice in the **Voice** list change the sound on the next sentence,
  and did a mid-sentence switch keep your place in the article?
- Did CI build succeed? If not, the first error from `xcodebuild.log`.
- Did Sideloadly install and did the app launch?
- Did the Safari extension appear in Settings, and which handoff label appeared in
  the library footer: **App Group**, **URL fetch**, or manual paste?
- Did sentence highlighting follow the voice, and did reopening an article resume
  at the right sentence?
- Did PDF and `.docx` import both work? Note the exact error text for any that failed.
- Time from tapping **Speak test sentence** to first audio, whether the pause
  between sentences is noticeable, and the phone's thermal state after 10 minutes
  of continuous speech.
- Any crash logs or on-screen error text.

## 7-day refresh with SideStore (optional, cable-free)

Sideloadly on the PC is what refreshes the app today (see below). SideStore is the
alternative that needs no computer after setup: it installs and refreshes apps
using your free Apple ID on the phone itself. It needs a one-time install from the
PC (iLoader/AltServer flow), the **LocalDevVPN** app from the App Store, and
Developer Mode. Once set up:

1. Connect to Wi-Fi and LocalDevVPN.
2. Open SideStore → **My Apps** → tap the days counter next to Lectern →
   **Refresh**.
3. Keep the same bundle ID and Apple ID so the library survives.

A Shortcuts automation can do this weekly. Free accounts allow 3 installed apps
(including SideStore) and hold 10 App IDs at a time; this project uses 2 App IDs
(app + Safari extension).

### 7-day refresh with Sideloadly on Windows (what is set up now)

Sideloadly's daemon refreshes sideloaded apps on its own, but only while it is
running and only while the iPhone is reachable over USB. It cannot tell you that
it never got the chance, so `tools/refresh-watch.ps1` covers that gap:

- The daemon auto-starts at login (HKCU `Run` key, `Sideloadly Daemon`).
- A scheduled task, **ReadAloud Refresh Watch**, runs the script at 08:00 and
  20:00 daily and also after a missed run (`StartWhenAvailable`).
- Wi-Fi refresh needs Apple's Bonjour (`winget install Apple.Bonjour`) and
  iTunes' Wi-Fi sync.
- The script restarts the daemon if it died or has logged nothing for 3h, reads
  the real profile expiry from
  `%LOCALAPPDATA%\Sideloadly\account-appids.json`, and shows a Windows toast at
  72h, 24h, and after expiry — at most one per day per level.
- Every run is appended to `%LOCALAPPDATA%\ReadAloud\refresh-watch.log`, and a
  refresh is logged as `Refresh confirmed` when the expiry moves forward.

Check status by hand at any time:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/refresh-watch.ps1
```

Remove the routine with:

```powershell
Unregister-ScheduledTask -TaskName "ReadAloud Refresh Watch" -Confirm:$false
```

The practical rule is unchanged: **plug the phone in before the deadline.** The
task only makes a missed deadline loud instead of silent. Enabling iTunes
"Sync with this iPhone over Wi-Fi" lets the daemon refresh without the cable.

## Project notes

- The app group is resolved at runtime from `ALTAppGroups` first, then
  `ReadAloudAppGroup`, then `group.com.readaloud.app`. Free re-signing tools
  write `ALTAppGroups` when they rename the group.
- The extension's content script cannot send native messages directly on iOS; the
  toolbar popup asks it for the text and calls `runtime.sendNativeMessage`. The
  popup then shows a `readaloud://` link, because the native handler cannot open
  the app itself.
- Playback uses the Kokoro package's `StreamingSpeechPlayer`, which splits text
  into ~160-character segments, keeps at most two segments scheduled, and plays
  gaplessly through `AVAudioEngine`. Lectern feeds it one sentence at a time so
  highlighting and position are exact; sentences are synthesised separately, so a
  short gap between them is expected.
- The reader saves the current sentence index. The library index is rewritten on
  every move; the article text never is.
- Background playback needs three things: `UIBackgroundModes: audio`, no GPU work
  (iOS rejects it in the background, so the voice model and MLX
  pronunciation fallback both stay off it), and an audio engine that keeps running
  between sentences (`KeepAliveSpeechSink`).
- The Kokoro runtime bundle is a folder reference at
  `Sources/App/Resources/KokoroRuntime` and is not committed. CI downloads it from
  the `kokoro-bundle-6b3bbac-15s-28v` release and unpacks it before `xcodegen
  generate`; a local build needs the same folder or the app reports a missing
  bundle. Compiled Core ML models go to `Application Support/KokoroCompiledModels`,
  excluded from backup.
- Voice choice lives in `UserDefaults` under `kokoro.voiceID` and is validated
  against the catalogue, so an unknown or removed voice falls back to `af_heart`.
- No secrets belong in this repo. Never commit an Apple ID password, app-specific
  password, or API key.

## Local build (only if you later borrow a Mac)

```bash
brew install xcodegen
xcodegen generate
open ReadAloud.xcodeproj
```

Set your team in the target signing settings, choose your iPhone, and run. The
first build resolves the pinned Kokoro package and may ask to download the Metal
toolchain (`xcodebuild -downloadComponent MetalToolchain`).
