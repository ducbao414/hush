# App Review notes

Paste into App Store Connect › App Review Information › Notes (4,000 characters max per app).
Hush needs no sign-in, so no demo account. A short screen recording of the steps below is worth attaching: reviewers ask for one when background modes or extensions are involved.

---

## iPhone

> Hush is a free, open-source dictation keyboard. The Hush keyboard records what the user says; the Hush app transcribes it on the device and the keyboard inserts the text.
>
> HOW TO TEST
> 1. Open Hush and follow the setup guide: allow the microphone, then add the Hush keyboard in Settings › Apps › Hush › Keyboards and turn on Allow Full Access.
> 2. Back in Hush, wait for the speech model to finish downloading (about 0.5 GB, one time; progress is on the Home tab).
> 3. Press the Home button or swipe up to leave Hush running in the background. Please don't force-quit it from the app switcher: iOS then stops the app, and the keyboard asks to reopen it.
> 4. Open Notes, tap in a note, and switch to the Hush keyboard with the globe key. Tap the mic, speak a sentence, and tap Done. The text appears in the note about a second later.
>
> MICROPHONE
> Used only while the user is dictating: recording starts when they tap the mic on the Hush keyboard and stops when they tap Done or Cancel. The keyboard captures the audio through WebKit (getUserMedia in a hidden web view) under Hush's microphone permission, because keyboard extensions can't use AVAudioSession input. The recording is passed to the Hush app through the App Group container and transcribed on the device. Nothing is uploaded, unless the user turns on optional Gemini cleanup with their own API key and also turns on "Let Gemini hear the audio".
>
> FULL ACCESS
> Needed so the keyboard and the app can share the App Group container (the recording going one way, the transcript coming back). The keyboard does no networking and doesn't log keystrokes. For next-word suggestions, the keyboard hands the text before the cursor (up to 1,000 characters) to the Hush app on the same device, which runs a small language model locally and returns three words; nothing is stored or sent off the device. Without Full Access the keyboard still types; only dictation and suggestions are unavailable.
>
> BACKGROUND AUDIO (UIBackgroundModes: audio)
> The speech model is about 0.5 GB, far beyond a keyboard extension's memory limit, so transcription has to run in the Hush app. While the keyboard is turned on, Hush keeps an AVAudioEngine playing (category .playback, mixWithOthers) so it keeps running in the background and can transcribe each dictation as soon as the keyboard hands it over. By default that audio is silent. Users can make it audible as white noise in Settings › White noise. The audio stops when the user turns the keyboard off (Settings › Keyboard › Turn off the keyboard now) or closes Hush. If iOS stops Hush anyway, a local notification tells the user the keyboard is paused.
>
> NOTIFICATIONS
> One local notification only: "Hush keyboard paused", sent when Hush is closed while the keyboard is on. No push notifications.
>
> NETWORK
> One-time model downloads from Hugging Face (speech model, and the 270 MB suggestion model if suggestions are on). The optional Gemini cleanup sends the transcript (and the audio, if the user allows it) to Google's API with the user's own key, which is stored in the Keychain. No accounts, analytics or ads.

---

## Mac

> Hush is a free, open-source dictation app that lives in the menu bar. Double-tap the right Option key, speak, tap it again, and the transcript is typed into the app you're using. Speech is transcribed on the Mac.
>
> HOW TO TEST
> 1. Launch Hush. The setup window asks for Microphone, Input Monitoring and Accessibility access and downloads the speech model (about 0.5 GB, one time).
> 2. Open TextEdit and click into a document.
> 3. Double-tap the right Option key. A pill at the bottom of the screen shows "Listening…". Say a sentence, then tap right Option once. The text is typed into the document. Esc cancels.
>
> MICROPHONE
> Recording happens only between the double-tap and the single tap that ends it, with the pill on screen the whole time. The audio is transcribed on the Mac and isn't uploaded, unless the user turns on optional Gemini cleanup with their own API key and also turns on "Let Gemini hear the audio".
>
> INPUT MONITORING
> Used only to notice the double-tap of the trigger key from any app. An event tap receives modifier-key changes and key-down events. Key-downs are used only to tell a deliberate double-tap from normal typing, and to catch Esc while dictating. Hush doesn't record or store keystrokes. Dictation can also be started from the menu bar menu without it.
>
> ACCESSIBILITY
> Used to type the transcript into the app the user is in: Hush puts it on the pasteboard, posts Command-V (CGEvent) to the frontmost app, then puts the user's previous clipboard back. Hush also reads the character before the cursor in the focused text field, so the text gets a leading space only when it needs one. Without Accessibility, Hush still transcribes and copies the text to the clipboard.
>
> NETWORK
> One-time download of the speech model from Hugging Face. Optional Gemini cleanup as described above. No accounts, analytics or ads.
