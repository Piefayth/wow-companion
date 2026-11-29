"""The daily economy news digest (docs/research/reports/Vanilla auction house
gold making.md, its last section): what might move WoW Forever's auction house.

    python -I tools/news.py fetch    new items from every source, kept by day
    python -I tools/news.py rate     the day's digest from them, by an agent
    python -I tools/news.py daily    both, then a line to the player when an item
                                     rates high (Windows' task "WoW Companion news")

Fetching is plain code: each source's posts become items with one key, and a
key seen before is never kept again, so the same post on several sites, or on
the next day, is one item (posts copied between sites keep their own keys; the
agent merges those by what they say). A source that fails is named in the
day's file, never skipped silently. Everything lives in
%LOCALAPPDATA%\\wow-companion\\news\\: seen.json, items-<day>.jsonl,
titles-<day>.tsv (what the agent reads first: every title, about a thousand a
day, so nothing is filtered out by keyword before a model has read it),
digest-<day>.md, daily.log.

Sources (each checked to answer without a login, 2026-11-29):
- Blizzard's blue tracker, US and EU forums, kept when it is Forever's
- the Forever hotfix thread, a new post per hotfix batch
- the Forever forum's newest topics (players: exploits and farms show here first)
- Wowhead's Forever news feed
- wago.tools: a new Forever build (product wowf), which comes before notes
- Blizzard's news site, Forever's articles
- Reddit through the Arctic Shift archive (Reddit itself needs OAuth):
  r/wowforever, r/woweconomy, r/classicwow
- Bluesky's public search"""

import json
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
HOME = Path(os.environ["LOCALAPPDATA"]) / "wow-companion" / "news"
HEADERS = {"User-Agent": "Mozilla/5.0 (economy-digest)", "Accept": "application/json"}
FOREVER_CATEGORIES = {346, 347, 352}  # the forums' Forever category and its two below
ARCTIC = "https://arctic-shift.photon-reddit.com/api/posts/search"
SUBREDDITS = ["wowforever", "woweconomy", "classicwow"]
BLUESKY = ['"wow forever"', "wowforever", '"forever" auction house']
DAY = 86400


def get(url, raw=False):
    request = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(request, timeout=60) as response:
        body = response.read().decode("utf-8", "replace")
    return body if raw else json.loads(body)


def stamp(iso):
    return int(datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp())


def item(key, source, at, title, text, url):
    return {"key": key, "source": source, "at": at, "title": title.strip(),
            "text": " ".join(text.split())[:1500], "url": url}


def blue():
    out = []
    for region in ("us", "eu"):
        base = f"https://{region}.forums.blizzard.com/en/wow"
        for p in get(f"{base}/groups/blizzard-tracker/posts.json")["posts"]:
            title = p.get("topic_title") or ""
            if p.get("category_id") not in FOREVER_CATEGORIES and "forever" not in title.lower():
                continue
            out.append(item(f"forum-{region}:{p['id']}", f"blue tracker ({region.upper()})",
                            stamp(p["created_at"]), title, p.get("excerpt") or "", base + p["url"]))
    return out


def hotfixes():
    base = "https://us.forums.blizzard.com/en/wow"
    topic = get(f"{base}/t/2403040.json")
    out = []
    for p in topic["post_stream"]["posts"]:
        out.append(item(f"forum-us:{p['id']}", "Forever hotfixes", stamp(p["created_at"]),
                        topic["title"], strip_html(p["cooked"]), f"{base}/t/2403040/{p['post_number']}"))
    return out


def strip_html(html):
    out, inside = [], False
    for ch in html:
        if ch == "<":
            inside = True
        elif ch == ">":
            inside = False
            out.append(" ")
        elif not inside:
            out.append(ch)
    return "".join(out).replace("&amp;", "&").replace("&quot;", '"').replace("&#39;", "'")


def forum():
    base = "https://us.forums.blizzard.com/en/wow"
    topics = get(f"{base}/c/wow-forever/346.json")["topic_list"]["topics"]
    return [item(f"forum-us-topic:{t['id']}", "Forever forum", stamp(t["created_at"]), t["title"],
                 t.get("excerpt") or "", f"{base}/t/{t['slug']}/{t['id']}")
            for t in topics if not t.get("pinned")]


