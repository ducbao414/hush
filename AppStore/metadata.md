# App Store metadata

Character limits are App Store Connect's: name 30, subtitle 30, promotional text 170, keywords 100, description 4,000.
Counts below were checked with a script.

"Hush" alone is probably taken on the App Store (names are unique per store), so each name has a fallback.
Don't use other apps' names (e.g. competitors) in the name, subtitle or keywords: Guideline 2.3.7.

---

## iPhone

**Name** (30): `Hush: Voice Keyboard` (20)
Fallbacks: `Hush Dictation Keyboard` (23), `Hush – Private Dictation` (24)

**Subtitle** (30): `Private dictation in any app` (28)

**Promotional text** (170, can change without a new version):
> Speak and Hush types, in any app. Speech is transcribed on your iPhone, even offline. Free forever: no subscription, no ads, no account. Open source.

(149)

**Keywords** (100, comma-separated, no spaces; words already in the name/subtitle are left out):
`voice,typing,speech,to,text,transcribe,offline,on-device,talk,notes,writing,accessibility,whisper`

(97) Note: drop `whisper` if you'd rather not invite comparison with OpenAI's model name; `type` and `dictate` are alternatives.

**Description** (4,000):

> Hush is a dictation keyboard. Tap the mic, say what you want to write, tap Done, and the text appears right where you're typing: messages, email, notes, chat apps, a browser, anywhere you can type.
>
> PRIVATE BY DEFAULT
> Your speech is transcribed on your iPhone by a state-of-the-art speech model running on the Neural Engine. It works in airplane mode. No account, no tracking, no analytics.
>
> FAST AND ACCURATE
> Hush punctuates as you speak and handles long, natural sentences. A typical dictation is ready about a second after you tap Done.
>
> A REAL KEYBOARD, TOO
> Hush is a full English keyboard, so you never have to switch away: autocorrect, auto-capitalization, double-space for a period, accents on long-press, a space-bar trackpad, and next-word suggestions from a small language model that also runs on your iPhone.
>
> OPTIONAL AI POLISH
> Want it even cleaner? Add your own Gemini API key and Hush will remove filler words like "um" and "uh", fix punctuation, and spell the names in your custom vocabulary exactly. It's off by default; with it off, nothing you say leaves your iPhone.
>
> FREE. REALLY.
> No subscription, no in-app purchases, no ads. Hush is open source, so you can see exactly what it does.
>
> HOW IT WORKS
> • Add the Hush keyboard in Settings and turn on Allow Full Access (the keyboard needs it to hand your recording to the Hush app on your iPhone; it doesn't send anything over the network).
> • Leave Hush running in the background. It transcribes what the keyboard records. If Hush isn't running, tapping the mic opens it for a moment.
> • The speech model (about 0.5 GB) downloads once, the first time you open Hush.
> • Recent dictations are kept in Hush, so you can copy one again. You can turn history off.
> • Optional white noise, for focus while you work.
>
> Hush is English only for now.

(about 1,800)

**What's New**
- 1.0: `First release.`
- 1.1:
  > Numbers now come out as digits. Say "twelve thirty a.m." and Hush writes 12:30 a.m.; "forty dollars" becomes $40, "March third" becomes March 3. Everyday small numbers like "one of the" stay words. It happens on your iPhone, no Gemini cleanup needed. You can turn it off in Settings › Cleanup.

**Category**: Productivity (secondary: Utilities)
**Price**: Free. No in-app purchases.
**Age rating**: 4+ (no objectionable content; the app has no web browsing or user-generated content).

**App Privacy** ("nutrition label"): **Data Not Collected.** Nothing is collected by the developer. The optional Gemini cleanup sends text (and audio, if the user turns that on) straight from the device to Google, with the user's own API key. Apple counts that as third-party data handling, so say so in the privacy policy. A privacy policy URL is required even for apps that collect nothing; use https://github.com/ducbao414/hush/blob/main/PRIVACY.md.

---

## Mac

**Name** (30): `Hush: Dictation for Mac` (23)
Fallbacks: `Hush – Voice Typing` (19), `Hush Dictation` (14)

**Subtitle** (30): `Double-tap a key, then speak` (28)

**Promotional text** (170):
> Double-tap Right Option, speak, and your words are typed wherever your cursor is. Transcribed on your Mac, even offline. Free, no subscription, open source.

(156)

**Keywords** (100):
`voice,typing,speech,to,text,transcribe,offline,on-device,menu,bar,hotkey,notes,writing,private`

(94)

**Description** (4,000):

> Hush puts dictation one double-tap away, in every app on your Mac.
>
> Double-tap the right Option key, say what you want to write, and tap it once more. Your words are typed where your cursor is: email, chat, documents, notes, a code editor, a browser. Press Esc to cancel.
>
> PRIVATE BY DEFAULT
> Speech is transcribed on your Mac by a state-of-the-art speech model running right on your Mac. It works offline. No account, no tracking, no analytics.
>
> STAYS OUT OF YOUR WAY
> Hush lives in the menu bar. A small pill at the bottom of the screen shows when it's listening and transcribing, then disappears. Your clipboard is put back the way it was after the text is pasted.
>
> OPTIONAL AI POLISH
> Add your own Gemini API key and Hush will remove filler words, tidy punctuation, and spell the names in your custom vocabulary exactly. Off by default; with it off, nothing you say leaves your Mac.
>
> FREE. REALLY.
> No subscription, no in-app purchases, no ads. Hush is open source.
>
> DETAILS
> • Choose the key you double-tap: Right Option, Right Command, Right Shift, Right Control or Fn.
> • Recent dictations are a click away in the menu bar, so you can copy one again. History can be turned off.
> • Launch at login, optional sounds.
> • Needs Microphone access, and Accessibility access to notice the double-tap and to type the text into other apps.
> • The speech model (about 0.5 GB) downloads once, on first launch.
>
> Hush is English only for now.

(about 1,430)

**Category**: Productivity
**Price**: Free. No in-app purchases.

---

## Screenshots

Rendered from `screenshots/src/*.html` by `screenshots/render.sh` (headless Chrome). PNG, no alpha channel.

| Folder | Size (px) | App Store Connect slot |
|---|---|---|
| `screenshots/iphone-6.9/` | 1320 × 2868 | iPhone, 6.9" (Dynamic Island, large) |
| `screenshots/iphone-6.3/` | 1206 × 2622 | iPhone, 6.3" (Dynamic Island, medium) |
| `screenshots/ipad-13/` | 2064 × 2752 | iPad, 13" |
| `screenshots/mac/` | 2880 × 1800 | Mac (16:10) |

Upload the 6.9" set; App Store Connect scales it down for smaller iPhones. Upload the 6.3" set too if App Store Connect asks for that size. Apple's current page names it as the required one, and the requirements changed in 2026. The iOS app runs on iPhone and iPad (`TARGETED_DEVICE_FAMILY: "1,2"`), so App Store Connect needs the 13" iPad set as well; it scales it down for smaller iPads. 1–10 screenshots per size; JPEG or PNG; no transparency.

Order: 1 Speak / 2 Private / 3 Keyboard / 4 AI polish / 5 Free (iPhone and iPad); 1 Double-tap / 2 Every app / 3 Menu bar / 4 Private / 5 Free + AI polish (Mac).
