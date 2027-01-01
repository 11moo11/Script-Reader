"""Makes the app's sound effects, effects/*.m4a, and the sounds of its buttons,
interface/*.m4a, from public domain recordings.

    make_effects.py [CACHE_FOLDER]

The clips are from FSD50K (sounds shared on Freesound), and only ones their
authors gave away under CC0. Each is trimmed, leveled and compressed. The
results are in the repository, so this is only needed to change a sound. Run
it with the Python that setup-voices.sh installs for the expressive voices.
"""
import os
import subprocess
import sys
import tempfile
import urllib.request

import numpy as np
import soundfile

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
SOURCE = "https://huggingface.co/datasets/Fhrozen/FSD50k/resolve/main/clips"
RATE = 44100
# name in the app: clip (its number is the one on Freesound), start and length in seconds
SOUNDS = {
    "plane": ("dev/330816", 0, 13), "whistle": ("dev/125840", 0, 3),
    "train": ("dev/188240", 0, 16.5), "departing": ("eval/9922", 3.5, 8.2),
    "siren": ("dev/96973", 0, 11), "trucks": ("dev/134898", 1, 11),
    "open": ("dev/93771", 0.3, 2), "close": ("eval/151983", 1.6, 2.4),
    "slam": ("dev/36828", 0, 1.8), "knock": ("dev/413270", 0.4, 2.2),
    "lock": ("dev/235661", 0.3, 2.7), "doorbell": ("eval/69385", 0.6, 5),
    "phone": ("dev/267199", 0, 7), "glass": ("dev/245410", 0, 2.7),
    "footsteps": ("eval/407450", 1.2, 7), "bell": ("dev/426217", 0, 12),
    "thunder": ("dev/434352", 4.6, 11), "rain": ("dev/333509", 0, 20),
    "gunshot": ("dev/427592", 0, 1.7), "explosion": ("dev/182429", 0, 3),
    "dog": ("eval/253754", 1.2, 1.9), "applause": ("dev/198938", 1.2, 8.5),
    "clock": ("dev/323626", 0, 9),
}


def clip(name, cache):
    path = os.path.join(cache, os.path.basename(name) + ".wav")
    if not os.path.exists(path):
        urllib.request.urlretrieve(f"{SOURCE}/{name}.wav", path)
    audio, rate = soundfile.read(path, dtype="float32", always_2d=True)
    assert rate == RATE, name
    return audio.mean(axis=1)


def marching(cache):
    """A column of soldiers: single steps on wood, many at once and never quite together."""
    walk = clip("eval/407450", cache)
    level = np.convolve(np.abs(walk), np.ones(441) / 441, "same")
    length = int(0.4 * RATE)
    starts, last = [], -RATE
    for i in np.flatnonzero(level > 0.35 * level.max()):
        if i - last > 0.3 * RATE:
            starts.append(max(0, i - 600))
            last = i
    steps = [walk[s:s + length] for s in starts if s + length < len(walk)]
    steps = [step / np.abs(step).max() * np.linspace(1, 0, length) ** 0.5 for step in steps]
    random = np.random.default_rng(7)
    out = np.zeros(11 * RATE, dtype="float32")
    for beat in range(18):
        for _ in range(14):
            step = steps[random.integers(len(steps))]
            speed = random.uniform(0.75, 1.1)
            step = np.interp(np.arange(0, length - 1, speed), np.arange(length), step)
            at = int((0.1 + beat * 0.56 + abs(random.normal(0, 0.05))) * RATE)
            out[at:at + len(step)] += step * random.uniform(0.3, 1)
    return out


def wind(cache):
    """The rush of real wind, with a faint howl. More of it sounds like a siren."""
    howl, rush = clip("dev/407013", cache), clip("dev/420312", cache)
    length = min(len(howl), len(rush))
    return 0.15 * howl[:length] / howl.std() + rush[:length] / rush.std()


def soften(audio, highest):
    """Takes the edge off: nothing much above `highest` Hz."""
    spectrum = np.fft.rfft(audio)
    frequencies = np.fft.rfftfreq(len(audio), 1 / RATE)
    return np.fft.irfft(spectrum / np.sqrt(1 + (frequencies / highest) ** 4), len(audio))


