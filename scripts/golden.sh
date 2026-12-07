#!/bin/zsh
# Golden tests for the shared contract (spec/): builds the sample library, indexes it with the bundled model,
# runs the golden queries, checks both sample drafts and builds the reference list, then compares the result
# with spec/golden/expected.json. The iPad and Android apps run the same queries against the same files.
#
#   ./scripts/golden.sh            compare (exit 1 on a difference)
#   ./scripts/golden.sh --update   write spec/golden/expected.json from this build (after a deliberate change)
#
# Uses its own temporary folder; the student's index and settings are never touched.
set -euo pipefail
cd "$(dirname "$0")/.."

BIN=${PASSAGE_BIN:-.build/release/passage}
MODEL=models/bge-small-en-v1.5
[[ -x $BIN ]] || { echo "no $BIN; run: swift build -c release" >&2; exit 1; }
[[ -f $MODEL/weights.bin ]] || { echo "no model; run ./scripts/fetch-model.sh" >&2; exit 1; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export PASSAGE_SUPPORT_DIR=$WORK/support PASSAGE_DRAFTS_DIR=$WORK/drafts

"$BIN" make-sample sample/source "$WORK" >/dev/null
LIB="$WORK/Passage Sample Library"
DB=$WORK/index.sqlite
"$BIN" index --pdfs "$LIB/Papers" --notes "$LIB/Notes" --db "$DB" --model "$MODEL" >/dev/null

mkdir -p "$WORK/out/search" "$WORK/out/check"
i=0
grep -v -E '^(#|$)' spec/golden/queries.txt | while IFS= read -r q; do
  i=$((i + 1))
  print -r -- "$q" > "$WORK/out/search/$i.query"
  "$BIN" search "$q" --db "$DB" --model "$MODEL" -k 3 --format apa --json > "$WORK/out/search/$i.json"
done
for d in "$LIB/Drafts/"*.md; do
  "$BIN" check "$d" --db "$DB" --bib "$LIB/Papers/sample.bib" > "$WORK/out/check/${d:t:r}.txt" 2>&1 || true
done
"$BIN" bibtex "$WORK/out/library.bib" --db "$DB" --bib "$LIB/Papers/sample.bib" >/dev/null

python3 -I scripts/golden_compare.py "$WORK/out" spec/golden/expected.json "${1:-}"
