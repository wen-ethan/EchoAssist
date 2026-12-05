# EchoAssist 2.0 — Master Plan

Everything below ships together as **one 2.0 release**. The milestones set the order of work inside that release; none of them ship on their own.

## Ground rules for every feature

- **Everything stays on the device.** Any new model or service runs locally. Audio and text never leave the phone.
- **Audio is never kept.** That covers imported files too: they're read once, transcribed, then deleted.
- **Old data keeps working.** Every new field on `Recording` is optional when read back, so `recordings.json` files from 1.x still open.
- **iOS 26 only.** That's already the minimum, so we can use iOS 26 APIs: SpeechAnalyzer, `TranslationSession(installedSource:target:)` and `BGContinuedProcessingTask`.

## Order of work

| # | Milestone | Depends on | Size |
|---|---|---|---|
| 0 | Groundwork: move recording out of the screen; new recording fields | — | M |
| 1 | Personalization: themes and fonts | — | S–M |
| 2 | Background recording + Live Activity | 0 | M |
| 3 | Import audio | 0 | M |
| 4 | Languages: settings, source language, non-English transcription | 0 | L |
| 5 | Live translation | 4 | M |
| 6 | ~~Apple Watch companion~~ (built, then dropped) | 2 | M–L |

Milestones 0 and 1 can run in parallel. Run the two early tests (4a, the speech model comparison, and the Watch background-start check in Milestone 6) alongside Milestone 0, since their results shape later work.

## Decisions made

| Question | Decision |
|---|---|
| Release plan | One 2.0 release. Nothing ships early. |
| Imported audio files | Thrown away after transcribing. `audioFileName` stays `nil`. |
| Font scope | Captions, transcripts and summaries only. Menus, Settings and buttons keep the system font. |
| Summary language | The language the recording is in. When a transcript is shown translated, the summary is translated with it. |

**Why fonts are limited to captions, transcripts and summaries:** that's the text people actually read, so it's where a more readable font helps. Keeping the system font for the interface keeps it consistent with iOS and avoids custom-font layout problems in system parts like menus, alerts and the tab bar. This can be widened later.

**Why summaries use the recording's language:** a Spanish conversation should get a Spanish summary, matching its "None (Spanish)" transcript. The translate menu then handles the summary the same way it handles the transcript, so neither one decides the language for the other.

---

## Milestone 0 — Groundwork

### 0a. Move recording out of the screen

**Problem:** `LiveCaptioner` belongs to `CurrentRecordingScreen` ([CurrentRecordingScreen.swift](EchoAssist/Screens/CurrentRecordingScreen.swift)), and saving happens in that screen's `saveRecording()`. So recording only works while that screen exists. Background recording, the Live Activity's Stop button and the Watch all need to start and stop it from elsewhere.

**Fix:**

- **Shared session:** add a `RecordingSession` that `ContentView` owns next to `RecordingStore` and passes to the screens through the environment. It handles the audio engine, the caption pipeline, saving and the summary request.
- **Thinner screen:** `CurrentRecordingScreen` just shows the session's state and sends taps to it.
- **Crash protection:** save a draft to disk every ~30 seconds while recording. If iOS kills the app or someone force-quits it, the next launch recovers the transcript as a recording marked "(recovered)".
- **Interruptions:** handle phone calls, Siri, and headphones being plugged in or pulled out. Pause during a call and resume after it, or show a Resume button if iOS doesn't resume by itself. The speech pipeline keeps its state across the pause, so speaker labels stay the same afterwards. Paused time doesn't count toward the recording's duration.
  - *Later:* a "paused" note in the transcript. Putting it in the right place needs the transcript assembler to mark a break at a point in time, because the diarizer runs 1–2 s behind.
- **Safer loading:** if `recordings.json` exists but can't be read, keep a copy of it and start empty, instead of writing the welcome sample over it as 1.2 did.

### 0b. New recording fields

In [Recording.swift](EchoAssist/Support/Recording.swift):

