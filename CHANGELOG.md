# Changelog

## Unreleased

- Subtitles for anything your Mac plays: turn them on in the fnota menu. TinyASR recognizes Russian, English and Ukrainian speech, and an installed translation model shows it in your language. Choose the language in Settings → Browser translation. Everything stays on your Mac; macOS asks once for access to system audio.
- After live dictation with TinyASR, fnota listens to the whole recording once more and corrects the text it has just inserted. It changes nothing if you have already moved the cursor or edited the text.
- TinyASR uses a separate, more accurate English model. If TinyASR is already installed it keeps working; choose **Update** next to it in Settings to download the new model (35 MB).
- Updated the tinyasr library to 0.2.0. It is now under Apache-2.0, so the `fnota-tinyasr` program is no longer under the GPL.

## fnota 0.1.7

- Added Apple Dictation, the on-device recognition built into macOS. Words appear as you speak. It recognizes one language at a time; choose it next to the model.
- Apple Dictation is the default for new installations. If you already use another model, it stays selected.

## fnota 0.1.6

- Added the TinyASR model for Russian, English and Ukrainian, a download of about 40 MB. Text can appear by word as you speak, by sentence, or after recording. fnota picks the language of each recording, and considers Ukrainian only when it is among your macOS languages.
- TinyASR, inserting by word, is the default for new installations. If you already use another model, it stays selected.
- Model downloads now show their progress, and the reason if they fail, next to the model. A dropped connection resumes automatically.

## fnota 0.1.5

- The Codex dot in the menu bar stays white when Keep awake is on.

## fnota 0.1.4

- Added Claude limits to the menu and menu bar when Claude Code is installed and signed in with a subscription. With Codex also running, the menu bar shows both numbers. A black dot (white on a dark menu bar) marks Codex and an orange dot marks Claude.
- Fn key combinations such as Fn+Delete no longer start dictation. If another key follows within a second of pressing Fn, fnota discards the recording.
- Dictation now works when the audio output has no mute control, as with some HDMI and USB devices. Sound keeps playing on those outputs.
- fnota now shows a short message when something needs attention: dictation was copied but not inserted, access is missing, or translation failed. Translations of text that cannot be replaced appear there too.
- Translating selected text keeps line breaks and indentation.
- Page translation no longer blocks fnota while the browser is busy. It continues in its tab when you switch to another one.
- Long recordings are split at a quiet moment instead of exactly every 25 seconds.
- Dictation continues when the microphone changes, as when headphones disconnect. If no microphone is left, fnota recognizes what was recorded.

## fnota 0.1.3

- Recover Codex limits after a missed launch notification at login. Check again when the menu opens and once a minute while Codex is unavailable.

## fnota 0.1.2

- Updated the application and Settings icons with the final transparent fn artwork for light and dark appearances.

## fnota 0.1.1

- Centered the fn glyph inside the viewfinder frame using transparent vector artwork for Settings and the application icon.

## fnota 0.1.0

- Added Codex limits and a compact Keep awake indicator.
- Updated the light and dark app icons and recording wave.
- Improved live dictation targeting and isolated recognition and translation in separate processes.


- Added Parakeet Ultra as a downloadable local model for multilingual dictation after recording.

## 0.1.0 Preview 8

- Added GigaAM-v4 RNNT for live Russian and English dictation with punctuation.
- Added GigaAM-v4 CTC for Russian and English dictation with punctuation after recording.
- Browser translation permission issues appear in the relevant section of Settings and no longer trigger the global Settings badge.

## 0.1.0 Preview 7

- Added a soft, voice-reactive wave inside the bottom edge of the dictation window.
- Added experimental local live Russian dictation with T-one and mode labels in the model list. Other models continue to insert the full transcript after recording. Live insertion depends on the focused editor.

## 0.1.0 Preview 6

- Added light and dark app icons. Settings follows the window appearance, and the bundled layered icon supports macOS icon appearance controls.


## 0.1.0 Preview 5

- Removed the background from the icon artwork so macOS draws a single icon tile.


## 0.1.0 Preview 4

- Updated the app icon in Finder and Settings. The menu bar keeps its fn symbol.

## 0.1.0 Preview 3

- Simplified the keyboard layout correction description in About fnota and the public documentation. Third-party attribution remains in the bundled license notices.

## 0.1.0 Preview 2

- Added a keyboard layout correction section to **About fnota**. It covers setup, correction after Space, and undo with Esc.
- Published the README, build guide, release notes, and installation instructions in English.

## 0.1.0 Preview

- Added optional keyboard layout correction. fnota uses the two languages enabled in macOS and shows the active pair in settings.
- Added undo with Esc, secure-input and app exclusions, and a pause when a conflicting switcher is detected.
- Added a pink Keep Awake indicator beside the menu bar icon.

## Earlier development

- The local browser translation prototype became a native macOS menu bar app with double-press fn to translate.
- Added on-device dictation, text insertion, downloadable models, and permission settings.
- Added Keep Awake and its optional closed-lid helper.
- Added the settings sidebar and About fnota page.

The first public commit records the source as it existed at publication. Earlier Git commits were unavailable in the working copy.