def wowhead():
    root = ET.fromstring(get("https://www.wowhead.com/news/rss/forever", raw=True))
    out = []
    for entry in root.iter("item"):
        link = entry.findtext("link") or ""
        when = entry.findtext("pubDate") or ""
        at = int(datetime.strptime(when, "%a, %d %b %Y %H:%M:%S %z").timestamp()) if when else 0
        out.append(item(f"wowhead:{link}", "Wowhead", at, entry.findtext("title") or "",
                        strip_html(entry.findtext("description") or ""), link))
    return out


def builds():
    return [item(f"wago:{b['version']}", "wago.tools build", stamp(b["created_at"].replace(" ", "T") + "Z"),
                 f"New WoW Forever client build {b['version']}", "A new build usually comes before its patch notes.",
                 "https://wago.tools/builds")
            for b in get("https://wago.tools/api/builds").get("wowf", [])[:3]]


def blizzard_news():
    url = ("https://news.blizzard.com/en-us/api/news/world-of-warcraft?"
           "feedCxpProductIds%5B%5D=blt2caca37e42f19839&pageSize=20")
    out = []
    for entry in get(url)["feed"]["contentItems"]:
        p = entry.get("properties", {})
        title = p.get("title") or ""
        if "forever" not in title.lower():
            continue
        when = p.get("lastUpdated") or p.get("publishedAt") or ""
        out.append(item(f"bnet:{entry['contentId']}", "Blizzard news", stamp(when) if when else 0, title,
                        p.get("summary") or "", p.get("newsUrl") or p.get("url") or "https://news.blizzard.com"))
    return out


def reddit(since):
    out = []
    for sub in SUBREDDITS:
        after = since
        while True:  # oldest first, a page of 100 at a time, from the last one's time
            query = urllib.parse.urlencode({"subreddit": sub, "after": after, "limit": 100, "sort": "asc",
                                            "fields": "id,title,selftext,created_utc"})
            page = None
            for wait in (30, 60, 120):  # a busy archive answers "Timeout. Maybe slow down a bit"
                try:
                    page = get(f"{ARCTIC}?{query}").get("data") or []
                    break
                except urllib.error.HTTPError as err:
                    if err.code != 422:
                        raise
                    time.sleep(wait)
            if page is None:
                out.append({"failed": f"r/{sub}: the archive timed out three times after {after}"})
                break
            for p in page:
                out.append(item(f"reddit:{p['id']}", f"r/{sub}", p["created_utc"], p["title"],
                                p.get("selftext") or "", f"https://www.reddit.com/comments/{p['id']}"))
            time.sleep(10)  # the archive refuses queries sent close together
            if len(page) < 100:
                break
            after = page[-1]["created_utc"]
    return out