```swift
var sourceLanguage: String                  // language code, e.g. "en"; old recordings read as "en"
var origin: Origin                          // .live | .imported(fileName: String); old recordings read as .live
var duration: TimeInterval?
var savedTranslations: [String: [String]]?  // language code → translated lines (Milestone 5)
var savedSummaryTranslations: [String: String]?  // language code → translated summary
```

- **Reading old files:** add a custom decoder that fills in defaults when a field is missing.
- **Test:** check that a `recordings.json` saved by 1.2 loads correctly.

**Done when:**

- [x] `RecordingSession` owns the mic, the pipeline and saving; the app builds with no warnings.
- [ ] Recording works the same as 1.2 on a device.
- [x] Recordings saved in 1.x still load (checked by decoding a 1.2-format record).
- [ ] Force-quitting mid-recording recovers the transcript on the next launch (device test).
- [ ] A phone call pauses and resumes recording (device test).
- [ ] Unplugging headphones mid-recording keeps captioning (device test).

---

## Milestone 1 — Personalization

### Color themes

[Theme.swift](EchoAssist/Support/Theme.swift) is already set up for more themes.

- **Themes:** add cases to `EchoTheme`, for example Blue, Green, Orange, Pink and Graphite.
- **Colors:** each theme gets a folder in the asset catalog holding the same four colors (Primary, PrimaryFill, Container, Surface), each with a light and a dark version.
- **Saving the choice:** save the theme in `@AppStorage`. `EchoPalette.theme` changes from the fixed `.purple` to read that setting, and the app root re-renders when it changes.
- **System controls:** alerts, the search Cancel button and the text cursor take their color from one global accent set at build time. To recolor them, set the window's `tintColor` whenever the theme changes.
- **Picker:** a **Settings → Theme & Font** page with color swatches, linked from a new Personalization section. Light/Dark and text size stay in Accessibility, whose single-cell layout works around a SwiftUI row-gap bug and only fits inline controls.
- **Contrast:** every theme must meet WCAG AA contrast for white text on PrimaryFill, in both light and dark mode.
- **Shipped themes:** Purple, Blue, Green, Orange, Pink, Graphite.
- **Optional:** alternate app icons to match each theme.

### Fonts

Applies to captions, transcripts and summaries (see Decisions).

- **Options:**
  - Default, Rounded, Serif and Monospaced, which are system font designs.
  - **Atkinson Hyperlegible**, which is free under the OFL license and was designed for low-vision readers.
  - OpenDyslexic (OFL) left out for now.
- **One helper:** route caption, transcript and summary text through an `EchoFont` helper. Custom fonts must use `Font.custom(_:size:relativeTo:)` so they still scale with text size.
- **Settings:** a font picker on the Theme & Font page, each option drawn in its own font, with a sample transcript as a preview.
- **Registering the font:** at launch with `CTFontManagerRegisterFontsForURL`, since the generated Info.plist can't list `UIAppFonts`.
- **Licenses:** add the bundled fonts' license text to [AcknowledgementsScreen.swift](EchoAssist/Screens/AcknowledgementsScreen.swift).

**Done when:**

- [ ] A theme change shows up everywhere right away, including alerts and the search bar (device check).
- [x] Every theme passes the contrast check in light and dark mode (lowest pair: 4.9:1).
- [ ] Every font option scales from the smallest text size to the largest accessibility size without clipping (device check).

---

## Milestone 2 — Background recording + Live Activity

### Background recording

