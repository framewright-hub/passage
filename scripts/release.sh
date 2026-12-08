#!/bin/zsh
# Builds the app and packs it for a GitHub release:
#   dist/Passage-<version>.zip          the app, ready to unzip into /Applications
#   dist/Passage-<version>.zip.sha256   checksum the in-app updater compares with the download
#   dist/Passage-<version>.zip.sig      Ed25519 signature the in-app updater requires (from 0.6.0)
#
# The private signing key is asked for in a hidden prompt (or read from standard input when piped in). It is never
# shown, written to disk or passed as an argument, and it is checked against packaging/update-key.pub before
# anything is built.
#
# With --publish it also creates the GitHub release with the GitHub CLI (gh), using the section of
# CHANGELOG.md for this version as the notes. Only run --publish after the release was approved.
set -e
cd "$(dirname "$0")/.."
VERSION="$(tr -d ' \n' < VERSION)"
[[ -s packaging/update-key.pub ]] || { echo "packaging/update-key.pub is missing: make the key with scripts/update-key.swift first." >&2; exit 1; }
if [[ -t 0 ]]; then
  read -rs "SIGNING_KEY?Paste the private update key (hidden), then press Return: "; echo
else
  SIGNING_KEY="$(cat)"
fi
[[ -n "$SIGNING_KEY" ]] || { echo "The private update key is empty. Nothing was built." >&2; exit 1; }
[[ "$(print -rn -- "$SIGNING_KEY" | swift scripts/update-key.swift public 2>/dev/null)" == "$(tr -d ' \n' < packaging/update-key.pub)" ]] \
  || { unset SIGNING_KEY; echo "This private key does not belong to packaging/update-key.pub. Nothing was built." >&2; exit 1; }
if [[ "${1:-}" == "--publish" ]]; then
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first: the release is tagged on this commit." >&2; exit 1; }
  COMMIT="$(git rev-parse HEAD)"
  git fetch -q origin main
  git merge-base --is-ancestor "$COMMIT" origin/main \
    || { echo "This commit is not on GitHub's main yet; push it first. The release tag points at it." >&2; exit 1; }
fi
./scripts/build-app.sh
mkdir -p dist
ZIP="dist/Passage-$VERSION.zip"
/bin/rm -f "$ZIP" "$ZIP.sha256" "$ZIP.sig"
# no resource forks or extended attributes: with them, plain `unzip` adds ._ files and breaks the signature
ditto -c -k --keepParent --norsrc --noextattr --noqtn build/app.noindex/Passage.app "$ZIP"
( cd dist && shasum -a 256 "Passage-$VERSION.zip" > "Passage-$VERSION.zip.sha256" )
print -rn -- "$SIGNING_KEY" | swift scripts/update-key.swift sign "$ZIP" > "$ZIP.sig"
unset SIGNING_KEY
swift scripts/update-key.swift verify "$ZIP" "$ZIP.sig" "$(cat packaging/update-key.pub)"
codesign --verify --deep --strict build/app.noindex/Passage.app
echo "Packed $ZIP"
cat "$ZIP.sha256"

if [[ "${1:-}" == "--publish" ]]; then
  shift
  NOTES="$(mktemp)"
  awk -v v="$VERSION" '$0 ~ "^## " { on = ($2 == v) ; next } on' CHANGELOG.md > "$NOTES"
  printf '\n**SHA-256** `%s`\n' "$(cut -d' ' -f1 "$ZIP.sha256")" >> "$NOTES"
  gh release create "v$VERSION" "$ZIP" "$ZIP.sha256" "$ZIP.sig" "$@" --target "$COMMIT" --repo framewright-hub/passage --title "Passage $VERSION" --notes-file "$NOTES"
fi