def interface(cache):
    """An orchestra tuning, five steps on a stage for buttons, and five takes of a page turning."""
    heels = soften(clip("dev/272492", cache), 3000)

    def step(near):
        """The step around this second, slower and so lower: a soft shoe, not a heel."""
        around = heels[int((near - 0.05) * RATE):int((near + 0.3) * RATE)]
        begin = np.flatnonzero(np.abs(around) > 0.2 * np.abs(around[:RATE // 7]).max())[0] - RATE // 100
        taken = around[max(0, begin):][:int(0.17 * RATE)]
        taken = np.interp(np.arange(0, len(taken) - 1, 0.8), np.arange(len(taken)), taken)
        return taken * np.linspace(1, 0, len(taken))

    tuning = clip("dev/64385", cache)[int(0.6 * RATE):int(9.1 * RATE)].copy()
    tuning[:RATE // 2] *= np.linspace(0, 1, RATE // 2)
    tuning[-3 * RATE:] *= np.linspace(1, 0, 3 * RATE) ** 1.5
    page = soften(clip("dev/211246", cache), 6000)
    start = max(0, np.flatnonzero(np.abs(page) > 0.15 * np.abs(page).max())[0] - RATE // 100)

    def strokes(*parts):
        """Strokes of the paper, from and to these seconds, each running into the next."""
        overlap = int(0.04 * RATE)
        rise = np.sin(np.linspace(0, np.pi / 2, overlap))
        take = np.zeros(0)
        for begin, end in parts:
            stroke = page[int(begin * RATE):int(end * RATE)].copy()
            stroke[:overlap] *= rise
            if len(take):
                take[-overlap:] = take[-overlap:] * rise[::-1] + stroke[:overlap]
                stroke = stroke[overlap:]
            take = np.concatenate([take, stroke])
        return take

    steps = {f"step{i + 1}": step(near) for i, near in enumerate((1.38, 2.38, 2.87, 3.89, 4.37))}
    return steps | {"tuning": tuning,
            "page1": page[start:start + int(0.55 * RATE)],
            "page2": strokes((1.24, 1.68)),
            "page3": strokes((0.74, 1.10), (0.44, 0.62)),
            "page4": strokes((0.24, 0.46), (1.38, 1.64)),
            "page5": strokes((1.36, 1.56), (0.80, 1.06))}


def loudness(audio, seconds):
    """Of the loudest stretch this long."""
    window = min(len(audio), int(seconds * RATE))
    return max(np.convolve(audio ** 2, np.ones(window) / window, "valid").max(), 1e-9) ** 0.5


def prepare(audio):
    """No clicks at the ends, and as loud as the others."""
    audio = audio - audio.mean()
    begin, end = RATE // 100, min(len(audio) // 3, int(RATE * (1.8 if len(audio) > 6 * RATE else 0.25)))
    audio[:begin] *= np.linspace(0, 1, begin)
    audio[-end:] *= np.linspace(1, 0, end)
    # The loudest half second counts: a door is short, rain is not.
    return audio * min(0.12 / loudness(audio, 0.5), 0.9 / np.abs(audio).max())


def main(cache):
    made = {name: clip(source, cache)[int(start * RATE):int((start + length) * RATE)].copy()
            for name, (source, start, length) in SOUNDS.items()}
    made |= {"marching": marching(cache), "wind": wind(cache)}
    for name, audio in sorted(made.items()):
        save(prepare(audio), "effects/" + name)
    made = {name: prepare(audio) for name, audio in interface(cache).items()}
    for name, audio in made.items():
        if name != "tuning": # Each take as loud as the first page, and steps a little louder.
            audio = audio * (1.4 if name.startswith("step") else 1) * loudness(made["page1"], 0.2) / loudness(audio, 0.2)
        save(audio, "interface/" + name)


def save(audio, name):
    with tempfile.TemporaryDirectory() as folder:
        wav = os.path.join(folder, "sound.wav")
        soundfile.write(wav, audio, RATE, subtype="PCM_16")
        subprocess.run(["/usr/bin/afconvert", "-f", "m4af", "-d", "aac", "-b", "80000", wav,
                        os.path.join(ROOT, name + ".m4a")], check=True)
    print(f"{name}: {len(audio) / RATE:.2f} s")


if __name__ == "__main__":
    if len(sys.argv) > 1:
        main(sys.argv[1])
    else:
        with tempfile.TemporaryDirectory() as folder:
            main(folder)
