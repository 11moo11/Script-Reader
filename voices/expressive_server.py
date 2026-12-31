"""Keeps an expressive voice model loaded and writes one WAV file per request.

    expressive_server.py qwen|ming FOLDER             serve
    expressive_server.py qwen|ming FOLDER --download  fetch the model

Reads JSON lines on stdin: {"id", "text", "voice", "describe", "note", "emotion", "mood", "out"}
Writes JSON lines on stdout: {"ready": true}, then {"id", "ok"[, "error"]}
Exits when stdin closes, so it never outlives the app.

Each character's voice is recorded once, reading a neutral sentence. Every line
is then spoken in the voice of that recording, so it stays the same person
whatever the mood. The mood of a recording is copied too, so for strong
feelings Qwen starts from the same voice in that mood (see tools/make_moods.py).
"""
import hashlib
import json
import os
import sys
import threading

# Hugging Face's newer transfer route can stall; the plain one is reliable.
os.environ["HF_HUB_DISABLE_XET"] = "1"
os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"

# repository, exact version, size in bytes
MODELS = {
    "qwen": ("mlx-community/Qwen3-TTS-12Hz-1.7B-VoiceDesign-8bit",
             "f90d617701d9f7f4ca499291e0b57f2b3c2fd2ee", 3.08e9),
    "ming": ("mlx-community/Ming-3.0-tts-0.5B-bf16",
             "283b3c342c6fb69a7a87832c97f9799567efe05d", 3.00e9),
}
NEUTRAL = "I walked down to the river this morning, and for once there was nobody there but me."
MOODS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "moods")


def download(engine, folder):
    from huggingface_hub import snapshot_download

    repo, revision, size = MODELS[engine]
    finished = threading.Event()

    def report():
        while not finished.wait(2):
            done = 0
            for root, _, names in os.walk(folder):
                for name in names:
                    try:
                        done += os.path.getsize(os.path.join(root, name))
                    except OSError:
                        pass  # renamed meanwhile
            print(f"Downloading: {min(99, int(100 * done / size))}%", flush=True)

    threading.Thread(target=report, daemon=True).start()
    snapshot_download(repo, revision=revision, local_dir=folder)
    finished.set()
    open(os.path.join(folder, "complete"), "w").close()


