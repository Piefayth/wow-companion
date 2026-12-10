"""EG Link's output for World of Warcraft: Forever, fetched at a pinned commit.

    python -I tools/guard.py tools/data/eglink.py fetch      every file the import reads, cached
    python -I tools/guard.py tools/data/eglink.py docs       the dataset docs, printed

Source: JIVESCORP/eg-link-output-wowf on GitHub, data from Efficient Games
(https://efficient.games), licensed under CC BY 4.0
(https://creativecommons.org/licenses/by/4.0/).
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch  # noqa: E402
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

REPO = "JIVESCORP/eg-link-output-wowf"
COMMIT = "a7aa4e03b3c371c0f7f3f099531f38fe0ce2f417"
PRODUCT = "wowf"
RAW = "https://raw.githubusercontent.com/%s/%s/" % (REPO, COMMIT)
WEB = "https://github.com/%s/blob/%s/" % (REPO, COMMIT)
CREDIT = ("Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0 "
          "(https://creativecommons.org/licenses/by/4.0/); reduced and reshaped for the Compendium.")

# the datasets the import reads, from every build of the live product
DATASETS = ["vendors", "trainers", "npcs", "loot", "creatures", "flights", "turn_ins",
            "objectives", "item_uses", "encounters",
            "creature_details.enUS", "object_details.enUS", "quests.enUS", "quest_prerequisites"]


def get(path):
    return fetch.cached("eglink", COMMIT, path, RAW + path)


_index = None


def index():
    global _index
    if _index is None:
        _index = json.loads(get("data/index.json"))
    return _index


def builds():
    """The live product's builds, oldest first: { build: { dataset: { records, sources, ... } } }."""
    entry = index()["products"][PRODUCT]
    return {b: entry[b] for b in sorted(entry, key=lambda b: tuple(int(p) for p in b.split(".")))}


def dataset(build, name):
    """A build's dataset, None when that build has none (index.json lists every file)."""
    if name not in builds().get(build, {}):
        return None
    return json.loads(get("data/%s/%s/%s.json" % (PRODUCT, build, name)))


def link(build, name):
    return WEB + "data/%s/%s/%s.json" % (PRODUCT, build, name)


def main(argv):
    cmd = argv[0] if argv else "fetch"
    if cmd == "docs":
        print(get("DATASETS.md").decode("utf-8"))
    elif cmd == "index":
        print(json.dumps(index(), indent=1)[:4000])
    elif cmd == "fetch":
        bs = list(builds())
        print("%d builds: %s .. %s" % (len(bs), bs[0], bs[-1]))
        for b in bs:
            got = []
            for d in DATASETS:
                j = dataset(b, d)
                if j is not None:
                    got.append(d)
            print(b, len(got))


if __name__ == "__main__":
    main(sys.argv[1:])
