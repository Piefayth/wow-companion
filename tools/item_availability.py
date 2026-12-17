"""Publish Availability.lua from EG Link records and client recipe definitions."""
from collections import defaultdict
from pathlib import Path
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "data"))
import compendium
import eglink  # noqa: E402
import game  # noqa: E402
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

    def add(i, source, why):
        if i and int(i) > 0:
            seen[int(i)][source] = why

    # EG Link orders builds oldest first, so the newest witness wins.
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
        build = cl.Source(quest.build, "quests.enUS").build
        for rewards in (quest["items"], quest.choices):
            for reward in rewards.values():
                add(reward.item, "defined:eglink-quest", f"EG Link quest cache lists a reward for quest {q} (Forever {build})")
    rows = derive(seen, recipes.crafts())
    batch = target + " / " + time.strftime("%Y-%m-%d %H:%M")
    publish(rows, batch, Path(STATUS_PATH))
    print(f"{len(rows)} items with evidence")


def publish(rows, batch, path):
    public = {"observed:eglink-loot", "observed:eglink-use", "observed:eglink-vendor",
              "defined:eglink-quest", "defined:recipe"}

    def summary(e):
        if any(k.startswith("observed:eglink-") for k in e):
            return "Recorded by EG Link players"
        if "defined:eglink-quest" in e:
            return "EG Link quest data"
        return "Game data only"

    lines = []
    for i, e in sorted(rows.items(), key=lambda pair: int(pair[0])):
        if not e:
            raise ValueError(f"Missing evidence for item {i}")
        cells = [str(i), summary(e)]
        for k, v in sorted(e.items()):
            if k not in public or not v or any(c in v for c in ("\n", "\r", "\t", "]==]")):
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
