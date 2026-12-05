#!/bin/zsh
# Downloads the search model (bge-small-en-v1.5, weights converted for Passage) into models/.
# About 127 MB, needed once before the first build. The files are attached to the "model-1" release.
#
# To make them yourself instead: download model.onnx and tokenizer.json from
# https://huggingface.co/BAAI/bge-small-en-v1.5 into models/bge-small-en-v1.5 and run
#   python3 tools/export_weights.py models/bge-small-en-v1.5/model.onnx models/bge-small-en-v1.5
# (plain Python 3, no packages needed).
set -euo pipefail
cd "$(dirname "$0")/.."
DIR=models/bge-small-en-v1.5
URL=https://github.com/framewright-hub/passage/releases/download/model-1/bge-small-en-v1.5-passage.zip
SHA=4f749bfce490b057236d54485d43555b9bf082bd9cbf72b0cf8bca0ec453053a
if [[ -f $DIR/weights.bin && -f $DIR/weights.json && -f $DIR/tokenizer.json ]]; then
  echo "Model already in $DIR"; exit 0
fi
mkdir -p "$DIR"
TMP="$(mktemp -d)"
echo "Downloading the search model (about 127 MB)…"
curl -L --fail --progress-bar -o "$TMP/model.zip" "$URL"
echo "$SHA  $TMP/model.zip" | shasum -a 256 -c - >/dev/null || { echo "Checksum mismatch, nothing was installed." >&2; exit 1; }
unzip -q -o "$TMP/model.zip" -d "$DIR"
rm -rf "$TMP"
echo "Model ready in $DIR"
