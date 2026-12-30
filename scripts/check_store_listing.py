#!/usr/bin/env python3
"""Checks the App Store text drafts in docs/app-store against App Store Connect limits.

Usage: python3 scripts/check_store_listing.py
Exits 1 when a field is over its limit or a banned term appears in a field.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LISTING = ROOT / "docs" / "app-store" / "listing.md"
REVIEW_NOTES = ROOT / "docs" / "app-store" / "review-notes.md"

# field -> (unit, minimum, maximum)
LIMITS = {
    "name": ("chars", 2, 30),
    "subtitle": ("chars", 1, 30),
    "promotional": ("chars", 0, 170),
    "keywords": ("bytes", 1, 100),
    "description": ("chars", 1, 4000),
}
REVIEW_NOTES_MAX_BYTES = 4000
# Trademarks and platform names that must stay out of every listing field. "windows" alone
# is a normal word in a room planner, so only the operating system spellings are matched.
BANNED = re.compile(r"ikea|claude|anthropic|microsoft|win\s?9[58x]|windows\s?(9[58x]|xp|\d)|икеа|икея", re.I)
FIELD = re.compile(r"<!-- field: (\w+) -->\n(.*?)\n<!-- end -->", re.S)


def measure(text: str, unit: str) -> int:
    return len(text.encode("utf-8")) if unit == "bytes" else len(text)


def main() -> int:
    problems = []
    fields = FIELD.findall(LISTING.read_text(encoding="utf-8"))
    if not fields:
        problems.append("no fields found in listing.md")
    for name, text in fields:
        if name not in LIMITS:
            problems.append(f"unknown field '{name}'")
            continue
        unit, minimum, maximum = LIMITS[name]
        size = measure(text, unit)
        status = "ok" if minimum <= size <= maximum else "OVER/UNDER"
        print(f"{name:12} {size:5} / {maximum} {unit}  {status}")
        if status != "ok":
            problems.append(f"{name}: {size} {unit}, allowed {minimum}-{maximum}")
        for match in BANNED.finditer(text):
            problems.append(f"{name}: contains '{match.group(0)}'")
    if REVIEW_NOTES.exists():
        size = len(REVIEW_NOTES.read_text(encoding="utf-8").encode("utf-8"))
        print(f"{'review notes':12} {size:5} / {REVIEW_NOTES_MAX_BYTES} bytes (whole file, the pasted part is smaller)")
    for problem in problems:
        print("PROBLEM:", problem)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
