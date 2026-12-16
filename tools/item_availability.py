"""Publish Availability.lua (`python -I tools/guard.py tools/item_availability.py`). Each observation is a witness, never a census probe.
A client recipe is a definition, not an observed craft. No record is not a negative observation.
"""
from collections import defaultdict
from pathlib import Path
import re
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "data"))
import auctions  # noqa: E402
import compendium
import eglink  # noqa: E402
import game  # noqa: E402
import harvest  # noqa: E402
import scans  # noqa: E402
import recipes  # noqa: E402

PACK = Path(__file__).resolve().parent.parent / "addon" / "WowCompanion_Items"
STATUS_PATH = PACK / "Availability.lua"


def read_status(path=None):
    """Read Availability.lua via the single Rust decoder (`wow-companion items availability`)."""
    p = Path(path or STATUS_PATH)
    return game.item_availability_read(p)


def availability(i, path=None):
    rows, at = read_status(path)
    return dict(rows.get(str(int(i)), {"unknown": "no positive evidence"})), at

def derive(seen, crafts):
    rows = {i: dict(e) for i, e in seen.items()}
    routes = defaultdict(set)
    for c in crafts.values():
        for i, _ in c["makes"]:
            routes[int(i)].add(int(c["spell"]))
    for i, ids in routes.items():
        rows.setdefault(i, {})["defined:recipe"] = "Recipe in client data: " + ", ".join(map(str, sorted(ids)))
    return rows


def bake():
    target = game.db2_bake_build()
    seen = defaultdict(dict)
    latest = {}
    def add(i, source, why, at=0):
        if not i or int(i) <= 0:
            return
        i, at = int(i), at or 0
        if (at, why) > latest.get((i, source), (-1, "")):
            latest[i, source] = at, why
            when = time.strftime("%Y-%m-%d", time.gmtime(at)) if at else ""
            seen[i][source] = (why + " " + when).strip()

    for build in eglink.builds():
        for name in ("item_uses", "loot", "vendors"):
            doc = eglink.dataset(build, name)
            if doc is None:
                continue
            meta = doc["meta"]
            if (meta["product"], meta["clientBuild"], meta["dataset"]) != ("wowf", build, name):
                raise ValueError(f"Wrong {name} provenance for {build}")
            provenance = f"(EG Link, Forever {build} dataset)"
            if name == "item_uses":
                for entries in doc["quests"].values():
                    for i, event in entries.items():
                        if event["uses"] > 0:
                            add(i, "observed:eglink-use", "Used by a player " + provenance)
            elif name == "loot":
                for source in doc["sources"].values():
                    for i, record in (source.get("items") or {}).items():
                        if record.get("drops", 0) > 0:
                            add(i, "observed:eglink-loot", "Recorded in loot " + provenance)
            else:
                for vendor in doc["vendors"].values():
                    for row in (vendor.get("entries") or {}).values():
                        if row.get("sources", 0) > 0:
                            add(row.get("itemId"), "observed:eglink-vendor", "Listed by a vendor " + provenance)

    cl = compendium.catalogue("quest").Claims
    quests = sorted(cl.Ids("quest").values())
    if not quests:
        raise ValueError("Missing quest catalog")
    for q in quests:
        quest = cl.Quest(q)
        for rewards in (quest["items"], quest.choices):
            for reward in rewards.values():
                add(reward.item, "defined:eglink-quest", f"EG Link quest cache lists a reward for quest {q} (Forever {quest.build})")
    db, chunks = harvest.journal()
    if not db:
        raise ValueError("Missing Harvest journal")
    for chunk in chunks:
        for r in harvest.records([chunk]):
            k = r["kind"]
            if k in ("container", "loot"):
                for i in r.get("items") or {}:
                    add(i, "observed:harvest-loot", "Recorded in loot", r["at"])
                if k == "container":
                    add(r.get("id"), "observed:harvest-opened", "Container opened", r["at"])
            elif k in ("variant", "made"):
                add(r.get("item"), "observed:harvest-" + k, "Crafted" if k == "made" else "Loot variant seen", r["at"])
            elif k == "vendor":
                for row in r.get("rows") or []:
                    add(row.get("item"), "observed:harvest-vendor", f"Listed by vendor {r.get('npc')}", r["at"])
            elif k == "handin":
                for field in ("rewards", "choices"):
                    for i in r.get(field) or {}:
                        add(i, "observed:harvest-quest", f"Reward offered by quest {r.get('quest')}", r["at"])
    games, count = auction_witnesses(add)
    if not games and not count:
        raise ValueError("No AH records")
    rows = derive(seen, recipes.crafts())
    batch = target + " / " + time.strftime("%Y-%m-%d %H:%M")
    publish(rows, batch, Path(STATUS_PATH))
    print(f"{len(rows)} items with evidence; {games} game scans, {count} snapshot histories, {len(chunks)} journal chunks")


def auction_witnesses(add):
    count = 0
    for house in sorted((Path(auctions.DIR) / "hist").glob("[0-9]*")):
        kept = auctions.snaps(int(house.name))
        previous = {b: a for (a, _), (b, _) in zip(kept, kept[1:])}
        for first, path in auctions.hist_since(int(house.name), 0):
            count += 1
            for line in Path(path).read_text().splitlines():
                item, low, _, _, stock, _ = line.split("\t")
                # A low is current. Stock belongs to the preceding snapshot, if still provable.
                at = first if int(low) > 0 else previous.get(first) if int(stock) > 0 else None
                if at is not None:
                    add(item, "observed:ah", f"Auction listing (house {house.name})", at)
    games = scans.game_scans()
    for scan in games.values():
        for item, rows in scan["items"].items():
            if any(n > 0 for n, _, _ in rows):
                add(item, "observed:ah", "Auction listing", scan["taken"])
    return len(games), count


def publish(rows, batch, path):
    def summary(e):
        if any(k.startswith("observed:harvest-") for k in e):
            return "Recorded in play"
        if "observed:ah" in e:
            return "Seen at auction"
        if any(k.startswith("observed:eglink-") for k in e):
            return "Recorded by EG Link players"
        if "defined:eglink-quest" in e:
            return "EG Link quest data"
        return "Game data only"

    lines = []
    for i, e in sorted(rows.items(), key=lambda pair: int(pair[0])):
        cells = [str(i), summary(e)]
        for k, v in sorted(e.items()):
            if not re.fullmatch(r"[a-z0-9:-]+", k) or not v or any(c in v for c in ("\n", "\r", "\t", "]==]")):
                raise ValueError(f"Invalid evidence field for item {i}: {k}")
            cells.append(k + "=" + v)
        lines.append("\t".join(cells))
    data = ('WowCompanionItems.baked = "' + batch + '"\nWowCompanionItems.evidence = [==[\n\n'
            + "\n".join(lines) + "\n]==]\n")
    part = path.with_suffix(f".{os.getpid()}.tmp")
    try:
        part.write_text(data, encoding="utf8", newline="\n")
        # Refuse a partial/misframed generation before either consumer can see it (via Rust's decoder).
        if read_status(part) != ({str(i): v for i, v in rows.items()}, batch):
            raise ValueError("Availability batch failed round trip")
        os.replace(part, path)
    finally:
        part.unlink(missing_ok=True)


if __name__ == "__main__":
    bake()
