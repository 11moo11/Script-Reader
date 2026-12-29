# Scene Reader

A small macOS app for running lines when you don't have a scene partner. It
reads a play script, speaks everyone else's lines, and listens while you say
yours.

## Build and run

Requires macOS 14 or later and Apple's command line tools
(`xcode-select --install`).

```bash
./build.sh && open "Scene Reader.app"
```

The first time you rehearse, allow the microphone and speech recognition.
Speech recognition also needs **Dictation** switched on in System Settings →
Keyboard. You can drag the built app into your Applications folder.

## Using it

1. Drop in your script (PDF or `.txt`).
2. Choose who you're playing and pick a scene.
3. Check the guessed genders and voices, then **Start Rehearsal**.

Your words turn green as they are heard, and the scene continues when you have
finished the line. Wear headphones if you can. With AirPods, pick the Mac's own
microphone in System Settings → Sound → Input, or partner voices will sound muffled.

| Key | Action |
| --- | --- |
| Space | Skip to the next line |
| ← | Go back a line |
| R | Repeat your cue |
| L | "Line!": hear your own line |
| P | Pause |
| Esc | Leave the rehearsal |

Click any line to jump to it. **My cues only** plays just the line before each
of yours. **Hide my lines** blanks your words until you say them.

## Better voices

In System Settings → Accessibility → Spoken Content (called Read & Speak on
newer versions) → System Voice → Manage Voices, download some Enhanced or
Premium English voices, including a few male ones. Then press **Refresh
Voices**.

## If the script comes out wrong

The app recognises speaker names written as `NORA:`, `NORA.`, or `NORA` on a
line by itself, plus `ACT` and `SCENE` headings. Scanned PDFs are read with
on-device text recognition, which can make mistakes. If a script parses badly,
copy its text into a `.txt` file, fix it, and open that instead.

## Tests

The script parsing and line matching are tested with `swift test`, which needs
full Xcode on a Mac.