- **Project settings:** the Audio background mode (`UIBackgroundModes = audio`, in `EchoAssist/Info.plist`, since the generated Info.plist can't express it) and `NSSupportsLiveActivities = YES`.
- **What already works:** the models run on the CPU and Neural Engine, not the GPU, so iOS lets them keep running in the background. The orange mic dot appears on its own.
- **Force-quit:** a swipe-away still ends the recording, and nothing can prevent that. The draft saves from 0a mean almost nothing is lost.
- **Memory:** a background app holding about 800 MB of models is an early target when iOS needs memory. Test long sessions while other apps are running.
- **Battery:** measure the drain over a one-hour session. Consider a warning when Low Power Mode is on.

### Live Activity

- **New target:** `EchoAssistWidgets`, a widget extension with a Live Activity covering the Lock Screen and the Dynamic Island in its compact, expanded and minimal forms.
- **Shared code:** a `Shared/` folder compiled into both targets holds the activity's data, the intents, `EchoTheme` and the theme colors, so the activity is drawn in the recording's theme.
- **Timer:** `Text(timerInterval:)` counts up by itself, so the activity needs no updates for the timer.
- **Stop button:** stops through an App Intent (`LiveActivityIntent`), and the recording saves the same way as when stopped in the app.
- **Latest caption:** shown on the Lock Screen and in the expanded Dynamic Island, updated at most every 4 seconds.
- **Start from anywhere:** add a "Start captioning" control for Control Center and the Action button through `AudioRecordingIntent`. That's Apple's approved way to start recording while the app is in the background, and Milestone 6 may rely on it.
- **Notifications:** none for a normal recording, since the Live Activity and the mic dot already show it's running. One is posted when captioning pauses and can't resume by itself while the app is off screen. Permission is requested as *provisional*, so there's no prompt.
- **Leftovers:** activities left behind by a force-quit are ended at launch.

**Done when:**

- [x] Extension builds and is embedded; background mode and Live Activity keys are in the built Info.plist.
- [ ] A 60-minute recording with the screen locked, a phone call in the middle and a Stop from the Lock Screen saves one complete transcript (device test).
- [ ] Recording can be started from Control Center while the app is closed (device test).

---

## Milestone 3 — Import audio

### Ways to import

- **In the app:** an Import button in Past Recordings that opens a file picker for audio and video files.
- **Share Extension:** share straight from Voice Memos or Files. *Not built yet — a follow-up after 2.0's core.*

### How it's processed

1. Copy the file into a temporary folder. For video, pull out the audio track.
2. Read it as 16 kHz mono with `AVAssetReader`, which handles audio and video files alike.
3. Feed it through the **same streaming pipeline as live captions**, as fast as the models go (over 50× real time). This borrows the recording session's loaded models instead of loading a second copy, so an import and a live recording take turns. Streaming keeps memory flat for long files; the batch model's accuracy edge (2.16% vs 2.21% WER) wasn't worth a second set of models in memory.
4. The diarizer runs alongside, so imported recordings get speaker labels like live ones.
5. Put the transcript together with the existing `TranscriptAssembler`, then summarize as usual.
6. Save with `origin: .imported(fileName:)` and `audioFileName: nil`.
7. **Delete the temporary copy**, whether the import succeeded, failed or was cancelled. Only the original file's name is kept, for display.

### Interface

- **Language:** the import sheet asks what language the recording is in, set to the default speaking language. *Added with Milestone 4.*
- **Progress:** an in-progress row in Past Recordings ("Transcribing… 42%") that can be cancelled.
- **Long files:** run long imports as a `BGContinuedProcessingTask`, so they keep going with system progress after the person leaves the app.
- **Imported icon:** mark imported recordings on [RecordingCard.swift](EchoAssist/Widgets/RecordingCard.swift) with an SF Symbol such as `square.and.arrow.down`, plus an "Imported from *file.m4a*" line on the detail screen. Give the icon a VoiceOver label ("Imported").
- **Memory:** the file is streamed through in the reader's small buffers, never held whole.
- **Date:** the file's own recording date when it has one (Voice Memos and the Camera write it), otherwise the import date.
- **Privacy copy:** state that imported files are read once and not kept.

**Done when:**

- [x] File reading checked on a Mac: AIFF and AAC decode to 16 kHz mono with the right length.
- [ ] A 30-minute Voice Memo with two people imports with speaker labels and a summary (device test).
- [ ] The import still finishes if the person leaves the app partway through (device test).
- [x] No copy of the audio remains afterwards: the work folder is deleted in a `defer`, so success, failure and cancel all clean up.

---

## Milestone 4 — Languages

### 4a. Test before committing: which speech model handles other languages

The current model, `parakeet-unified-en`, is English-only. Compare these on accuracy, delay, language coverage, download size and word timings (the speaker matching needs timings):

- **Apple SpeechAnalyzer / SpeechTranscriber:** on-device, many languages, downloads managed by iOS, word timings through `.audioTimeRange`.
- **FluidAudio Nemotron Multilingual:** 9 languages, each a separate download that we manage.

**Decision:** keep Parakeet for English and use SpeechTranscriber for every other language. `AppleSpeechEngine` feeds SpeechAnalyzer the same 16 kHz samples the diarizer gets, stamped on the session clock, and turns its timed results into the same `TokenTiming`s Parakeet produces, so the transcript assembler and speaker attribution work unchanged. Checked on a Mac: Spanish comes back one timed run per word, Mandarin one per character. Languages written without spaces (Chinese, Japanese, Thai) are joined without them.

### 4b. A combined language manager

Grow [TranslationLanguageCenter.swift](EchoAssist/Support/TranslationLanguageCenter.swift) into a `LanguageCenter` that tracks, for each language:

- **Speech recognition:** whether its assets are installed and whether they can be downloaded.
- **Translation:** whether each specific source-to-target pair is available, not just each target language.
- **Enabled list:** the user's chosen languages, saved in `@AppStorage`.

Replace the fixed 7-language `TranslationLanguage` enum with a catalog based on `Locale.Language`, so adding a language means adding an entry rather than writing new code.

### 4c. Settings → Languages

*Built with one simplification:* "default speaking language" and "last language used" are one setting. The chip on the recording screen and the picker in Settings change the same value.

This replaces the current Translation page ([TranslationLanguagesScreen.swift](EchoAssist/Screens/TranslationLanguagesScreen.swift)).

- **Default language:** a "Default speaking language" picker.
- **Language list:** each language has an on/off toggle and shows whether its transcription and translation downloads are ready.
- **Enabling:** turning a language on starts the downloads it needs. iOS asks the user to confirm translation downloads.
- **Deleting:** keep the existing explanation that translation downloads belong to iOS, so the app can't delete them.

### 4d. Recording and transcript screens

- **Before recording:** a language chip in the recording screen's header, set to the last language used.
- **Saving:** each recording stores `sourceLanguage`.
- **Translate menu** ([TranslationWidget.swift](EchoAssist/Widgets/TranslationWidget.swift)):
  - The first item is **"None (English)"**, or whatever the recording's language is, and it shows the original text.
  - Only enabled languages appear, and the recording's own language is left out.
  - Pairs iOS can't translate are hidden.
- **Summaries:** written in the recording's language. If Apple's on-device model (`SystemLanguageModel`) doesn't support that language, fall back to a snippet of the transcript. When a translation is selected, translate the summary too and cache it in `savedSummaryTranslations`.
- **Copy to update:**
  - the "Captions are English" text on the Languages screen
  - onboarding
  - [README.md](README.md)
  - the privacy page ([docs/privacy.html](docs/privacy.html); the app links to it)

**Done when:**

- [ ] A Spanish conversation captions live in Spanish with speaker labels (device test).
- [ ] It saves as "None (Spanish)" with a Spanish summary (device test).
- [x] The translate menu leaves out the recording's own language and offers "None (<language>)" first.
- [x] Recordings from 1.x read as English, so they show "None (English)".
- [x] Translations and translated summaries are saved on the recording, so each language is translated once.

---

## Milestone 5 — Live translation

### How it works

- **Session:** use `TranslationSession(installedSource:target:)`, new in iOS 26. It doesn't need a view, so it can live inside `RecordingSession`.
- **Downloads:** live translation only offers language pairs that are already installed, so no download prompt can appear mid-conversation.
- **Translate by sentence:** a monologue stays one growing caption block, so waiting for the block to close would lag far behind. Split the open block at sentence-ending punctuation and translate each finished sentence. The unfinished tail shows in the original language in a lighter shade, then switches once translated.

### Interface

- **Picking a language:** the same translate button as the transcript screen, floating on the captions card. It only lists pairs already downloaded; it can be turned on before or during a recording, and carries over to the next recording.
- **Display:** a choice between "Translation Only" and "Original and Translation" (the default), in the same menu. In "Original and Translation", each translated block sits under its original in the accent color.
- **Sentences:** `NLTokenizer` splits sentences, so abbreviations like "Dr." don't cut one short. Checked on a Mac for English, Spanish and Mandarin.

### Saving

Store the live translation in `savedTranslations` so the saved recording opens already translated. On Stop, the session waits up to 5 seconds for the last sentences; if any line still isn't translated, nothing is saved and the transcript screen translates it on demand instead.

### Risks to test

- Whether translation keeps running in the background.
- Whether the speech model and translation compete for the Neural Engine on the oldest supported iPhone.

**Done when:**

- [ ] Translated captions trail the original captions by about 2 seconds or less (device test).
- [ ] The saved recording opens with the live translation, without translating again (device test).

---

## Milestone 6 — Apple Watch companion (dropped)

> **Dropped on December 4, 2026.** It was built (commit `074dcc3`) and then removed before release: it didn't add enough over the phone screen and the Live Activity to be worth keeping. It can be restored from git history. The notes below record what it did.

### Approach

The phone does all the processing; the Watch shows the results and controls recording. New watchOS 26 target, with the two devices talking through WatchConnectivity.

### Features

- **Start/Stop** and an elapsed-time counter.
- **Live captions:** the last few lines, in large text, with each speaker in a different color.
- **Speaker-change taps** on the wrist, following the existing haptics setting.
- **Smart Stack widget or complication** to start captioning quickly. *Not built yet: it needs a watchOS widget extension, a third new target. Follow-up.*
- **Optional:** a read-only list of recent recordings with their summaries. *Not built.*

### Data

The phone sends a small snapshot (state, timer, language, the last 5 caption blocks capped at 280 characters each) at most about 3 times a second, only when something changed. State changes also go to the application context, so the Watch app shows the right screen when it opens. Message types live in `WatchShared/`, compiled into both apps.

### Starting from the Watch

iOS doesn't let an app start the mic from the background except through `AudioRecordingIntent`, and a WatchConnectivity message isn't one. So Start from the Watch works when the iPhone app is open; otherwise the Watch says "Open EchoAssist on your iPhone to start captioning." Stop and Resume work either way. The Control Center control from Milestone 2 is the way to start with the phone in a pocket.

### Not planned

Using the Watch's own mic, or running models on the Watch. The models are about 800 MB and too heavy for it.

**Done when:**

- [x] Watch app builds and is embedded in the iPhone app with the right companion bundle ID.
- [ ] Captions show on the Watch within about a second of showing on the phone (device test).
- [ ] Recording can be stopped from the Watch, and started from it while the iPhone app is open (device test).
- [ ] Speaker-change taps arrive on the wrist (device test).

---

## Across all milestones

- **Testing:**
  - loading 1.x recordings
  - one-hour background sessions
  - interruptions
  - low storage while models download
  - performance on the oldest supported iPhone
- **Accessibility:**
  - VoiceOver labels for every new icon and control
  - the Live Activity at large text sizes
  - contrast for every theme
- **Privacy:** update the policy page, the privacy manifest ([PrivacyInfo.xcprivacy](EchoAssist/PrivacyInfo.xcprivacy)) and the App Store text to cover background mic use and imported files.
  - [x] [docs/privacy.html](docs/privacy.html), now the only copy (Settings links to it): background captioning, the Live Activity and its notification, non-English captions, imported audio, saved translations, iOS language downloads, and the Watch.
  - [x] Privacy manifest checked: no new required-reason APIs (the import reads the recording date from the file's metadata through AVAsset, not file timestamps), so it is unchanged.
  - [ ] App Store description and privacy answers (not in the repo).
- **Onboarding:** add pages for languages, import and live translation.
  - [ ] Not done yet. The current pages are still accurate, but none show the new features. The pages need new demo clips, which have to be recorded on a device.
- **README:** update the feature list and the speech pipeline section for the new models.
  - [x] Done, along with the app structure and requirements.
- [x] Version set to 2.0 for every target.
