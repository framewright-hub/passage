#!/bin/bash
# Checks the contrast of the Study Desk colours in spec/tokens.json (WCAG 2.2, 1.4.3): body and secondary text
# must reach 4.5:1 on every surface they sit on, in light and dark. Exit 0 when all pass, 1 when one fails.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -I - spec/tokens.json <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))["studyDesk"]
def lum(h):
    c = [int(h.lstrip('#')[i:i+2], 16) / 255 for i in (0, 2, 4)]
    c = [x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in c]
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
def ratio(a, b):
    a, b = lum(a), lum(b)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
def val(name, mode):
    v = d[name]
    return v if isinstance(v, str) else v[mode]
fails = 0
for mode in ("light", "dark"):
    for fg in ("text", "muted", "accentText", "danger", "ok"):
        for bg in ("canvas", "sidebar", "card", "card2", "selection"):
            r = ratio(val(fg, mode), val(bg, mode))
            ok = r >= 4.5
            fails += not ok
            print(f"{'ok  ' if ok else 'FAIL'} {mode:5} {fg:10} on {bg:9} {r:5.2f}")
    for fg in ("onDark", "onDark2"):
        r = ratio(val(fg, mode), val("darkCard", mode))
        ok = r >= 4.5
        fails += not ok
        print(f"{'ok  ' if ok else 'FAIL'} {mode:5} {fg:10} on darkCard  {r:5.2f}")
r = ratio(d["onLamp"], d["lamp"]); fails += r < 4.5
print(f"{'ok  ' if r >= 4.5 else 'FAIL'} both  onLamp     on lamp      {r:5.2f}")
print("tokens:", "ok" if fails == 0 else f"{fails} below 4.5:1")
sys.exit(1 if fails else 0)
EOF
