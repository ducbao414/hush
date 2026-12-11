# Privacy Policy

**Hush** (for iPhone and Mac) · Effective December 11, 2026

Hush is a free, open-source dictation app. It doesn't collect, sell or share your data. The developer receives nothing from the app: no analytics, no tracking, no advertising, no accounts. The source code is public, so you can check all of this yourself.

## What stays on your device

- **Your voice.** Hush records only while you're dictating. On iPhone that's from when you tap the mic on the Hush keyboard until you tap Done or Cancel; on Mac, from your double-tap until you tap the key again or press Esc. The recording is transcribed on your device by a speech model that runs locally. On iPhone, the keyboard hands the recording to the Hush app through storage that only Hush can read. The recording is then deleted, unless you turn on "Save recordings".
- **What you type.** For next-word suggestions, the Hush keyboard on iPhone passes the text before your cursor to the Hush app on the same iPhone, where a small language model runs locally. That text isn't stored and never leaves your device. The keyboard itself never connects to the internet.
- **History.** Hush keeps your recent dictations so you can copy one again. Turn this off in Settings, or clear it at any time.
- **Settings and your Gemini API key**, if you add one. The key is stored in your device's Keychain.

Deleting Hush deletes all of this.

## When something leaves your device

- **Model downloads.** The first time you use Hush, it downloads the speech model (and on iPhone, the suggestion model) from [Hugging Face](https://huggingface.co). Like any download, this request reveals your IP address to Hugging Face. Nothing about you or your dictations is sent.
- **Optional AI cleanup (off by default).** If you add your own Google Gemini API key and turn on Cleanup, the transcript of each dictation, and any custom vocabulary you've entered, is sent to Google's Gemini API to tidy it up. If you also turn on "Let Gemini hear the audio", the recording is sent too. This goes directly from your device to Google, under your own API key and [Google's terms and privacy policy](https://policies.google.com/privacy); the developer never sees it. With Cleanup off, no audio or text leaves your device.

## Permissions

- **Microphone**: to record your dictation, only while you're dictating.
- **Notifications** (iPhone, optional): one local notification, sent when Hush is closed while the keyboard is on, to say dictation is paused.
- **Allow Full Access** (iPhone keyboard): lets the keyboard and the Hush app share storage on your device, which is how the recording and the text get from one to the other. Full Access would also allow network access, but Hush's keyboard never connects to the internet, and nothing you type is logged.
- **Input Monitoring** (Mac): to notice the double-tap of your chosen key from any app. Keystrokes aren't recorded or stored.
- **Accessibility** (Mac): to paste the text where you're typing, and to check the character before the cursor so a space is added only when needed.

## Children

Hush doesn't knowingly collect data from anyone, including children under 13.

## Changes

If this policy changes, the new version will be published here, with a new effective date. You can see every past version in this file's history on GitHub.

## Contact

Questions? Open an issue at [github.com/ducbao414/hush/issues](https://github.com/ducbao414/hush/issues).
