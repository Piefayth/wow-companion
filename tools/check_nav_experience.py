"""Check semantic outcomes in nav_experience.py --json output, including focused runs."""
import json
from pathlib import Path
import sys


def check(row):
    name = row["name"]
    if name.startswith(("passage-", "coast-")) or name in (
        "pier-lip", "pier-return", "harbor", "lift", "org-to-bluff", "capitals",
        "ragefire", "gnomeregan", "to-flight", "t303-2-1", "ferry-mounted",
    ):
        expected = "entrance" if name in ("gnomeregan", "ragefire") else "near"
        assert row["visible"] and row["result"] == expected, row["result"]
        assert not (row["gaps"] or row["stale"] or row["noLine"]), row["issues"]
        if name in ("t303-2-1", "ferry-mounted"):
            assert row["choice"] == "slower declined", row["choice"]
        if name == "harbor":
            assert row["taken"] == ["ride"], row["taken"]
    if name in ("gossip-474771", "gossip-448445"):
        for route in row["routes"][1:]:
            plan = route["plan"]
            change = plan.get("change")
            assert change and change["reason"] == plan["why"], plan
            for field in ("oldPrice", "newPrice", "oldBearing", "newBearing"):
                assert isinstance(change.get(field), (int, float)), change
    if name == "lift":
        assert row["taken"] == ["lift"], row["taken"]
    if name == "gossip-455805":
        # Over Thunder Bluff's stacked floors the floor walked onto is kept (T.Locate's continuity): steered to the end.
        assert row["visible"] and "Need your floor" not in row["issues"], row["issues"]
    if name in ("cenarion-mailbox", "orgrimmar-mailbox"):
        assert row["result"] == "near" and not row["gaps"], row["issues"]
    if name in ("mailInfo-493829", "auctioneer-475440", "auctioneer-408801",
                "cenarion-mailbox", "orgrimmar-mailbox"):
        assert row["startContact"] == row["goalContact"] == "exact" and row["visible"], row["issues"]


if __name__ == "__main__":
    failed = []
    for row in json.loads(Path(sys.argv[1]).read_text())["trips"]:
        try:
            check(row)
        except AssertionError as error:
            failed.append(f'{row["name"]} {error}')
    if failed:
        sys.exit("\n".join(failed))
