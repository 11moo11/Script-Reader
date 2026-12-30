"""Listens to a line and says which feeling it was spoken with.

    tone_server.py FOLDER             serve
    tone_server.py FOLDER --download  fetch the model

Reads JSON lines on stdin: {"id", "audio"}, a path to a WAV file.
Writes JSON lines on stdout: {"ready": true}, then {"id", "ok", "scores": {feeling: 0...1}}
or {"id", "ok": false, "error"}. Exits when stdin closes.

The model is emotion2vec+ large (Ma et al., github.com/ddlBoJack/emotion2vec),
converted to MLX. This follows the authors' own code, where the ten extra tokens
take no part in the distance bias.
"""
import json
import os
import sys

os.environ["HF_HUB_DISABLE_XET"] = "1"
os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"

REPO = "mlx-community/emotion2vec-plus-large-mlx"
REVISION = "f2f5dd2ad09a5fded3843c02a66afedf4eace3b6"
WEIGHTS = "emotion2vec_large.safetensors"
SIZE = 324305186
LABELS = ["angry", "disgusted", "afraid", "happy", "neutral", "other", "sad", "surprised", "unknown"]
STRIDES = [5, 2, 2, 2, 2, 2, 2]
RATE, HEADS, LAYERS, EXTRA = 16000, 16, 12, 10


def download(folder):
    from huggingface_hub import hf_hub_download

    print("Downloading the listener…", flush=True)
    hf_hub_download(REPO, WEIGHTS, revision=REVISION, local_dir=folder)
    if os.path.getsize(os.path.join(folder, WEIGHTS)) != SIZE:
        sys.exit("The download is incomplete.")
    open(os.path.join(folder, "complete"), "w").close()


class Listener:
    def __init__(self, folder):
        import mlx.core as mx
        import mlx.nn as nn

        self.mx, self.nn = mx, nn
        self.w = {k: v.astype(mx.float32) for k, v in mx.load(os.path.join(folder, WEIGHTS)).items()}
        mx.eval(self.w)

    def linear(self, name, x):
        return x @ self.w[name + ".weight"].T + self.w[name + ".bias"]

    def norm(self, x, name=None):
        w = self.w
        return self.mx.fast.layer_norm(x, w[name + ".weight"] if name else None, w[name + ".bias"] if name else None, 1e-5)

    def conv(self, name, x, **options):
        return self.mx.conv1d(x, self.w[name + ".weight"].transpose(0, 2, 1), **options)

    def scores(self, samples):
        mx, gelu = self.mx, self.nn.gelu
        x = self.norm(mx.array(samples))[None, :, None]
        for i, stride in enumerate(STRIDES):
            name = f"feature_extractor.layers.{i}"
            x = gelu(self.norm(self.conv(name + ".conv", x, stride=stride), name + ".norm"))
        x = self.linear("feature_projection.projection", self.norm(x, "feature_projection.norm"))

        place = x
        for i in range(5):
            name = f"encoder.pos_conv.{i}"
            place = gelu(self.norm(self.conv(name, place, padding=9, groups=16) + self.w[name + ".bias"]))
        x = x + place

        n = x.shape[1]
        steps = mx.arange(n)
        slopes = mx.array([2.0 ** (-8 * (k + 1) / HEADS) for k in range(HEADS)])[:, None, None]
        scale = mx.maximum(self.w["encoder.alibi_scale"].reshape(HEADS, 1, 1), 0)
        bias = -mx.abs(steps[None, :] - steps[:, None])[None] * slopes * scale
        bias = mx.pad(bias, [(0, 0), (EXTRA, 0), (EXTRA, 0)])[None]

        x = self.norm(mx.concatenate([self.w["encoder.extra_tokens"], x], axis=1), "encoder.context_norm")
        for i in range(LAYERS):
            name = f"encoder.layers.{i}"
            q, k, v = (self.linear(f"{name}.attention.{p}_proj", x).reshape(1, n + EXTRA, HEADS, -1).transpose(0, 2, 1, 3)
                       for p in "qkv")
            y = mx.fast.scaled_dot_product_attention(q, k, v, scale=q.shape[-1] ** -0.5, mask=bias)
            y = self.linear(f"{name}.attention.out_proj", y.transpose(0, 2, 1, 3).reshape(1, n + EXTRA, -1))
            x = self.norm(x + y, name + ".attn_norm")
            x = self.norm(x + self.linear(name + ".ffn.fc2", gelu(self.linear(name + ".ffn.fc1", x))), name + ".ffn_norm")
        return mx.softmax(self.linear("classifier", x[:, EXTRA:].mean(axis=1))[0]).tolist()

    def listen(self, path):
        import numpy as np
        import soundfile

        audio, rate = soundfile.read(path, dtype="float32", always_2d=True)
        audio = audio.mean(axis=1)
        if rate != RATE:
            from scipy.signal import resample_poly
            audio = resample_poly(audio, RATE, rate).astype(np.float32)
        if len(audio) < RATE // 4:
            raise ValueError("The recording is too short.")
        # Half a minute says enough about a long speech.
        return dict(zip(LABELS, self.scores(audio[:RATE * 30])))


def serve(folder):
    replies = sys.stdout
    sys.stdout = sys.stderr  # keep library messages out of the protocol

    def reply(message):
        replies.write(json.dumps(message) + "\n")
        replies.flush()

    listener = Listener(folder)
    # The first line is slow, while everything loads. Get that over with.
    import numpy as np
    import soundfile  # noqa: F401
    from scipy.signal import resample_poly
    noise = np.random.default_rng(0).normal(0, 0.01, 96000).astype(np.float32)
    listener.scores(resample_poly(noise, 1, 3).astype(np.float32))
    reply({"ready": True})
    for line in sys.stdin:
        request = {}
        try:
            request = json.loads(line)
            reply({"id": request["id"], "ok": True, "scores": listener.listen(request["audio"])})
        except Exception as error:  # one bad line must not stop the server
            reply({"id": request.get("id"), "ok": False, "error": str(error)})
        listener.mx.clear_cache()


if __name__ == "__main__":
    if sys.argv[2:] == ["--download"]:
        download(sys.argv[1])
    else:
        serve(sys.argv[1])
