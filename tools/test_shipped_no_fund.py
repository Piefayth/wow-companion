"""Nothing a release ships names a fund (the player's rule, 2026-12-06: their trading agent's fund
is theirs, player/addons/WowCompanion_Fund, and the release is shared with others):

    python -I tools/guard.py tools/test_shipped_no_fund.py

Every file packaging/shipped.ps1 ships (Get-ShippedFiles) is read for the word "fund" or "funds",
in any case. The item names pack (addon/WowCompanion_Items/Data.lua) is the game's own words, an
item among them "Stolen Funds", and is not read. A string literal that is zlib in base64 (the walking maps'
data, tools/nav/pack.py) is bytes, not words, and is not read either. This test is the developers': tools/ tests never
ship."""
import base64
import binascii
import os
import re
import subprocess
import sys
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))

GAME_WORDS = {"addon/WowCompanion_Items/Data.lua"}
GAME_WORD_PREFIXES = ("addon/Compendium_EGLink/Data_questText_",)
WORD = re.compile(r"\bfunds?\b", re.I)
LITERAL = re.compile(r'"([A-Za-z0-9+/=]+)"')


def bytes_literal(m):
    """A literal that is zlib in base64 is taken out of the line: bytes, not words."""
    try:
        zlib.decompress(base64.b64decode(m.group(1), validate=True))
    except (binascii.Error, zlib.error, ValueError):
        return m.group(0)
    return '""'


def shipped():
    script = ". '{}'; Get-ShippedFiles '{}' | ForEach-Object {{ $_.From }}".format(
        os.path.join(ROOT, "packaging", "shipped.ps1"), ROOT)
    out = subprocess.run(["powershell", "-NoProfile", "-Command", script], capture_output=True, text=True, check=True)
    return [line.strip() for line in out.stdout.splitlines() if line.strip()]


def main():
    named = []
    files = shipped()
    for path in files:
        if path in GAME_WORDS or path.startswith(GAME_WORD_PREFIXES):
            continue
        try:
            text = open(os.path.join(ROOT, path), encoding="utf-8").read()
        except (UnicodeDecodeError, FileNotFoundError):
            continue
        for n, line in enumerate(text.splitlines(), 1):
            if WORD.search(line) and WORD.search(LITERAL.sub(bytes_literal, line)):
                named.append(f"{path}:{n}: {line.strip()[:120]}")
    if named:
        sys.exit("shipped files name a fund:\n" + "\n".join(named))
    print(f"shipped: {len(files)} files, none names a fund")


if __name__ == "__main__":
    main()
