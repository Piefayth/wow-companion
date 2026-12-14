"""Publish Availability.lua with items.py bake. Each observation is a witness, never a census probe.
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
import harvest  # noqa: E402
import itemdb  # noqa: E402
import gamedata  # noqa: E402
import market  # noqa: E402
import recipes  # noqa: E402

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
    target = gamedata.BUILD = gamedata.bake_build()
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
    # Historical snapshots retain a positive low only when that item was listed.
    count = 0
    for house in sorted((Path(auctions.DIR) / "hist").glob("[0-9]*")):
        for first, path in auctions.hist_since(int(house.name), 0):
            count += 1
            for line in Path(path).read_text().splitlines():
                i, low, *other = line.split("\t")
                if int(low) > 0 or (len(other) >= 3 and int(other[2]) > 0):
                    add(i, "observed:ah", f"Auction listing (house {house.name})", first)
    ids = set()
    for path in sorted(Path(market.MARKET).glob("*.lua")):
        for table in market.scan_tables(path.read_text(encoding="utf8")):
            sid = re.search(r'\["id"\] = "([^"]+)"', table)[1]
            if sid in ids:
                continue
            ids.add(sid)
            body = re.search(r'\["items"\] = \{([^}]*)\}', table)
            for i in re.findall(r'\[(\d+)\] = "\d+,', body[1] if body else ""):
                add(i, "observed:ah", "Auction listing", int(sid.rsplit("@", 1)[1]))
    if not count and not ids:
        raise ValueError("No AH records")
    rows = derive(seen, recipes.crafts())
    batch = target + " / " + time.strftime("%Y-%m-%d %H:%M")
    publish(rows, batch, Path(itemdb.STATUS_PATH))
    print(f"{len(rows)} items with evidence; {len(ids)} game scans, {count} snapshot histories, {len(chunks)} journal chunks")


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
    # Refuse a partial/misframed generation before either consumer can see it.
    if itemdb.decode_status(data) != ({str(i): v for i, v in rows.items()}, batch):
        raise ValueError("Availability batch failed round trip")
    part = path.with_suffix(f".{os.getpid()}.tmp")
    try:
        part.write_text(data, encoding="utf8", newline="\n")
        os.replace(part, path)
    finally:
        part.unlink(missing_ok=True)
