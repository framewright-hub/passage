"""Builds the golden result from scripts/golden.sh output and compares it with spec/golden/expected.json.

Kept: for each query the top three passages (citation key, page, kind, citation text) and the first
60 characters of the best passage; the findings of `passage check` for each sample draft; the citation keys
and fields of the exported library. Scores and file paths are left out: they differ between machines.
"""
import json
import sys
from pathlib import Path


def collect(out: Path) -> dict:
    search = []
    for q in sorted((out / "search").glob("*.query"), key=lambda p: int(p.stem)):
        hits = json.loads(q.with_suffix(".json").read_text())
        search.append({
            "query": q.read_text().strip(),
            "top": [{"citekey": h["citekey"], "page": h.get("page"), "kind": h["kind"],
                     "citation": h["citation"]} for h in hits],
            "best_starts": hits[0]["text"][:60] if hits else None,
        })
    check = {p.stem: [line.rstrip() for line in p.read_text().splitlines() if line.strip()]
             for p in sorted((out / "check").glob("*.txt"))}
    bib = [line.rstrip() for line in (out / "library.bib").read_text().splitlines()
           if line.strip() and not line.startswith("%")]
    return {"search": search, "check": check, "bibtex": bib}


def main() -> int:
    out, expected_path, flag = Path(sys.argv[1]), Path(sys.argv[2]), (sys.argv[3] if len(sys.argv) > 3 else "")
    got = collect(out)
    if flag == "--update":
        expected_path.write_text(json.dumps(got, indent=2, ensure_ascii=False) + "\n")
        print(f"wrote {expected_path}: {len(got['search'])} queries, {len(got['check'])} drafts, {len(got['bibtex'])} bib lines")
        return 0
    want = json.loads(expected_path.read_text())
    failures = 0
    for g, w in zip(got["search"], want["search"]):
        if g != w:
            failures += 1
            print(f"DIFF search: {w['query']}\n  expected {[(t['citekey'], t['page']) for t in w['top']]}"
                  f"\n  got      {[(t['citekey'], t['page']) for t in g['top']]}")
    if len(got["search"]) != len(want["search"]):
        failures += 1
        print(f"DIFF search: {len(got['search'])} queries, expected {len(want['search'])}")
    top1 = sum(1 for g, w in zip(got["search"], want["search"]) if g["top"][:1] == w["top"][:1])
    if got["check"] != want["check"]:
        failures += 1
        print("DIFF check findings")
    if got["bibtex"] != want["bibtex"]:
        failures += 1
        print("DIFF bibtex")
    print(f"golden: {top1}/{len(want['search'])} queries with the same best passage, "
          f"{'same' if got['check'] == want['check'] else 'different'} check findings, "
          f"{'same' if got['bibtex'] == want['bibtex'] else 'different'} reference export")
    print("golden: ok" if failures == 0 else f"golden: {failures} difference(s)")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
