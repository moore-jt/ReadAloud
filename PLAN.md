# ReadAloud — Plan

A personal iOS reader. It reads Safari articles, PDFs, Word documents, Google Docs
and DRM-free books aloud with a good local voice. All speech runs on the iPhone.

- Device: iPhone 15 Pro Max, iOS 27.2.1.
- No Mac. Builds run on GitHub Actions; installs use Sideloadly on Windows.
- Free Apple ID first. The paid account is an upgrade, not a requirement.
- No home server in this version.

## Next step

**Waiting on the user:** may we push `feature/0.5.0` and run the build again? Then:

```
git push
gh workflow run ios.yml --ref feature/0.5.0
```

If it passes, download the `ReadAloud-unsigned-ipa` artifact into `dist/0.5.0/`.

### State on 2026-12-09

- `main` = `a3ae8a2`, version 0.4.2, pushed, builds. It is what works on the phone
  (iOS 27.2.1) with the screen on.
- `feature/0.5.0` holds everything new: speed slider, saved audio, text cleanup,
  play-from-rendered-audio, and the locked-phone fix. **Never built successfully,
  nothing in it has run on the phone.**
- First build (run `48486316163`, commit `831108e`) failed on one error: Xcode 26.6
  cannot compile mlx-swift-lm's `#huggingFaceLoadModelContainer` macro. Commit
  `d563f45` (local, not pushed) writes the code out in `Sources/App/HubModelLoader.swift`
  and pins `swift-huggingface` 0.13.0 and `swift-transformers` 1.4.0.
- Not reached yet by any build: linking, and the "MLX is linked twice" check in
  `ios.yml` (`mlx-swift-lm` uses MLX too).
- If the cleanup code breaks the build again, offer to ship 0.5.0 without cleanup so
  the locked-phone fix can be tested. A llama.cpp fallback needs the user's OK first.

### Test on the phone

1. Press Play on a short article and lock the phone while it says "Preparing audio".
   It must not crash; preparation pauses until unlock.
2. Once playing, lock the phone and let it run to the end.
3. Speed slider, Share audio file, Delete saved audio (needed to re-render after a
   voice change), Clean up text (880 MB download first; keep the app on screen).

