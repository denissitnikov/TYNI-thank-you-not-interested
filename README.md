<p align="center">
  <img src="assets/tyni-logo.png" width="128" alt="TYNI logo">
</p>

# TYNI: Thank You, Not Interested

A tiny native macOS menu bar app for dismissing YouTube recommendations in one motion across your browser.

## The Pain

YouTube's public Data API has no endpoint to mark a video as "Not interested" or hide a channel. Cleaning up a noisy feed means repeating the same slow dance on every card: hover, hunt for the three-dot menu, wait for the popup, and click "Not interested".

## Core Ideas

- **Hold one key and click:** Hold `Option` (or `Control`) while on YouTube to show a Liquid Glass cursor pill, then click any video or playing preview to mark it "Not interested" without opening or downloading the video.
- **Browser-scoped hotkeys:** `Control+Option+X` marks "Not interested", `Control+Option+D` twice hides a channel, and `Control+Option+Z` triggers YouTube's Undo. Hotkeys only register when a supported browser is frontmost, so they never interfere with typing in other apps.
- **Zero-extension or any-browser bridge:** Works directly in Safari, Brave, Chrome, Arc, Edge, and Vivaldi via Apple Events ("Allow JavaScript from Apple Events"), or in any browser (including Firefox) via `Resources/youtube-bridge.user.js` over a local WebSocket on `127.0.0.1:48912`.
- **Accidental-zap guards:** Skips triggers while typing in search or comment fields, hides the popup menu during clicks, and blocks rapid neighbor-card misfires.

## Build and Run

Requires macOS 13+ and Swift 6+ (Command Line Tools or Xcode):

```bash
./scripts/build-app.sh
open dist/TYNI.app
```

For Safari or Chromium browsers without an extension, enable **Allow JavaScript from Apple Events** in the browser's Developer menu. For Firefox or any other browser, click the menu bar icon -> **Copy Browser Userscript** and paste `Resources/youtube-bridge.user.js` into Violentmonkey or Tampermonkey.

## License

MIT
