# Full Company

A macOS app that gives you the whole cast. Open a play script and it speaks everyone
else's lines, with feeling, while it listens to you say yours. Or direct: sit back and
watch the entire play.

It was called Scene Reader at first. The code, and the folders and settings on your Mac,
still use that name, so nothing you had is lost.

## Build and run

Requires macOS 14 or later and Apple's command line tools
(`xcode-select --install`).

```bash
./build.sh && open "Full Company.app"
```

The first time you rehearse, allow the microphone, and speech recognition if asked.
macOS 26 and later has a steadier recognizer, which is used when its English model is
on the Mac. The older one also needs **Dictation** switched on in System Settings →
Keyboard. You can drag the built app into your Applications folder.

## Updating

Open **Full Company → Settings** (⌘,) and press **Check for Updates**. The app
downloads the latest source from this repository, builds it on your Mac and
replaces itself, so it needs the command line tools above. macOS asks for the
microphone and speech recognition again after each update.

## Using it

The first time, choose the folder where you keep your scripts, then the voices to
install. Every PDF in that folder, or in folders inside it, becomes a production
with its cover and name. Control-click one to rename it.
Each production takes its colours from its cover. Scans take a few seconds
to read the first time; the result is kept, and new scripts are read while the
productions are on screen.

1. Click a production, or drop in any script (PDF or `.txt`). It joins the others.
2. In **Full Production**, choose your role: a character, or **Director** to watch, and check everyone's guessed
   gender and voice.
3. Pick a part and **Start Rehearsal**.

If a character puts on a voice in one part, tick **Override voice** next to their
name there. The rest of the play keeps their usual voice.

To make a character sound higher or lower, use the **Pitch** slider under their name
in **Full Production**. Let go of it to hear them. It works with every voice and
doesn't record anything again.

The rehearsal shows the script like song lyrics, over a blurred copy of its first
page. Your words light up as they are heard, and the scene continues when you have
finished the line. Wear headphones if you can. With AirPods, pick the Mac's own
microphone in System Settings → Sound → Input, or partner voices will sound muffled.

To run the whole show, press **Rehearse from the Top** in **Full Production**. It goes through
every part you're in, one after another, and leaves out the others.

To go over only your own part, press **Rehearse Just My Lines** next to it. Every line you
have comes with the line before it and the line after it, and at the end of each scene the
app shows and says that your part in it is over, then goes on to the next one you're in.

As the **Director** you play nobody: every line is spoken for you, the microphone stays off, and
one part follows the next. **Watch from the Beginning** in **Full Production** plays the whole show.
The voices follow your notes in **Script** and **Delivery Notes…**, which now cover the entire cast.
Press N for the next part.

| Key | Action |
| --- | --- |
| Space | Skip to the next line |
| ← | Go back a line |
| R | Repeat your cue |
| L | "Line!": hear your own line |
| P | Pause |
| D | Read stage directions, or leave them out |
| H | Hide your lines until you say them |
| T | Show your tone as you speak |
| Esc | Leave the rehearsal |

Click any line to jump to it. Move the mouse to see the buttons; they fade away
while you work. **My cues only** plays just the line before each
of yours. **Let me cut in** listens during the last few seconds of a
partner's line (the slider sets how many): start yours, and they stop talking. It works best with
headphones. **Hide my lines** blanks your words until you say them.

## Voices

Choose who speaks your partners' lines in **Full Company → Settings** (⌘,). You can
install and remove voices there too. All of them are free and run entirely on your
Mac.

