# App Store kit

- `metadata.md`: names, subtitles, promotional text, keywords, descriptions, category, privacy label, screenshot slots.
- `review-notes.md`: App Review notes for both apps (microphone, Full Access, background audio, Accessibility).
- `screenshots/`: rendered screenshots, and `src/` + `render.sh` to re-render them (`./screenshots/render.sh`, needs Google Chrome).

The screenshots are drawn in HTML/CSS (not captured from the app), at the real UI's layout and wording. Edit `src/iphone.html` or `src/mac.html`, open it in a browser with `?shot=1` through `?shot=5` to preview, then re-render.

## Before submitting

Known App Review risks, as of December 2026:

- **iPhone, background audio (Guideline 2.5.4).** The audio background mode is meant for audible content. Hush's keep-alive is silent unless white noise is on, and reviewers have rejected silent keep-alive audio before. The review notes say plainly what the audio is for; if it's rejected, the `legacy/app-mic` branch (the app holds the mic while the keyboard is on) is the more conventional design.
- **iPhone, keyboard recording through a web view.** Apple's keyboard documentation says custom keyboards have no microphone access; Hush records through WebKit instead. Disclosed in the review notes. Apple may treat it as working around a platform restriction.
- **Mac App Store requires App Sandbox (Guideline 2.4.5).** Hush for Mac isn't sandboxed today. Sandboxing it means adding the App Sandbox entitlement (plus `network.client` and `device.audio-input`), and re-testing the event tap, the ⌘V paste and the Accessibility read inside the sandbox. Apple's own forum answers disagree on what a sandboxed app may do with Accessibility, and at least one clipboard app was rejected for posting ⌘V. The alternative is Developer ID distribution (notarized, outside the store), which Hush already supports.
- **Privacy policy URL** is required for both apps, even with "Data Not Collected": https://github.com/ducbao414/hush/blob/main/PRIVACY.md
