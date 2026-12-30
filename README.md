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

## Updating

Open **Scene Reader → Settings** (⌘,) and press **Check for Updates**. The app
downloads the latest source from this repository, builds it on your Mac and
replaces itself, so it needs the command line tools above. macOS asks for the
microphone and speech recognition again after each update.

## Using it

1. Drop in your script (PDF or `.txt`).
2. Choose who you're playing and pick a scene.
3. Check the guessed genders and voices, then **Start Rehearsal**.

The rehearsal shows the script like song lyrics, over a blurred copy of its first
page. Your words light up as they are heard, and the scene continues when you have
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

Click any line to jump to it. Move the mouse to see the buttons; they fade away
while you work. **My cues only** plays just the line before each
of yours. **Let me cut in** listens during the last few seconds of a
partner's line (the slider sets how many): start yours, and they stop talking. It works best with
headphones. **Hide my lines** blanks your words until you say them.

## Natural voices

The Mac's standard voices sound robotic. [Kokoro](https://github.com/thewh1teagle/kokoro-onnx)
is a free, open-source model that sounds far more human and runs entirely on
your Mac. Install it once:

```bash
sh setup-voices.sh
```

It downloads about 450 MB into
`~/Library/Application Support/SceneReader/kokoro`; delete that folder to
remove it. Then reopen Scene Reader, or press **Refresh Voices**. Characters get
Kokoro voices automatically. Lines are generated as the rehearsal starts and
kept in `~/Library/Caches/SceneReader`, so repeats start at once.

Without Kokoro, download Premium English voices in System Settings →
Accessibility → Spoken Content (or Read & Speak) → System Voice → Manage Voices.

## If the script comes out wrong

The app recognises speaker names written as `NORA:`, `NORA.`, or `NORA` on a
line by itself, plus `ACT`, `PART` and `SCENE` headings. A play with no headings is
divided into parts where its stage directions change the lighting or the place. Scanned PDFs are read with
on-device text recognition, which can make mistakes. If a scan already has text in
it, doubtful pages are read again and words that make no sense are corrected. If a script parses badly,
copy its text into a `.txt` file, fix it, and open that instead.

## Tests

The script parsing and line matching are tested with `swift test`, which needs
full Xcode on a Mac.
