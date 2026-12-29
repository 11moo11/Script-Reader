#!/bin/sh
# Installs the Kokoro voice model (free, open source, runs on this Mac).
# Downloads about 450 MB once. Nothing is installed system-wide: to remove it,
# delete the folder printed at the end.
set -eu
cd "$(dirname "$0")"

DIR="${KOKORO_DIR:-$HOME/Library/Application Support/SceneReader/kokoro}"
MODELS="https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0"
mkdir -p "$DIR"

# uv is a small tool that fetches a private copy of Python.
UV="$(command -v uv || true)"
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
echo "Quit and reopen Scene Reader to use them."