| Engine | Sound | Download |
| --- | --- | --- |
| Mac (Built-in) | Robotic. Premium voices are better: System Settings → Accessibility → Spoken Content (or Read & Speak) → System Voice → Manage Voices | None |
| [Kokoro](https://github.com/thewh1teagle/kokoro-onnx) | Human, but even in tone | 450 MB |
| [Qwen](https://github.com/QwenLM/Qwen3-TTS) | Acts each line. Twelve voices from child to seventies | 3.1 GB, Apple silicon |
| [Ming](https://huggingface.co/inclusionAI/Ming-3.0-tts-0.5B) | Restrained emotion, five voices | 3 GB, Apple silicon |

You can also install them with `sh setup-voices.sh`, adding `qwen`, `ming` or `listener` for
those. They live in `~/Library/Application Support/SceneReader`. Recorded lines are kept in `~/Library/Caches/SceneReader`, so
repeats start at once.

Qwen and Ming take direction. Notes such as "(near weeping with hurt anger)" come
from the script, and a feeling carries on through a character's next few lines.
**Delivery Notes…** shows the note for every line, where you can change it and hear
the result. These engines need a moment per line, so **Start Rehearsal** sets the stage first: it
records whatever your partners need, then begins. **Start Now** skips the wait.
Partners' other reactions are recorded while you rehearse.

Where the script says nothing about a line, the Mac works it out. With Apple Intelligence
on macOS 26 or later, its own language model first reads the whole scene, stage directions
included, and then decides what each character feels as they answer. The script never leaves
the Mac. The script's directions, your marks and your own notes always win, and **Fill in feelings
from the whole scene** in Delivery Notes turns this off. It takes up to half a minute, once per part.

Qwen copies the mood of the recording it takes a voice from, so `voices/moods` has each voice
angry, sad, afraid and happy as well as calm, where a good enough take turned up. Strong
feelings start from those.
`tools/make_moods.py` made them.

### Sound effects

Where a stage direction asks for a sound, such as low flying planes, a knock or a train whistle,
Full Company plays it, and your partners wait a moment for it to be heard. It gets quieter while anyone speaks.
**Sound Effects…** on a part's page lists them, to hear or switch off one by one.

The 25 sounds are built in, so there is nothing to download. They are public domain recordings from
[Freesound](https://freesound.org), credited in `effects/README.md`. `tools/make_effects.py` made them.

### The app's own sounds

An orchestra tunes as Full Company opens, buttons are footsteps on a stage, and pages rustle as you
turn to another part. They are silent in a rehearsal and while the microphone listens.
**Settings… > Sounds** switches off either the orchestra or the rest. These are also public domain
recordings, credited in `interface/README.md`.

### Marking up the script

Switch a part from **Practice** to **Script** to read it as a page. Click a line to
write a note next to it:

- **Just for me** is a private note. It appears above the line when you rehearse.
- **About a character**, such as "Father is resigned", directs the voices, from that
  line to the end of the part or for that line only. Father plays it, and with Qwen
  whoever answers him is told about it too, even if Father is you. Ming only follows
  the feeling itself; Kokoro and the Mac's voices can't take direction.

Control-click a line to highlight it or hear it.

The search at the top right (⌘F) finds words anywhere in the play, whatever their capitals
or punctuation. Return goes to the next line, into later parts too, and Escape clears it.

If a line was scanned or read wrong, double-click it to correct the words, or click
the name above to change who says them. **Split Line…** shares a line out between several
people: click the word where the next person starts, then choose who says each piece. You can
also add a role that isn't in the script. Return keeps the change and Escape drops it. The
PDF isn't changed; control-click the line and choose **Restore Original Line** to undo it.

### How your lines come across

Install the **Tone Listener** (324 MB, Apple silicon) from a part's **My delivery**
section or from Settings. It is
[emotion2vec+](https://github.com/ddlBoJack/emotion2vec), and it runs on your Mac.

- Press **Tone** (T) while you rehearse to see how a line feels as you say it, in the
  margin beside it. Taller bars are louder, and their colour is the feeling, which is
  named below them. It follows your last few seconds. When you finish, one word for the
  whole line stays there; point at it to see how it compares with your note.
- When a scene ends, a review lists your lines with the feeling each one gave, next
  to what the script or your notes ask for. Press play to hear yourself. Notes about
  volume and pace, such as "whispering" or "slowly", are compared with your other lines.
- With Qwen, partners react: they answer an angry, sad, happy or frightened reading
  differently from a plain one. A line whose delivery note you wrote yourself always follows your note.

It hears angry, sad, happy, afraid, disgusted, surprised or neutral, and nothing
finer. Restrained acting often sounds neutral to it, and it can be wrong, so treat
it as a second opinion. Recordings of you are deleted when you leave the rehearsal.

### Voice Check

If words go missing or the tone seems off, press **Check My Voice…** in Settings or on
a part's Practice page.

- **Words**: say a line and see what the Mac hears, which words it missed, and whether
  the microphone is too quiet, too loud or too noisy. **Copy Report** copies the details.
- **Feelings**: say a sentence plainly, then with each feeling. You see what the reader
  heard and what measurably changed in your voice (volume, pace, pitch), which tells a
  reading it missed from one that could go further. Press **Actor** to hear an actor play
  the same feeling. If the room is too noisy or echoey to trust the reader, it says so;
  echo takes at least three recordings to notice.

The actors are from [CREMA-D](https://github.com/CheyneyComputerScience/CREMA-D), under
the [Open Database License](http://opendatacommons.org/licenses/odbl/1.0/).

### Pronunciations

If people in the play call a character something else, such as Josef for Father, add
it under that character in **Full Production**. The app suggests names it notices.
Notes such as "Josef is resigned" then direct Father.

For someone who is talked about but never speaks, such as Hanus, add the name under
**Off Stage** in **Full Production**.

**Full Production** has a field under each character's name, and **All
Pronunciations…** lists every name found in the script. Write how each one
sounds, such as `RYE-ah` for Raja or `HAH-noosh` for Hanus, and press play to hear
it. The voices use it everywhere, including for "Raja's"; the script on screen
stays as it is. If a voice stumbles over the hyphens, try it as one word (`Hanoosh`).

## If the script comes out wrong

The app recognises speaker names written as `NORA:`, `NORA.`, or `NORA` on a
line by itself, plus `ACT`, `PART` and `SCENE` headings. A play with no headings is
divided into parts where its stage directions change the lighting or the place. Scanned PDFs are read with
on-device text recognition, which can make mistakes. If a scan already has text in
it, doubtful pages are read again and words that make no sense are corrected. If a script parses badly,
copy its text into a `.txt` file, fix it, and open that instead.

## Tests

The script parsing and line matching are tested with `swift test`, which needs
full Xcode on a Mac. Set `KOKORO_DIR` and `EXPRESSIVE_DIR` to the installed
folders to include the real voice models.
