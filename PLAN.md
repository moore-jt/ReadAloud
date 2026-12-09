# ReadAloud — Plan

A personal iOS reader. It reads Safari articles, PDFs, Word documents, Google Docs
and DRM-free books aloud with a good local voice. All speech runs on the iPhone.

- Device: iPhone 15 Pro Max, iOS 26.
- No Mac. Builds run on GitHub Actions; installs use Sideloadly on Windows.
- Free Apple ID first. The paid account is an upgrade, not a requirement.
- No home server in this version.

## Voice

- Model: Kokoro-82M, converted to Core ML, used through the `KokoroTTS` Swift package,
  pinned to commit `6b3bbac077831ff7d4dd68a472c05dd2653237f7`.
- Licence: Apache-2.0. 54 voices.
- Size: about 165–210 MB. Cached in Application Support (`KokoroModels`), excluded from backup.
- The package falls back to its neural engine path when background Metal is not available.
- Fallback voice: Apple `AVSpeechSynthesizer`.
- Deferred: Chatterbox Nano as a second voice.

## Handoff from Safari

1. The Safari web extension runs Mozilla Readability 0.6.0 on the page, or on a
   selection of 200 characters or more.
2. The background script sends the text to the native handler.
3. The handler writes a payload to the App Group, then opens
   `readaloud://import/<token>?url=<page url>`.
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
Voice picker, speed, background audio and lock-screen controls, optional Chatterbox Nano.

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
