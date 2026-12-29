"""Keeps the Kokoro voice model loaded and writes one WAV file per request.

Reads JSON lines on stdin: {"id", "text", "voice", "speed", "out"}
Writes JSON lines on stdout: {"ready": true}, then {"id", "ok"[, "error"]}
Exits when stdin closes, so it never outlives the app.
"""
import json
import os
import sys


def main():
    model_dir = sys.argv[1]
    replies = sys.stdout
    sys.stdout = sys.stderr  # keep library messages out of the protocol

    def reply(message):
        replies.write(json.dumps(message) + "\n")
        replies.flush()

    import soundfile
    from kokoro_onnx import Kokoro

    kokoro = Kokoro(os.path.join(model_dir, "kokoro-v1.0.onnx"),
                    os.path.join(model_dir, "voices-v1.0.bin"))
    reply({"ready": True})

    for line in sys.stdin:
        request = {}
        try:
            request = json.loads(line)
            voice = request["voice"]
            samples, rate = kokoro.create(
                request["text"], voice=voice, speed=float(request["speed"]),
                lang="en-gb" if voice.startswith("b") else "en-us")
            part = request["out"] + ".part"
            soundfile.write(part, samples, rate, format="WAV", subtype="PCM_16")
            os.replace(part, request["out"])
            reply({"id": request["id"], "ok": True})
        except Exception as error:  # one bad line must not stop the server
            reply({"id": request.get("id"), "ok": False, "error": str(error)})


if __name__ == "__main__":
    main()
