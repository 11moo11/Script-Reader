#!/bin/sh
# Installs a free, open-source voice model that runs on this Mac:
#   sh setup-voices.sh          Kokoro: clear and quick (450 MB)
#   sh setup-voices.sh qwen     Qwen: acts each line (3.1 GB, Apple silicon)
#   sh setup-voices.sh ming     Ming: gentler emotion (3 GB, Apple silicon)
#   sh setup-voices.sh listener Hears the feeling in your lines (324 MB, Apple silicon)
# Full Company's Settings can run this for you. Nothing is installed
# system-wide: to remove a voice, delete the folder printed at the end.
set -eu
cd "$(dirname "$0")"

ENGINE="${1:-kokoro}"
ROOT="${SCENEREADER_DIR:-$HOME/Library/Application Support/SceneReader}"
case "$ENGINE" in
    kokoro) DIR="${KOKORO_DIR:-$ROOT/kokoro}" ;;
    qwen|ming|listener)
        DIR="$ROOT/expressive"
        if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; then
            echo "$ENGINE needs a Mac with Apple silicon."; exit 1
        fi ;;
    *) echo "Choose kokoro, qwen, ming or listener."; exit 1 ;;
esac
MODELS="https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0"
mkdir -p "$DIR"

# uv is a small tool that fetches a private copy of Python.
UV="$(command -v uv || true)"
if [ -z "$UV" ] && [ -x "$ROOT/kokoro/bin/uv" ]; then UV="$ROOT/kokoro/bin/uv"; fi
if [ -z "$UV" ]; then
    UV="$DIR/bin/uv"
    if [ ! -x "$UV" ]; then
        echo "Downloading uv..."
        curl -LsSf https://astral.sh/uv/install.sh | env UV_UNMANAGED_INSTALL="$DIR/bin" sh
    fi
fi

echo "Setting up Python..."
export UV_PYTHON_INSTALL_DIR="$DIR/python"
"$UV" venv --quiet --allow-existing --python 3.12 "$DIR/venv"

if [ "$ENGINE" != kokoro ]; then
    "$UV" pip install --quiet --python "$DIR/venv/bin/python" "mlx-audio==0.6.13" soundfile
    if [ "$ENGINE" = listener ]; then
        "$DIR/venv/bin/python" voices/tone_server.py "$DIR/models/listener" --download
        echo "Installed in: $DIR/models/listener"
        exit 0
    fi
    "$DIR/venv/bin/python" voices/expressive_server.py "$ENGINE" "$DIR/models/$ENGINE" --download
    echo
    echo "Installed in: $DIR/models/$ENGINE"
    echo "Choose it in Full Company's Settings."
    exit 0
fi

# Newer versions of onnxruntime no longer support Intel Macs.
EXTRA=""
if [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = x86_64 ]; then
    EXTRA="onnxruntime<1.20"
fi
"$UV" pip install --quiet --python "$DIR/venv/bin/python" kokoro-onnx soundfile ${EXTRA:+"$EXTRA"}

for file in kokoro-v1.0.onnx voices-v1.0.bin; do
    if [ ! -f "$DIR/$file" ]; then
        echo "Downloading $file..."
        curl -L --fail --progress-bar -o "$DIR/$file.part" "$MODELS/$file"
        mv "$DIR/$file.part" "$DIR/$file"
    fi
done
cp voices/kokoro_server.py "$DIR/kokoro_server.py"

echo "Testing..."
printf '{"id":1,"text":"Ready.","voice":"af_heart","speed":1,"out":"%s"}\n' "$DIR/test.wav" \
    | "$DIR/venv/bin/python" "$DIR/kokoro_server.py" "$DIR" \
    | grep -q '"ok": true' || { echo "The voice test failed."; exit 1; }
rm -f "$DIR/test.wav"

echo
echo "Natural voices are installed in: $DIR"
echo "Quit and reopen Full Company to use them."
