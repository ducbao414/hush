# Hush

Dictation for iPhone, iPad and Mac, transcribed on-device, with optional Gemini cleanup.

- **On-device:** speech is transcribed on your iPhone, iPad or Mac by NVIDIA's **Parakeet TDT v3** (through [FluidAudio](https://github.com/FluidInference/FluidAudio)), even offline. Nothing leaves the device unless you turn on Gemini cleanup with your own API key.
- **Free and unlimited:** no subscription, no ads, no account, no word limits.
- **Open source:** all of it is in this repo, under the [MIT License](LICENSE).
- **iPhone and iPad:** a dictation **keyboard** that works in any app. The keyboard records; the Hush app is its companion: it transcribes in the background, and holds setup, recent dictations (history, optional) and settings.
- **Mac:** a menu bar app. Double-tap right ⌥ in any app, speak, and the text is pasted at your cursor (see [Mac app](#mac-app)).

See `hush-spec.md`.

<p align="center">
  <img src="AppStore/screenshots/iphone-6.9/01.png" width="19%" alt="Speak. Hush types.">
  <img src="AppStore/screenshots/iphone-6.9/02.png" width="19%" alt="Private by default">
  <img src="AppStore/screenshots/iphone-6.9/03.png" width="19%" alt="A full keyboard, too">
  <img src="AppStore/screenshots/iphone-6.9/04.png" width="19%" alt="Optional AI polish">
  <img src="AppStore/screenshots/iphone-6.9/05.png" width="19%" alt="Free. Really.">
</p>
<p align="center">
  <img src="AppStore/screenshots/mac/01.png" width="49%" alt="Hush for Mac: double-tap ⌥ and speak">
  <img src="AppStore/screenshots/mac/02.png" width="49%" alt="Hush for Mac: works in every app">
</p>

More (iPad, the rest of the Mac set) in [`AppStore/screenshots/`](AppStore/screenshots/).

## Pipeline
1. **Record** in the keyboard, through a hidden web view (`WebMic`, AAC in MP4), handed to the app through the App Group (no live transcript).
2. **On-device draft** with **Parakeet TDT v3** via [FluidAudio](https://github.com/FluidInference/FluidAudio) (~0.5 GB model, downloaded on first launch; ~65x real time on an iPhone 16e). Recording is disabled until the model is loaded. (Gemini alone without a draft was tested as a fallback and rejected: it duplicated a whole passage, 6 of 6 runs.)
3. **Numbers as digits** (on by default, `Core/NumberFormatting.swift`): Parakeet spells numbers out or not depending on the recording (with real voices it mostly wrote "twelve thirty a.m."), so its text goes through NeMo's inverse text normalization (FluidAudio's `TextNormalizer`, already linked): "12:30 a.m.", "$40", "1200 units in 2025", while everyday small numbers ("one of the", "two kids") stay words. Hush writes clock times itself, hides words NeMo mangles ("period", "a second", "first things first", units like "grams"), and keeps a sentence as Parakeet wrote it if anything but numbers changed. English only.
4. **Cleanup** (off by default): Parakeet's draft + custom vocabulary go to **`gemini-3.5-flash-lite`** as text (Gemini formats numbers itself). With "Let Gemini hear the audio" on, the recording (AAC 32 kbps) goes too, and Gemini uses the draft as a hint. On failure/timeout/offline, the formatted draft is inserted with a notice on the keyboard. Cleanup mode Off skips Gemini entirely and inserts the formatted draft (punctuated, but with fillers like "um" kept).

Text-only is the default: on 10 scripted dictations (3 runs each) Parakeet + text-only Gemini had 1.6% words wrong at a 0.62 s median vs 1.8% at 1.45 s with audio; audio only helps with misheard words that still fit the sentence.

Earlier: on 13 real dictations, words wrong were Apple + text cleanup 5.4%, Parakeet alone 4.2%, Parakeet + audio to 3.5 Flash-Lite 2.1–2.7%. Apple misheard e.g. fence→fans, Ellie→Ali, bungalow→Bengal; Parakeet + Gemini got them right.


## Keyboard
Wispr Flow-style: the **keyboard records** through a hidden 1×1 web view (`getUserMedia`; WebKit captures in its own process, so the keyboard's mic restriction doesn't apply), and the **Hush app transcribes** while it stays alive in the background by playing silence (`UIBackgroundModes: audio`). No mic is held while idle, so the orange dot shows only while you speak. This rides on a loophole Apple may close; the previous design (the app holds the mic, the keyboard is a remote control) is kept on the `legacy/app-mic` branch.
- First launch shows a setup guide: microphone → notifications → add the keyboard + **Allow Full Access** (one button to Hush's page in Settings), then the Home tab, which has a Try it field (so a first test doesn't fail just because the speech model is still downloading). Full Access isn't a checklist item (iOS doesn't tell the app); the keyboard shows a lock while it's off. Gemini cleanup is off by default and set up in Settings. Full Access is needed for the shared App Group `group.com.baonguyen.hush`; the keyboard does no networking.
- A session (Hush alive in the background) starts whenever Hush opens (Settings › Keyboard › "Ready the keyboard when Hush opens", on by default). If Hush isn't running, the keyboard's mic opens `hush://session` (responder-chain `openURL:options:completionHandler:` workaround); tap ◀ and the keyboard starts listening by itself. Then: mic → speak → **Done** (or ✕ to cancel) → text inserted (with **Undo**).
- The keyboard saves the recording to the App Group and posts a Darwin notification; Hush decodes it, runs Parakeet (+ Gemini), mirrors its state + a heartbeat to the App Group, and writes the result, which the keyboard inserts once, only within 2 minutes.
- The session lasts until Settings › Keyboard › Turn off the keyboard now or Hush is closed. Swiping Hush away during a session posts a "keyboard paused" notification (scheduled in `willTerminate`) that reopens Hush.
- Parakeet uses the CPU + Neural Engine (not the GPU), so it runs while Hush is in the background.
- The keyboard is a full English QWERTY keyboard (letters / 123 / #+=, Shift + Caps Lock, auto-capitalization, double-space period, key previews, long-press accents, space-bar trackpad, held Delete that speeds up to words, suggestions, conservative autocorrect that one Delete undoes, text replacements). The mic sits in the top bar; while dictating, a Done/Cancel panel replaces the keys. Options in Settings › Typing.
- Code: `Shared/KeyboardBridge.swift` (contract), `Hush/Services/KeyboardSession.swift` + `DictationController.swift` (app side), `HushKeyboard/` (extension; `WebMic.swift` records).

## Mac app
A menu bar app with the same pipeline: double-tap **right ⌥** (configurable) in any app, speak, tap it again, and the text is pasted at your cursor (your clipboard is restored afterwards); Esc cancels. A floating pill shows the level and progress. Needs Microphone and Accessibility (to notice the key in any app, and to paste). Sandboxed, for the Mac App Store. Code: `HushMac/`, sharing `Core/` with the iPhone app.

Build: `xcodebuild -project Hush.xcodeproj -scheme HushMac -destination 'platform=macOS' -allowProvisioningUpdates build`, then copy `Hush.app` to /Applications (macOS remembers Accessibility per app).

## Build & run on your iPhone

1. `brew install xcodegen` (once), then from this folder: `./scripts/setup-llama.sh` (once: downloads llama.cpp's iOS framework and adds a Simulator stub; not committed) and `xcodegen generate`
2. Open `Hush.xcodeproj`.
3. Select the **Hush** target › Signing & Capabilities › pick your Team. Do the same for **HushKeyboard**.
   (Or set `DEVELOPMENT_TEAM` in `project.yml` and regenerate, so it sticks.)
   If the bundle ID is taken, change `com.baonguyen.hush` in `project.yml`.
4. Plug in your iPhone (iOS 18+, Developer Mode on; only tested on iOS 26, untested on iOS 18), choose it as the run destination, Run.
5. Follow the setup guide in the app.

`project.yml` is the source of truth. Re-run `xcodegen generate` after adding/removing files.

## Tests
```
xcodebuild -project Hush.xcodeproj -scheme Hush -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
```
`ParakeetTests` downloads the model (~0.5 GB) and transcribes a bundled clip; run it on a device (add `-skip-testing:HushTests/ParakeetTests` for quick Simulator runs).

## Notes
- The Gemini API key is stored only in the Keychain (`KeychainStore`). Nothing secret is in the repo. iOS keeps Keychain items after an uninstall, so a fresh install clears them on first launch (upgrades keep the key).
- Default model is `gemini-3.5-flash-lite` (faster and steadier with audio than 3.1 Flash-Lite in testing). Gemini latency varies a lot by time of day (1.7 s to 8 s median observed); the timeout is max(8 s, 5 s + 15% of the recording length), after which the on-device draft is used.
- Parakeet v3 auto-detects among 25 European languages. Custom vocabulary goes to Gemini only: Parakeet's own vocabulary boosting misfired in testing (it turned "Refactor" into "ModelActor").
- Accuracy testing: Settings › Accuracy testing › **Save recordings** keeps each dictation's audio (16 kHz WAV) plus a JSON sidecar (engine, on-device draft, cleaned text, settings) in Application Support/Recordings. **Export recordings** shares them as one zip. Off by default.
