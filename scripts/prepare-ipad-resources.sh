#!/bin/zsh
# Puts what the iPad app bundles into Apps/iPad/Resources: the search model and the fictional sample library,
# built by the Mac command line from sample/source. Run before generating or building the Xcode project.
set -euo pipefail
cd "$(dirname "$0")/.."
MODEL=models/bge-small-en-v1.5
[[ -f $MODEL/weights.bin ]] || { echo "no model; run ./scripts/fetch-model.sh" >&2; exit 1; }
[[ -x .build/release/passage ]] || swift build -c release
OUT=Apps/iPad/Resources
mkdir -p "$OUT/model"
cp "$MODEL/weights.bin" "$MODEL/weights.json" "$MODEL/tokenizer.json" "$OUT/model/"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
.build/release/passage make-sample sample/source "$STAGE" >/dev/null
rm -rf "$OUT/Passage Sample Library"
cp -R "$STAGE/Passage Sample Library" "$OUT/"
echo "Apps/iPad/Resources: model and sample library ready"
