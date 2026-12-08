#!/bin/zsh
# Builds the app and packs it for a GitHub release:
#   dist/Passage-<version>.zip          the app, ready to unzip into /Applications
#   dist/Passage-<version>.zip.sha256   checksum the in-app updater compares with the download
#   dist/Passage-<version>.zip.sig      Ed25519 signature the in-app updater requires (from 0.6.0)
#
# The private signing key is read from standard input and never written to disk or passed as an argument, e.g.
#   op read "op://Private/Passage update key/password" | scripts/release.sh
#
# With --publish it also creates the GitHub release with the GitHub CLI (gh), using the section of
# CHANGELOG.md for this version as the notes. Only run --publish after the release was approved.
set -e
cd "$(dirname "$0")/.."
VERSION="$(tr -d ' \n' < VERSION)"
[[ -s packaging/update-key.pub ]] || { echo "packaging/update-key.pub is missing: make the key with scripts/update-key.swift first." >&2; exit 1; }
[[ -t 0 ]] && { echo "Pipe the private update key into this script (see the top of the file)." >&2; exit 1; }
SIGNING_KEY="$(cat)"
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
  gh release create "v$VERSION" "$ZIP" "$ZIP.sha256" "$ZIP.sig" "$@" --repo framewright-hub/passage --title "Passage $VERSION" --notes-file "$NOTES"
fi