def bluesky(since):
    out = []
    for words in BLUESKY:
        query = urllib.parse.urlencode({"q": words, "limit": 50,
                                        "since": datetime.fromtimestamp(since, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")})
        for p in get(f"https://api.bsky.app/xrpc/app.bsky.feed.searchPosts?{query}").get("posts", []):
            text = p["record"].get("text", "")
            handle, rkey = p["author"]["handle"], p["uri"].rsplit("/", 1)[-1]
            out.append(item(f"bsky:{p['uri']}", "Bluesky", stamp(p["record"]["createdAt"]), text[:120], text,
                            f"https://bsky.app/profile/{handle}/post/{rkey}"))
    return out


def today():
    return datetime.now(timezone.utc).strftime("%Y-%m-%d")


def fetch():
    HOME.mkdir(parents=True, exist_ok=True)
    seen_file = HOME / "seen.json"
    seen = json.loads(seen_file.read_text(encoding="utf-8")) if seen_file.exists() else {}
    since = int(time.time()) - 2 * DAY  # two days back covers a missed run
    sources = [blue, hotfixes, forum, wowhead, builds, blizzard_news,
               lambda: reddit(since), lambda: bluesky(since)]
    names = ["blue tracker", "hotfix thread", "Forever forum", "Wowhead", "wago.tools",
             "Blizzard news", "Reddit (Arctic Shift)", "Bluesky"]
    new, failed = [], []
    for name, source in zip(names, sources):
        try:
            for it in source():
                if "failed" in it:  # a part of a source that failed: the rest is kept
                    failed.append(f"{name}: {it['failed']}")
                elif it["key"] not in seen and it["at"] >= since:
                    seen[it["key"]] = int(time.time())
                    new.append(it)
        except Exception as err:  # a failed source is reported, never skipped silently
            failed.append(f"{name}: {err}")
    day = HOME / f"items-{today()}.jsonl"
    with day.open("a", encoding="utf-8") as f:
        for it in sorted(new, key=lambda it: it["at"]):
            f.write(json.dumps(it, ensure_ascii=False) + "\n")
        for line in failed:
            f.write(json.dumps({"failed": line}) + "\n")
    seen_file.write_text(json.dumps(seen), encoding="utf-8")
    print(f"{len(new)} new items in {day}")
    for line in failed:
        print("failed:", line)
    return day


PROMPT = """You write the player's daily WoW Forever economy digest. Read:
- {titles}: every new item today, one per line: key, source, title (about a
  thousand a day, mostly Reddit). Read all of it and pick every item that could
  bear on the auction house, gold, professions, drops, vendors, bots, exploits,
  hotfixes, phases or raids;
- {items}: the same items whole, one JSON object per line: find a picked item's
  full text by its key with Grep before judging it. A line with "failed" is a
  source that could not be read today: say so at the top of the digest;
- {character}: the player's character, bags, professions and gold (its sections
  are named "== bags ==", "== skills ==" and so on);
- {report}: what moves prices on Forever and in the vanilla re-releases before it
  (the event ratios, the cooldown trades), to judge what an item could do.

Write the digest in Markdown to {digest}, in this shape:
1. A first line: "HIGH: <n>" where n counts the items rated high.
2. ## High: items that name, or are one recipe step from, something the player
   holds, makes or is buying, or that change a whole category's supply or demand
   (a phase or raid date, a drop rate, a vendor price, a profession cooldown, a
   ban wave, an exploit being farmed). Each: what it is (with its link), what it
   could move and which way, by how much if the report gives a ratio, and the
   source's reliability (Blizzard's own words, a news site, a player's claim).
3. ## Watch: plausible but indirect.
4. ## Not about the economy: only a count by source.
Merge items that report the same thing (the same hotfix on several sites is one
entry, with every link). Never invent a price; say "unknown" where it is. Be
brief: the player reads this on a phone."""


def rate(day=None):
    day = day or today()
    items = HOME / f"items-{day}.jsonl"
    digest = HOME / f"digest-{day}.md"
    if not items.exists() or not items.read_text(encoding="utf-8").strip():
        digest.write_text("HIGH: 0\n\nNothing new today.\n", encoding="utf-8")
        return digest
    titles = HOME / f"titles-{day}.tsv"
    with titles.open("w", encoding="utf-8") as f:
        for line in items.read_text(encoding="utf-8").splitlines():
            it = json.loads(line)
            if "key" in it:
                f.write(f"{it['key']}\t{it['source']}\t{' '.join(it['title'].split())}\n")
    prompt = PROMPT.format(titles=titles, items=items, digest=digest,
                           character=Path(os.environ["LOCALAPPDATA"]) / "wow-companion" / "character.txt",
                           report=REPO / "docs" / "research" / "reports" / "Vanilla auction house gold making.md")
    subprocess.run(["claude", "-p", "--model", "sonnet", "--allowedTools", "Read,Write,Grep",
                    "--add-dir", str(HOME), "--add-dir", str(HOME.parent)],
                   input=prompt, text=True, encoding="utf-8", cwd=REPO, check=True, timeout=900,
                   stdout=sys.stdout, stderr=sys.stderr, creationflags=NO_WINDOW)
    print(f"digest: {digest}")
    return digest


NO_WINDOW = 0x08000000  # the daily task runs under pythonw: no console flashes up


def daily():
    HOME.mkdir(parents=True, exist_ok=True)
    sys.stdout = sys.stderr = open(HOME / "daily.log", "a", encoding="utf-8", buffering=1)
    print(f"--- {datetime.now(timezone.utc):%Y-%m-%d %H:%M} UTC")
    fetch()
    digest = rate()
    text = digest.read_text(encoding="utf-8") if digest.exists() else ""
    first = text.splitlines()[0] if text else ""
    if first.startswith("HIGH:") and first.split(":")[1].strip() not in ("", "0"):
        exe = REPO / "target" / "debug" / "wow-companion.exe"
        subprocess.run([str(exe), "tell", "r2",
                        f"Typed by the news digest for the player: today's economy digest has {first.split(':')[1].strip()} "
                        f"high item(s), in {digest}. Read its High section and tell the player in a few short lines "
                        "what could move and what, if anything, to do about it. No research unless they ask."],
                       check=False, stdout=sys.stdout, stderr=sys.stderr, creationflags=NO_WINDOW)


if __name__ == "__main__":
    {"fetch": fetch, "rate": rate, "daily": daily}[sys.argv[1]]()
