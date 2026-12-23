#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
root=$PWD
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
(cd "$t" && swift "$root/scripts/ocr-regression/fixture.swift")
swiftc -j 3 Sources/PassageCore/*.swift scripts/ocr-regression/main.swift -lsqlite3 -o "$t/check"
"$t/check" "$t/mixed.pdf"
bin=${1:-.build/release/passage}
"$bin" inspect-pdf "$t/mixed.pdf" --ocria --tables > "$t/read"
grep -q 'page=2 engine=OCRia' "$t/read"
grep -q '^\[2 table\].*Miasto' "$t/read"
[[ $(grep -c '724,99' "$t/read") = 2 ]]
echo 'OK OCRia, native text and one table'
