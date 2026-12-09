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

- PDF and Word: iOS share sheet into the app (Share Extension is out of scope for Phase 0).
- Google Docs: export or print to PDF, then import. Chrome on iOS cannot run extensions.
- Books: DRM-free files only.

## Build and install

- XcodeGen reads `project.yml` and makes the Xcode project.
- GitHub Actions on `macos-26` builds unsigned and uploads `ReadAloud-unsigned-ipa`
  and `xcodebuild-log`.
- Sideloadly signs with the free Apple ID and installs over USB.
- SideStore refreshes the 7-day signature.

Free account limits: 7-day expiry, 3 apps installed (SideStore counts), 10 App IDs.
This project uses 2 App IDs.

## Phases

**Phase 0 — prove the path (current).**
XcodeGen project, minimal app, Safari extension with Readability and both handoffs,
Kokoro download/load/prewarm/playback, unsigned IPA workflow. Done when the app runs
on the iPhone and speaks a Kokoro voice.

**Phase 1 — reading experience.**
Long-text chunking and sentence highlighting, reading position, playback controls,
PDF and Word import, library of saved articles.

**Phase 2 — polish.**
Voice picker, speed, background audio and lock-screen controls, optional Chatterbox Nano.

## Risks to test in Phase 0

- Does the Safari extension stay enabled after free re-signing?
- Does the App Group entitlement survive re-signing, or does the URL fetch path carry the load?
- Time to first audio, thermal state and battery drain on Kokoro.