Untested risks: the cleanup model may prefix its output ("Here is the repaired
text:"); locking during cleanup may crash (it uses the GPU); AAC bitrate unverified.

### Crash history

- **0.4.1 crashed on Play.** MLXNN's `gelu` is a compiled function, and MLX on iOS
  cannot run those on the CPU. Fixed in 0.4.2 with `compile(enable: false)`.
- **0.4.2 crashes with the phone locked.** Kokoro builds its pronunciation network in
  `KokoroTTS.load`'s detached task, which a scoped CPU setting does not reach, so GPU
  work ran in the background. Fix in 0.5.0: `Device.setDefault(device: .cpu)` at
  launch (cleanup opts back into the GPU). Also, 0.5.0 plays from a rendered file, so
  the voice model is idle while locked.
- Crash logs: Settings → Privacy & Security → Analytics & Improvements → Analytics
  Data. `ReadAloud-*.ips` is a crash; `JetsamEvent-*.ips` is a memory kill.

**Push only when the user says so.** Pushing `main` starts a billed CI run.

## Voice

- Model: Kokoro-82M, converted to Core ML, used through the `KokoroTTS` Swift package,
  pinned to commit `6b3bbac077831ff7d4dd68a472c05dd2653237f7`.
- Licence: Apache-2.0. 54 voices, of which this SDK can use the 28 English ones.
- Bundle: the Hugging Face *starter* bundle has one voice (`af_heart`), and no hosted
  *full* bundle exists, so since 0.3.0 CI builds a custom bundle — one 15 s bucket and
  all 28 English voices, about 210 MB — and the app ships it. `KokoroTTS.prepare`
  requires the voice to be listed in the bundle manifest, so extra `.bin` files alone
  are rejected.
- The 26 non-English Kokoro voices (`jf_`, `zm_`, `ef_`, …) are rejected by the pinned
  SDK with `unsupportedVoice`; they are out of reach until the package adds those
  phonemizers.
- Core ML compiles the bundled packages on first load into
  `Application Support/KokoroCompiledModels`, excluded from backup.
- iOS rejects GPU work in the background, so the app turns off the package's Metal
  "hybrid" generator and requests CPU / Neural Engine for every Core ML stage.
- Fallback voice: Apple `AVSpeechSynthesizer`.
- Deferred: Chatterbox Nano as a second voice.

## Handoff from Safari

1. The Safari web extension runs Mozilla Readability 0.6.0 on the page, or on a
   selection of 200 characters or more.
2. The toolbar popup (`popup.js`) sends the text to the native handler.
3. The handler writes a payload to the App Group and returns
   `readaloud://import/<token>?url=<page url>`; the popup shows it as an
   **Open in ReadAloud** link, because the handler cannot open the app itself.
4. If the App Group write or read fails, the app fetches the page URL itself
   (public http/https pages only).
5. Last fallback: the user pastes the text into the app.

`UIPasteboard.general` is not used. Writes to it fail silently in UI-less app
extensions (FB13636156).

## Import

- PDF and Word: the **+** menu in the library, then pick a file (a Share Extension is
  out of scope through Phase 1).
- Google Docs: export or print to PDF, then import. Chrome on iOS cannot run extensions.
- Books: DRM-free files only.

## Build and install

- XcodeGen reads `project.yml` and makes the Xcode project.
- GitHub Actions on `macos-26-intel` builds unsigned and uploads `ReadAloud-unsigned-ipa`
  and `xcodebuild-log`. The arm64 `macos-26` label failed to acquire a runner twice
  ("job was not acquired by Runner of type hosted"); the Intel image carries the same
  Xcode 26.6 / iOS 26 SDK and a quieter queue. GitHub drops Intel runners in 2027.
- Two workflows: `kokoro-bundle.yml` builds the voice runtime and publishes it as a
  release asset (run it by hand when the Kokoro pin or the voice list changes);
  `ios.yml` downloads that asset before `xcodegen generate`. Running `ios.yml`
  first fails at the fetch step by design.
- Sideloadly signs with the free Apple ID and installs over USB.
- Sideloadly's daemon refreshes the 7-day signature; `tools/refresh-watch.ps1` warns
  when a refresh is overdue. SideStore is the cable-free alternative.

Free account limits: 7-day expiry, 3 apps installed (SideStore counts), 10 App IDs.
This project uses 2 App IDs.

## Phases

**Phase 0 — prove the path (done).**
XcodeGen project, minimal app, Safari extension with Readability and both handoffs,
Kokoro download/load/prewarm/playback, unsigned IPA workflow. Built and installed on
2026-12-09, so the build half is settled. Still open: the Safari handoff on the phone,
Kokoro playback quality, and the thermal/battery numbers.

**Phase 1 — reading experience (current).**
Long-text chunking and sentence highlighting, reading position, playback controls,
PDF, Word (.docx) and text-file import, library of saved articles.

**Phase 2 — polish.**
Optional Chatterbox Nano. (The speed slider landed early in 0.5.0.)
(The voice picker landed early in 0.3.0; see below.)

## Where Phase 0 stands

- **Build.** Green. Run `48379877932` produced `ReadAloud-unsigned.ipa` (14 MB) with
  the app, the Safari extension and its web resources inside.
- **Install.** Done. Sideloadly signed with the free Apple ID and installed as
  `com.readaloud.app.7XK48W3HNR` (team `7XK48W3HNR`); the suffix is normal for a free
  account. The Safari extension was not dropped (`drop_plugins = 0`).
- **Signature.** Expires 2026-12-16 12:25 local. The daemon refreshes at 96h
  (2026-12-13 12:26); the watch task starts warning at 72h, one minute before that
  attempt, so a missed refresh is loud rather than silent.
- **Unmeasured.** Everything in the risk list below.

## Risks to test in Phase 0

- Does the Safari extension stay enabled after free re-signing?
- Does the App Group entitlement survive re-signing, or does the URL fetch path carry the load?
  Sideloadly renames the group and records the replacement in `ALTAppGroups`, which
  `SharedContainer` already reads first, so the preferred handoff may still work.
- Time to first audio, thermal state and battery drain on Kokoro.

## Where Phase 1 stands

- **Sentence engine.** `ReadingText` splits each article at `.` `!` `?` `…` and
  paragraph breaks, merges short chunks whose next word starts lowercase so
  “Dr. smith” survives, and cuts anything over 320 characters at a word boundary.
  Playback asks `StreamingSpeechPlayer` for one sentence at a time, which makes the
  highlight and the saved position exact. The trade-off is a short synthesis gap
  between sentences instead of one gapless stream.
- **Reader.** Tap a sentence to jump there; play/pause, previous and next move by
  sentence. The current sentence is written to the library after every move and is
  restored when the article is reopened.
- **Library.** Metadata lives in `Application Support/ReadAloud/library.json`, text
  in `Application Support/ReadAloud/Articles/<uuid>.json`, so a position update
  rewrites only the small index. Text is capped at 500,000 characters per article.
- **Import.** Safari, URL-fetch and clipboard hand-offs save into the library and open
  the reader. PDF uses PDFKit. `.docx` is unpacked by a small built-in ZIP reader on
  top of the Compression framework and read with XMLParser. Old `.doc`, `.rtf` and
  password-protected files are refused with a message.
- **Build.** Green. Version 0.2.0 first compiled on CI run `48428351460`; the
  `ReadAloud-unsigned-ipa` artifact (about 14 MB) and `xcodebuild-log` are attached
  and unexpired. Two compile errors were fixed on the way there: an invalid
  `Section` initializer in `LibraryView` and an overlapping access on the output
  buffer in `ZipArchive`.
- **Not verified on the phone.** Highlighting, auto-advance, resume position, PDF
  import and the `.docx` ZIP reader have only been compiled, never run. Sideload
  0.2.0 over the existing install (same Apple ID and bundle ID keeps the library)
  and check those first, then the thermal/battery numbers from Phase 0.

## Where 0.4.0 stands (debugging pass)

- **Build.** Green, run `48447034316`, installed on the iPhone.
- **Safari.** Works. A popup with a `readaloud://` link replaced the handler's
  `context.open`; the background script is gone.
- **In-app web.** Works. **+ → Open web page**, with Text/Original views in the reader
  (`BrowserPage.swift`).
- **Background audio.** Partly fixed: the audio engine stays running between sentences
  (`KeepAliveSpeechSink`) and lock screen controls were added, but it still crashes
  after a few sentences. See [Next step](#next-step) for the 0.5.0 fix.
- **By design.** Force-quitting the app, or leaving the reader for the library, stops
  playback.

## Where 0.3.0 stands (voice switching)

- **Built.** The bundle release and the app build both succeeded (run `48440698978`).
- **Facts checked against the package.** Pinned commit `6b3bbac` is current `main`.
  `sdk/full/KokoroRuntimeManifest.json` lists 28 voices (11 af, 9 am, 4 bf, 4 bm),
  buckets 3/7/10/15/30, `supported_languages: ["en-US"]`; each voice `.bin` is
  522 KB, so the voices cost about 15 MB and the models carry the rest. Measured 15 s
  pieces: decoder-pre 67 MB, folded generator 44 MB, hybrid 40 MB, duration front
  20 MB, F0N back 13 MB.
- **Why a bundle had to be built.** The package's hosted helper fetches the *starter*
  bundle, which holds only `af_heart`. `KokoroTTS.prepare` rejects any voice that is
  not listed in the loaded bundle's manifest, so added `.bin` files do nothing, and
  the *full* profile is published as a runtime manifest with no `HostedManifest.json`
  to download. CI therefore builds a custom bundle with the package's own scripts.
- **What ships.** `kokoro-bundle.yml` runs `download_models.py` and
  `build_sdk_bundle.mjs` for buckets `15` and all 28 English voices, validates the
  bundle, and publishes `KokoroRuntime.zip` as the `kokoro-bundle-6b3bbac-15s-28v`
  release asset. `ios.yml` downloads and unpacks it to
  `Sources/App/Resources/KokoroRuntime`, a folder reference in `project.yml`.
  Uncompiled packages: the SDK compiles on the device into
  `Application Support/KokoroCompiledModels`, as it did for the downloaded bundle.
- **Why one bucket.** Every extra bucket adds its own decoder, generator, F0N and
  duration packages — roughly 180 MB by the measurements above — and the reader
  speaks one sentence at a time, so 15 s is the only profitable choice.
- **Voice switching.** The player is built with `StreamingSpeechPlayer`'s closure
  initializer, which reads the selection from a lock-protected box on every
  sentence, so a switch needs no reload and keeps the article position. Changing
  voice mid-sentence restarts that sentence in the new voice.
- **UI.** `VoiceSettingsView` groups the 28 voices by accent and gender; tapping a
  row selects it and auditions the test sentence. The library row shows the current
  voice. The choice persists under `kokoro.voiceID` and falls back to `af_heart`.
- **Cost.** The IPA goes from 14 MB to roughly 210 MB, re-uploaded on every 7-day
  sideload refresh. That is the price of no download and offline voices.
