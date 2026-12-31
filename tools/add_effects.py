"""Prepares sounds from BigSoundBank for the app: trims, levels and compresses.

    add_effects.py ZIP_OR_FOLDER...

Its author asks that people, and not programs, download the sounds. So get
them by hand first: effects/README.md lists them. Run this with the Python
that setup-voices.sh installs for the expressive voices.
"""
import io
import os
import re
import subprocess
import sys
import tempfile
import unicodedata
import zipfile

import numpy as np
import soundfile

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "effects")
# name in the app: number and title there, longest useful length in seconds
SOUNDS = {
    "plane": (3004, "Airplane, pass #1", 11), "whistle": (3011, "Hiss of steam train #3", 4),
    "train": (3009, "Steam Locomotive, Passage", 18), "departing": (3021, "Locomotive à vapeur, starting", 18),
    "siren": (3257, "National Alert Signal, Rémalard (61)", 16), "marching": (3023, "Marching in #1", 12),
    "trucks": (2848, "WW2 trucks, passage #1", 16), "open": (1702, "Apartment Door, Opening #1", 5),
    "close": (1704, "Apartment Door, Closing #1", 4), "slam": (103, "Door Slamming #1", 4),
    "knock": (15, "Door", 3), "lock": (191, "Lock", 5), "doorbell": (1605, "Doorbell #5", 5),
    "phone": (142, "Socotel ringtone #1", 5), "glass": (771, "Broken glass", 4),
    "footsteps": (165, "Man Footsteps on the Wooden Floor", 8), "bell": (135, "Church Bell", 14),
    "thunder": (3115, "Thunder #4", 14), "rain": (1019, "Summer Rain on Terrace", 20),
    "wind": (147, "Whistling of the Wind #1", 18), "gunshot": (437, "Shot Beretta M12 9mm", 3),
    "explosion": (1023, "Explosion far Away #1", 5), "dog": (2955, "Barking dog #3", 5),
    "applause": (2363, "Applause #1", 8), "clock": (7, "Clock", 9),
}


def plain(text):
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode().lower()
    return " ".join(re.findall(r"[a-z]+|\d+", text))


def which(filename):
    """The sound a downloaded file is, by its number or its title."""
    stem = os.path.splitext(os.path.basename(filename))[0]
    numbers = {int(n) for n in re.findall(r"(?<!\d)\d{4}(?!\d)", stem)}
    for name, (number, title, _) in SOUNDS.items():
        if number in numbers:
            return name
    title = plain(re.sub(r"(?i)bigsoundbank(\.com)?|joseph sardin", "", stem))
    return next((name for name, (_, known, _) in SOUNDS.items() if plain(known) == title), None)


def files(path):
    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as archive:
            for entry in archive.infolist():
                if not entry.is_dir() and entry.file_size < 200e6:
                    yield entry.filename, archive.read(entry)
    elif os.path.isdir(path):
        for name in sorted(os.listdir(path)):
            if os.path.isfile(os.path.join(path, name)):
                with open(os.path.join(path, name), "rb") as file:
                    yield name, file.read()
    else:
        with open(path, "rb") as file:
            yield path, file.read()


def prepare(audio, rate, longest):
    """From where it starts to be heard, no longer than needed, and as loud as the others."""
    loud = np.abs(audio).max(axis=1)
    heard = np.flatnonzero(loud > 0.05 * loud.max())
    audio = audio[max(0, heard[0] - rate // 50):heard[-1] + rate // 2]
    is_cut = len(audio) > longest * rate
    audio = audio[:int(longest * rate)].copy()
    fade = min(len(audio), int(rate * (2 if is_cut and longest > 6 else 0.3)))
    audio[-fade:] *= np.linspace(1, 0, fade)[:, None]
    # The loudest half second counts: a door is short, rain is not.
    window = min(len(audio), rate // 2)
    power = np.convolve((audio ** 2).mean(axis=1), np.ones(window) / window, "valid").max()
    return audio * min(0.12 / max(power, 1e-9) ** 0.5, 0.9 / np.abs(audio).max())


def main(paths):
    found = set()
    for path in paths:
        for name, data in files(path):
            sound = which(name)
            if not sound or sound in found or not name.lower().endswith((".wav", ".mp3", ".ogg", ".flac", ".aif", ".aiff", ".bwf")):
                continue
            audio, rate = soundfile.read(io.BytesIO(data), dtype="float32", always_2d=True)
            audio = prepare(audio, rate, SOUNDS[sound][2])
            with tempfile.TemporaryDirectory() as folder:
                wav = os.path.join(folder, "sound.wav")
                soundfile.write(wav, audio, rate, subtype="PCM_16")
                subprocess.run(["/usr/bin/afconvert", "-f", "m4af", "-d", "aac", "-b", "96000", wav,
                                os.path.join(OUT, sound + ".m4a")], check=True)
            found.add(sound)
            print(f"{sound}: {os.path.basename(name)}, {len(audio) / rate:.1f} s")
    missing = [f"{title} (https://bigsoundbank.com/s{number:04}.html)"
               for name, (number, title, _) in SOUNDS.items() if not os.path.exists(os.path.join(OUT, name + ".m4a"))]
    print("\n".join(["Still missing:"] + missing) if missing else "All sounds are there.")


if __name__ == "__main__":
    main(sys.argv[1:])
