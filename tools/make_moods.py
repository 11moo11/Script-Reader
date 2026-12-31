"""Records each Qwen voice in four moods, for voices/moods.

    make_moods.py QWEN_FOLDER LISTENER_FOLDER OUT VOICE...

A voice that is copied from a calm recording stays calm, whatever it is told.
Copied from an angry one it can be angry. So here every voice speaks an angry,
sad, frightened and happy sentence, again and again, until the tone reader
hears the mood and it still sounds like the same person.

Run it with the Python that setup-voices.sh installs. It takes a few minutes
for each voice. Only needed when a voice or its description is added or changed.
"""
import json
import os
import re
import sys

import numpy as np
import soundfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.append(os.path.join(HERE, "..", "voices"))
import expressive_server  # noqa: E402
import tone_server  # noqa: E402

MOODS = {
    "angry": ("furious, shouting with rage", [
        "How could you do this to me? I trusted you, and you lied to my face!",
        "Get out! I don't want to hear another word from you, not one!"]),
    "sad": ("heartbroken, close to tears, slow and quiet", [
        "I waited for you all night. You never came home, and now it's too late.",
        "She's gone. I keep setting a place for her at the table, and she's gone."]),
    "afraid": ("terrified, trembling, breathless", [
        "Did you hear that? Somebody's out there. Please, don't open the door.",
        "Oh God, they're coming. They're on the stairs! What do we do, what do we do?"]),
    "happy": ("overjoyed, laughing with delight", [
        "You're here! Oh, I can't believe it, you're really here! Come in, come in!",
        "We did it! We actually did it! Oh, this is the best day of my life!"]),
}
# Fear is the hardest to hear. Every other pair of takes is told this instead.
OTHERWISE = {"afraid": "panicking, voice shaking with fear, barely able to speak"}
RATE = 24000
# Good enough to stop looking, and good enough to keep.
GREAT, FAIR = (0.9, 0.5), (0.6, 0.75)


def timbre(audio):
    """What a voice sounds like, apart from what it says (mean and spread of
    its mel-frequency cepstrum)."""
    from scipy.fft import dct

    size, step = int(RATE * 0.025), int(RATE * 0.01)
    frames = np.lib.stride_tricks.sliding_window_view(audio, size)[::step] * np.hanning(size)
    power = np.abs(np.fft.rfft(frames, 1024)) ** 2
    mel = np.linspace(*(2595 * np.log10(1 + np.array([100, 7600]) / 700)), 42)
    edges = 700 * (10 ** (mel / 2595) - 1)
    bins = np.fft.rfftfreq(1024, 1 / RATE)
    bank = np.array([np.clip(np.minimum((bins - a) / (b - a), (c - bins) / (c - b)), 0, None)
                     for a, b, c in zip(edges, edges[1:], edges[2:])])
    energy = power.sum(1)
    voiced = np.log(power[energy > np.percentile(energy, 40)] @ bank.T + 1e-9)
    cepstrum = dct(voiced, axis=1, norm="ortho")[:, 1:20]
    return cepstrum.mean(0), cepstrum.std(0)


def distance(a, b):
    """Real actors are 0.4 to 0.7 from their own calm voice when they emote."""
    return float(np.sqrt((((a[0] - b[0]) / (0.5 * (a[1] + b[1]))) ** 2).mean()))


class Studio(expressive_server.Qwen):
    """Qwen, exaggerating the difference a direction makes."""

    def __init__(self, folder):
        super().__init__(folder)
        talker = type(self.model.talker)
        plainly, prepare = talker.__call__, self.model._prepare_icl_generation_inputs
        self.strength, self.plain, start, cache = 1, None, [], []

        def call(this, x, **options):
            logits, hidden = plainly(this, x, **options)
            if self.strength == 1:
                return logits, hidden
            if start:
                cache[:] = [this.make_cache()]
                x = start.pop()
            even, _ = plainly(this, x, **{**options, "cache": cache[0]})
            return even[:, -1:] + self.strength * (logits[:, -1:] - even[:, -1:]), hidden[:, -1:]

        def prepare_both(*args, **options):
            directed, self.direction = self.direction, self.plain
            start[:] = [prepare(*args, **options)[0]]
            self.direction = directed
            return prepare(*args, **options)

        talker.__call__ = call
        self.model._prepare_icl_generation_inputs = prepare_both

    def take(self, describe, calm, note, text, seed, copied):
        self.mx.random.seed(seed)
        if copied:
            self.strength = 3
            self.plain = describe + " Speaking naturally and evenly."
            self.direction = describe + f" This line is spoken {note}."
            results = self.model._generate_icl(text=text, ref_audio=calm, ref_text=expressive_server.NEUTRAL,
                                               language="English", repetition_penalty=1.05, max_tokens=130)
        else:
            self.strength = 1
            results = self.model.generate_voice_design(text=text, language="English", max_tokens=130,
                                                       instruct=describe + f" Speaking {note}.")
        audio, rate = self.join(results)
        if audio.ndim != 1 or not 2 < len(audio) / rate < 9.5:
            return None
        return self.tidy(audio, rate)


# So that it finds the calm recordings the app made.
Studio.__name__ = "Qwen"


def main(model, listener, out, voices):
    source = open(os.path.join(HERE, "../Sources/SceneReaderCore/VoiceEngine.swift")).read()
    describe = dict(re.findall(r'init\(id: "(\w+)".*?description: "([^"]+)"', source, re.S))
    studio, listener = Studio(model), tone_server.Listener(listener)
    os.makedirs(out, exist_ok=True)
    for voice in voices:
        studio.strength = 1
        calm = studio.reference(voice, describe[voice])
        own = timbre(np.array(calm))
        for mood, (note, texts) in MOODS.items():
            if os.path.exists(os.path.join(out, f"{voice}_{mood}.txt")):
                continue
            best, closest = None, (0, 0)
            # Copies of the calm voice first. They sound most like it.
            for i in range(24):
                text = texts[i % 2]
                told = OTHERWISE.get(mood, note) if i % 4 > 1 else note
                audio = studio.take(describe[voice], calm, told, text, 200 + i, copied=i < 14)
                if audio is None:
                    continue
                path = os.path.join(out, f"{voice}_{mood}.take.wav")
                soundfile.write(path, audio, RATE)
                heard, off = float(listener.listen(path)[mood]), distance(timbre(audio), own)
                os.remove(path)
                closest = max(closest, (heard, -off))
                if heard >= FAIR[0] and off <= FAIR[1] and (best is None or off < best[1]):
                    best = heard, off, audio, text
                if best and best[0] >= GREAT[0] and best[1] <= GREAT[1]:
                    break
            if best:
                soundfile.write(os.path.join(out, f"{voice}_{mood}.ogg"), best[2], RATE)
                with open(os.path.join(out, f"{voice}_{mood}.txt"), "w") as file:
                    file.write(best[3] + "\n")
            print(voice, mood, f"{best[0]:.2f} {best[1]:.2f} after {i + 1}" if best else f"none good enough, at best {closest[0]:.2f} {-closest[1]:.2f}", flush=True)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:])