class Voices:
    def __init__(self, folder):
        import mlx.core as mx
        import numpy as np
        from mlx_audio.tts.utils import load_model

        self.mx, self.np = mx, np
        self.folder = os.path.join(os.path.dirname(folder.rstrip("/")), "references")
        os.makedirs(self.folder, exist_ok=True)
        self.model = load_model(folder)
        self.loaded = {}
        mx.set_cache_limit(1 << 30)

    def join(self, results):
        results = list(results)
        audio = self.np.concatenate([self.np.array(r.audio, dtype="float32") for r in results])
        return audio, results[0].sample_rate

    def reference(self, voice, describe):
        """The neutral recording that fixes a voice."""
        import soundfile

        key = hashlib.sha1(f"{type(self).__name__}|{voice}|{describe}".encode()).hexdigest()[:12]
        if key not in self.loaded:
            path = os.path.join(self.folder, f"{voice}-{key}.wav")
            if not os.path.exists(path):
                self.mx.random.seed(7)
                audio, rate = self.join(self.introduce(voice, describe))
                soundfile.write(path + ".part", audio, rate, format="WAV", subtype="PCM_16")
                os.replace(path + ".part", path)
            self.loaded[key] = self.mx.array(soundfile.read(path, dtype="float32")[0])
        return self.loaded[key]

    def speak(self, request):
        """Records a line, trying again when it comes out silent, cut short or
        without an end, as very short lines sometimes do."""
        seed = int(hashlib.sha1(request["text"].encode()).hexdigest()[:6], 16)
        shortest = 0.2 + 0.02 * len(request["text"])
        for attempt in range(5):
            self.mx.random.seed(seed + attempt)
            audio, rate, ended = self.record(request, attempt)
            audio = self.tidy(audio, rate)
            if audio is not None and ended and len(audio) / rate >= shortest:
                return audio, rate
        if audio is None:
            raise RuntimeError("The recording came out silent.")
        return audio, rate

    def tidy(self, audio, rate):
        """Trims silence at both ends and evens out the loudness a little."""
        np = self.np
        loud = np.flatnonzero(np.abs(audio) > 0.01)
        if len(loud) == 0:
            return None
        audio = audio[max(0, loud[0] - rate // 20):loud[-1] + rate // 5]
        level = float(np.sqrt(np.mean(audio ** 2)))
        gain = min((0.08 / level) ** 0.5, 0.97 / float(np.abs(audio).max()))
        return audio * gain


class Qwen(Voices):
    def __init__(self, folder):
        super().__init__(folder)
        # The library can follow a direction or copy a voice, but not both at
        # once. The model can: put the direction in front of the copied voice.
        self.direction = None
        prepare = self.model._prepare_icl_generation_inputs

        def with_direction(*args, **kwargs):
            embeds, *rest = prepare(*args, **kwargs)
            m = self.model
            ids = m.tokenizer.encode(f"<|im_start|>user\n{self.direction}<|im_end|>\n")
            said = m.talker.text_projection(m.talker.get_text_embeddings()(self.mx.array(ids)[None, :]))
            return (self.mx.concatenate([said.astype(embeds.dtype), embeds], axis=1), *rest)

        self.model._prepare_icl_generation_inputs = with_direction
        self.moods = {}

    def in_mood(self, voice, mood):
        """The voice full of a feeling, and what it says there, or None."""
        import soundfile

        path = os.path.join(MOODS, f"{voice}_{mood}")
        if path not in self.moods:
            found = None
            if mood and os.path.exists(path + ".ogg") and os.path.exists(path + ".txt"):
                with open(path + ".txt", encoding="utf-8") as text:
                    found = self.mx.array(soundfile.read(path + ".ogg", dtype="float32")[0]), text.read().strip()
            self.moods[path] = found
        return self.moods[path]

    def introduce(self, voice, describe):
        return self.model.generate_voice_design(
            text=NEUTRAL, language="English", instruct=describe + " Speaking naturally and evenly.")

    def record(self, request, attempt):
        text, note = request["text"], request.get("note")
        describe = request["describe"]
        # The calm voice is safer if a line won't come out.
        emotional = self.in_mood(request["voice"], request.get("mood")) if attempt < 3 else None
        reference, said = emotional or (self.reference(request["voice"], describe), NEUTRAL)
        self.direction = describe + (f" This line is spoken {note}." if note else "")
        # 12.5 steps make a second. Now and then the model doesn't stop.
        limit = 60 + int(len(text) * 2.5)
        audio, rate = self.join(self.model._generate_icl(
            text=text, ref_audio=reference, ref_text=said, language="English",
            repetition_penalty=1.05, max_tokens=limit))
        return audio, rate, len(audio) / rate < (limit - 1) / 12.5


class Ming(Voices):
    EMOTIONS = {"happy": "高兴", "sad": "悲伤", "angry": "愤怒", "afraid": "恐惧",
                "disgusted": "厌恶", "surprised": "惊讶", "neutral": "中性"}

    def introduce(self, voice, describe):
        return self.model.generate(text=NEUTRAL, voice=voice)

    def record(self, request, attempt):
        from mlx_audio.tts.models.bailingmm.bailingmm import ming3_instruction

        text, note = request["text"], (request.get("note") or "").lower()
        if "sigh" in note:
            text = "[Sigh] " + text
        elif "laugh" in note:
            text = "[Laughter] " + text
        # The voice matters more than the feeling if a line won't come out.
        emotion = self.EMOTIONS.get(request.get("emotion")) if attempt < 3 else None
        audio, rate = self.join(self.model.generate(
            text=text, ref_audio=self.reference(request["voice"], ""), ref_text=NEUTRAL,
            instruct=ming3_instruction(ip=request["voice"], emotion=emotion),
            use_zero_spk_emb=True))
        return audio, rate, True


def serve(engine, folder):
    replies = sys.stdout
    sys.stdout = sys.stderr  # keep library messages out of the protocol

    def reply(message):
        replies.write(json.dumps(message) + "\n")
        replies.flush()

    import soundfile

    voices = {"qwen": Qwen, "ming": Ming}[engine](folder)
    reply({"ready": True})
    for line in sys.stdin:
        request = {}
        try:
            request = json.loads(line)
            audio, rate = voices.speak(request)
            part = request["out"] + ".part"
            soundfile.write(part, audio, rate, format="WAV", subtype="PCM_16")
            os.replace(part, request["out"])
            reply({"id": request["id"], "ok": True})
        except Exception as error:  # one bad line must not stop the server
            reply({"id": request.get("id"), "ok": False, "error": str(error)})
        voices.mx.clear_cache()


if __name__ == "__main__":
    if sys.argv[3:] == ["--download"]:
        download(sys.argv[1], sys.argv[2])
    else:
        serve(sys.argv[1], sys.argv[2])
