"""Map provenance at the pack boundary. No network or game required."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent / "data"))
import droptables_pack as pack


def build(live, beta, cells=None, reset=None, included=True):
    source = {"maps": beta, "cells": cells}
    archive = {"source": {"collectedUntil": "2026-10-21"}, "result": {"sources": {pack.BETA: {"mobs": {"1": source}}}}}
    eligible = pack.beta_geography(archive, {"1": {"since": reset}} if reset else {})
    raw = {"maps": live, "from": {pack.BETA: 8} if included else {}}
    row = pack.reduce({"mobs": {"1": raw}}, eligible)[0][1].split("\t")
    return row[7], row[10:]


# New live evidence on the same integer survives; a source with a cell is not a map-only report.
assert build({"99": 12, "101": 2}, {"99": 8, "101": 2}, {"101": {"7": 2}}) == ("99,4;101,2", ["99,8"])
assert build({"99": 8}, {"99": 8}) == ("", ["99,8"])
assert build({"99": 8}, {"99": 8}, reset="2026-10-22") == ("99,8", [])
assert build({"99": 8}, {"99": 8}, reset="2026-10-21") == ("", ["99,8"])
assert build({"99": 4}, {"99": 8}, included=False) == ("99,4", [])
try:
    build({"99": 4}, {"99": 8})
except ValueError:
    pass
else:
    raise AssertionError("inconsistent source/aggregate geography accepted")
print("Beta-only, mixed, revised and excluded map evidence stays distinct")
