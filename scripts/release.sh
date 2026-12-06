#!/bin/zsh
# Builds the app and packs it for a GitHub release:
#   dist/Passage-<version>.zip          the app, ready to unzip into /Applications
#   dist/Passage-<version>.zip.sha256   checksum the in-app updater compares with the download
#
# With --publish it also creates the GitHub release with the GitHub CLI (gh), using the section of
# CHANGELOG.md for this version as the notes. Only run --publish after the release was approved.
set -e
cd "$(dirname "$0")/.."
VERSION="$(tr -d ' \n' < VERSION)"
./scripts/build-app.sh
mkdir -p dist
ZIP="dist/Passage-$VERSION.zip"
/bin/rm -f "$ZIP" "$ZIP.sha256"
# no resource forks or extended attributes: with them, plain `unzip` adds ._ files and breaks the signature
ditto -c -k --keepParent --norsrc --noextattr --noqtn build/app.noindex/Passage.app "$ZIP"
( cd dist && shasum -a 256 "Passage-$VERSION.zip" > "Passage-$VERSION.zip.sha256" )
codesign --verify --deep --strict build/app.noindex/Passage.app
echo "Packed $ZIP"
cat "$ZIP.sha256"

if [[ "${1:-}" == "--publish" ]]; then
  shift
  NOTES="$(mktemp)"
  awk -v v="$VERSION" '$0 ~ "^## " { on = ($2 == v) ; next } on' CHANGELOG.md > "$NOTES"
  printf '\n**SHA-256** `%s`\n' "$(cut -d' ' -f1 "$ZIP.sha256")" >> "$NOTES"
  gh release create "v$VERSION" "$ZIP" "$ZIP.sha256" "$@" --repo framewright-hub/passage --title "Passage $VERSION" --notes-file "$NOTES"
fi
