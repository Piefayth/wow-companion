"""Data we hold that nothing reads (python -I tools/guard.py tools/test_data_coverage.py [--table]; needs lupa).

The Compendium read only EG Link's plain loot keys ("npc:N") while 6,313 keys were variants
("|group", "|quest", "|spell:S"): whole kinds of data held never reached a page (aebc7d8). This
holds the class: every shape of the data we hold is enumerated from the data and its writers, and
each must be read by some reader, or be listed with its reason in tools/data_coverage_allow.txt
("<shape globs, by spaces>\\t<gap: ticket | deliberate: why>"), so a new field or key form is never
again silently ignored. A gap that is read now, or a glob that matches no shape, fails too: the list
only says what is true.

The shapes:
  harvest:<kind>.<field>, harvest:<kind>.rows.<field>
      every field of every record kind Harvest writes (Model.lua's FIELDS and ROWS, and every older
      schema's, BEFORE: the save keeps every chunk), the session header's keys (Journal.lua's
      session(), its nameplate settings) and the fields a writer hands over live that no line
      holds (a `{ kind = "..." }` literal in addon/Harvest with keys FIELDS lacks)
  eglink:<table>.f<i>[.p<j>[.s<k>]], droptables:<table>.f<i>...
      every tab-separated field of every record in the data addons (Compendium_EGLink,
      Compendium_DropTables) as the data holds them, each row's comma parts and slash slots
  eglink:loot[<form>]
      every form of a loot key in the data (its side and its ways: "npc:N|spell:N|group")

Read means:
  - a Harvest field: some reader of the Compendium (the whole Harvest_Checklist addon loaded on
    tools/test_checklist_window.py's stand-in of the game: the journal read back by Checklist.lua and
    handed to Creatures.lua's and BookStore.lua's takers, and the live records Harvest.On hands it) or
    of WowCompanion_Loot (whose tallies its pages show) looks the field up on a record of its kind
    (each record a proxy that notes every key asked of it); generated records of every kind, many
    values of each field, so every branch a value opens is taken
  - a field of a data addon: changing it changes what Claims.lua parses (the paths of its answer
    that change), and some consumer (the Compendium's pages of things that hold it, their places,
    the claims folded into the book, Provide.lua's capabilities) reads one of those paths of a
    Claims answer (each answer a proxy too); a loot key's form: some consumer asks Cl.Loot for a key
    of that form and reads its answer
The table (--table) prints each shape, how many records hold it here (the data addons'; Harvest's
are counted from the real journal by the audit, not here), what reads it, and the allow list's word.
"""
import fnmatch
import os
import random
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402
from wowsim import compendium as tc  # noqa: E402
tw = tc

ROOT = os.path.join(HERE, "..")
HARVEST = os.path.join(ROOT, "addon", "Harvest")
ALLOW = os.path.join(HERE, "data_coverage_allow.txt")
MAP = tw.MAP

# Proxies: a table whose every key asked is noted (READ[path][where]: the reader's file:function),
# and pairs/next over one noted as ".*". QUIET counts the Claims calls in progress: what Claims reads
# of its own answers is no consumer's. ROUTING is what hands a record on without using it: a copy
# made unplaced inside an instance (Checklist.lua's take) and a place put on its zone (BookStore.lua's
# onZone), whose reads are no reader's.
PROXY = r"""
READ, ASKED, QUIET = {}, {}, 0
local ROUTING = { ["Model.lua:Line"] = true, ["Model.lua:rows"] = true, ["Checklist.lua:take"] = true, ["BookStore.lua:onZone"] = true }
local RAW, PATH = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local rawpairs, rawnext = pairs, next
local function key(k) return type(k) == "number" and "#" or tostring(k) end
-- the reader level frames up: "File.lua:function"
local function who(level)
	local i = debug.getinfo(level + 1, "Sn")
	if not i then return "?" end
	return (i.source:match("^@(.*)$") or "test") .. ":" .. (i.name or "?")
end
local function note(path, at)
	-- the test's own code (its chunks: "test", or a call from Python) is no reader
	if QUIET ~= 0 or ROUTING[at] or at == "?" or at:sub(1, 5) == "test:" then return end
	local r = READ[path] or {}
	READ[path] = r
	r[at] = true
end
local proxies = {}
local wrap
local function proxy(raw, path, deep)
	local existing = proxies[raw]
	if existing and PATH[existing] == path then return existing end
	local p = {}
	proxies[raw] = p
	RAW[p], PATH[p] = raw, path
	return setmetatable(p, {
		__index = function(_, k)
			local v = raw[k]
			local at, by = path .. "." .. key(k), who(2)
			note(at, by)
			if deep then return wrap(v, at, by) end
			return v
		end,
		__newindex = function(_, k, v) raw[k] = v end })
end
-- a Claims answer as a consumer sees it: a list a copy of its elements wrapped (# and ipairs are
-- raw in Lua 5.1; the list handed over notes its elements read), anything else a proxy whose values
-- are wrapped as they are asked
function wrap(v, path, by)
	if type(v) ~= "table" or RAW[v] then return v end
	local n = #v
	if n > 0 then
		local out = {}
		for i = 1, n do out[i] = wrap(v[i], path .. ".#", by) end
		note(path, by)
		note(path .. ".#", by)
		return out
	end
	return proxy(v, path, true)
end
WRAP = wrap
function next(t, k)
	local raw = RAW[t]
	if not raw then return rawnext(t, k) end
	note(PATH[t] .. ".*", who(2))
	return rawnext(raw, k)
end
function pairs(t)
	local raw = RAW[t]
	if not raw then return rawpairs(t) end
	local by = who(2)
	note(PATH[t] .. ".*", by)
	return function(_, k)
		local nk, v = rawnext(raw, k)
		if nk == nil then return nil end
		return nk, wrap(v, PATH[t] .. "." .. key(nk), by)
	end, t, nil
end
-- a Harvest record: its own keys noted under its kind, its rows' under kind.rows
function RECORD(rec)
	local kind = rec.kind
	if type(rec.rows) == "table" then
		local rows = {}
		for i, r in ipairs(rec.rows) do rows[i] = type(r) == "table" and proxy(r, "harvest:" .. kind .. ".rows") or r end
		rec.rows = rows
	end
	return proxy(rec, "harvest:" .. kind)
end
"""

# Each value a field of a record may take (by its name, a kind's own first): enough of each so every
# branch a reader takes on it is taken. Booleans are Records.lua's FLAGS, lists its TEXT.
WORDS = {
    "via": ["plate", "target", "mouse", "soft"],
    "edge": ["in", "out", "near", "range", "hold"],
    "soft": ["enemy", "friend", "interact"],
    "what": ["merchant", "gossip", "quest", "banker", "taxiNode", "binder", "text", "mailInfo", "trainer", "greeting",
             "auction", "stable", "guildbank", "petition", "tabard", "barber"],
    "loot.window": ["kill", "skin", "herb", "mine", "pick", "fish", "open", "item", "living", "disenchant"],
    "empty.window": ["kill", "skin", "herb", "mine", "fish", "open"],
    "variant.window": ["kill", "skin", "open", "item", "fish"],
    "offer.window": ["gossip", "greeting", "detail", "progress", "reward"],
    "result": ["lootable", "empty", "tagged", "unknown"],
    "was": ["empty", "tagged", "lootable", None],
    "by": ["open", "skin", "window", "close"],
    "as": [None, None, "taxi", "ghost"],
    "instance.type": ["none", "none", "party", "raid", "pvp"],
    "trainer.type": [0, 2, 3],
    "class": ["normal", "elite", "rare", "rareelite", "worldboss", "trivial", "minus"],
    "log.rows.state": ["ready", "active", "failed"],
    "offer.rows.state": ["offer", "active", "ready", "available", "complete"],
    "trainer.rows.state": ["available", "unavailable", "used"],
    # a flight map's node: Enum.FlightPathState (current, reachable, unreachable)
    "flight.rows.reach": [0, 1, 2],
    "threat": [-1, -1, 0, 1, 2, 3],
    "speed": [0, 0, 7],
    "runspeed": [7],
    "map": [MAP, MAP, MAP, 1411],
    "src": ["npc", "npc", "object", "item"],
    "error": ["ERR_QUEST_ALREADY_DONE", "ERR_USE_TOO_FAR"],
    "start": ["login", "reload", "chunk", "on"],
}
TABLES = {"items", "currencies", "rewards", "choices", "spells", "range", "creatures"}


def records_text(name):
    with open(os.path.join(ROOT, "addon", name), encoding="utf-8") as f:
        return f.read()


RECORDS = records_text(os.path.join("Harvest_Checklist", "Records.lua"))
FLAGS = set()  # Model.lua's booleans (M.Schema.FLAGS), filled as the shapes are read
TEXT = set(re.findall(r"(\w+) = true", re.search(r"local TEXT = \{(.*?)\}", RECORDS, re.S).group(1)))


def value(rnd, kind, name, live):
    for k in (kind + "." + name, name):
        if k in WORDS:
            return rnd.choice(WORDS[k])
    if name in FLAGS or name in ("combat", "target", "mine", "late", "won", "raid", "loading"):
        return rnd.choice([True, False, None])
    if name in TEXT:
        return rnd.choice(["1", "1,2", "3+4", None])
    if name == "events":
        return rnd.choice([{}, {141: 235469}])
    if name in TABLES:
        t = rnd.choice([{}, {101: 2, 102: 1}, {900: 1}])
        return t if live else ",".join("%d:%d" % kv for kv in t.items()) or "."
    if name in ("x", "y"):
        return rnd.uniform(100, 900)
    if name in ("z", "ze", "facing", "arc", "reach", "alpha", "age"):
        return round(rnd.uniform(0, 10), 2)
    if name == "guid":
        return "Creature-0-1-1-1-%d-00000000%02d" % (rnd.randint(1, 9), rnd.randint(0, 99))
    if name == "near":
        return rnd.choice([0, 1, 3, 9, 15, 31])
    if name in ("npc", "id", "life", "k", "quest"):
        return rnd.randint(1, 9)
    return rnd.randint(1, 20)


# what each writer always names (never "-"): the thing, the place's map, the kind of window or edge,
# a window's takings
ALWAYS = {"map", "npc", "k", "id", "quest", "window", "what", "via", "edge", "soft", "items", "copper", "line", "spell", "item"}


def make(rnd, kind, fields, rows, live):
    rec = {"kind": kind}
    for name in fields:
        if name == "source":
            if rnd.random() < 0.9:
                rec["src"], rec["id"] = rnd.choice(WORDS["src"]), rnd.randint(1, 9)
        elif name == "rows":
            if rnd.random() < 0.9 and rows:
                # a row's table is a table either way (Model.lua writes it "id*n+id*n")
                # (a cell unknown at times, but a row's first: what the row is, its ware, spell, quest);
                # a live one holds a row at least (a list read last is the one kept, as a map's own:
                # the journal's lines hold the empty lists)
                built = []
                for _ in range(rnd.randint(1 if live else 0, 3)):
                    row = {n: value(rnd, kind + ".rows", n, True) for n in rows if n == rows[0] or rnd.random() < 0.7}
                    # a row's place is both its numbers or neither (Core.lua's H.Point)
                    if "x" in rows and "y" in rows and ("x" in row) != ("y" in row):
                        row["x"] = value(rnd, kind + ".rows", "x", True)
                        row["y"] = value(rnd, kind + ".rows", "y", True)
                    built.append(row)
                rec["rows"] = built
        elif name in ALWAYS or rnd.random() < 0.6:
            rec[name] = value(rnd, kind, name, live)
    # a place is both its numbers or neither (Core.lua's H.Point)
    if ("x" in rec) != ("y" in rec):
        rec.pop("x", None), rec.pop("y", None)
    # a calm creature half the time (Places.lua places only those)
    if "threat" in fields and rnd.random() < 0.5:
        rec.update(tc.CALM)
    return {k: v for k, v in rec.items() if v is not None}


def lua_list(t):
    """a Lua table of strings as a Python list, in its order"""
    return [t[i] for i in range(1, len(t) + 1)]


def literal_keys():
    """{kind: [keys]}: what each `{ kind = "..." }` literal in addon/Harvest hands over (its keys at
    the literal's own depth)"""
    out = {}
    for name in sorted(os.listdir(HARVEST)):
        if not name.endswith(".lua"):
            continue
        text = open(os.path.join(HARVEST, name), encoding="utf-8").read()
        for m in re.finditer(r'\{\s*kind\s*=\s*"(\w+)"', text):
            depth, j = 0, m.start()
            for j in range(m.start(), len(text)):
                depth += {"{": 1, "}": -1}.get(text[j], 0)
                if depth == 0:
                    break
            body, d, keys = text[m.start() + 1:j], 0, []
            for k in re.finditer(r"[{}]|(?<![\w.])(\w+)\s*=(?!=)", body):
                if k.group(0) in "{}":
                    d += 1 if k.group(0) == "{" else -1
                elif d == 0:
                    keys.append(k.group(1))
            out.setdefault(m.group(1), set()).update(keys)
    return out


def harvest_shapes(lua, M):
    """{shape: [the schemas whose lines hold it]}, and the generated journal's chunks and live records"""
    shapes = {}
    fields_of = {}  # (schema, kind) -> fields
    schema = tc.SCHEMA
    for kind in M.Schema.FIELDS:
        fields_of[(schema, kind)] = lua_list(M.Schema.FIELDS[kind])
    for s in M.Schema.BEFORE:
        for kind in M.Schema.BEFORE[s]:
            fields_of[(s, kind)] = lua_list(M.Schema.BEFORE[s][kind])
    rows = {kind: lua_list(M.Schema.ROWS[kind]) for kind in M.Schema.ROWS}
    FLAGS.update(M.Schema.FLAGS)
    for (s, kind), fields in fields_of.items():
        for f in fields:
            names = ["src", "id"] if f == "source" else (["rows." + r for r in rows.get(kind, [])] if f == "rows" else [f])
            for n in names:
                shapes.setdefault("harvest:%s.%s" % (kind, n), set()).add(s)
    # the session header (Journal.lua's session() and its nameplate settings)
    journal = open(os.path.join(HARVEST, "Journal.lua"), encoding="utf-8").read()
    head = re.search(r"local function session\([^)]*\).*?local rec = \{(.*?)\n\t\}", journal, re.S).group(1)
    cvars = re.findall(r'"(\w+)"', re.search(r"local CVARS = \{(.*?)\}", journal, re.S).group(1))
    header = sorted(set(re.findall(r"(?<![\w.])(\w+) = ", head)) - {"kind"}) + cvars
    for k in header:
        shapes.setdefault("harvest:session." + k, set()).add(schema)
    # a chunk's counts: the developers' counters (Core.lua's H.counts), never a record's fields
    shapes.setdefault("harvest:count", set()).add(schema)
    # what writers hand over live beyond the line's fields
    live = {}
    for kind, keys in literal_keys().items():
        if kind in ("session", "count"):
            continue
        line = set(fields_of.get((schema, kind), [])) | {"kind"}
        if "source" in line:
            line |= {"src", "id"}
        extra = sorted(set(keys) - line)
        if extra:
            live[kind] = extra
            for k in extra:
                shapes.setdefault("harvest:%s.%s" % (kind, k), set()).add("live")

    rnd = random.Random(7)
    # each kind of each schema its own stream: a kind added to one schema never changes another's lines
    # (schema 27's variant entries for 11 to 26 left the current taxi lines' rows unread)
    streams = {}
    chunks, t = [], 1000
    by_schema = {}
    for (s, kind), fields in fields_of.items():
        by_schema.setdefault(s, []).append((kind, fields))
    for s in sorted(by_schema):
        lines = []
        for n in range(6):
            head = dict(tc.TRUSTED, kind="session", time=t, schema=s, character="c1",
                        start=rnd.choice(WORDS["start"]), instance=rnd.choice(["none", "none", "party"]))
            for k in header:
                head.setdefault(k, value(rnd, "session", k, False))
            head["schema"], head["time"] = s, t
            lines.append(M.Line(tc.to_lua(lua, head), 0))
            for i in range(30):
                for kind, fields in by_schema[s]:
                    stream = streams.setdefault((s, kind), random.Random("%d:%s" % (s, kind)))
                    rec = make(stream, kind, fields, rows.get(kind), False)
                    # A complete sample needs a coherent set of player and plate fields.
                    if kind == "at" and "sample" in fields and i == 0:
                        rec.update({k: v for k, v in tc.TRUSTED.items() if k.startswith("nameplate")})
                        rec.update(x=500, y=500, art=1, sample=1, ms=1000, eligible=True, complete=True, missing=0,
                                   loading=False, restricted=False, mounted=False,
                                   rows=[dict(life=1, npc=9, dead=False, tap=False, combat=False, threat=-1,
                                              near=9, range={101: 1}, speed=0, runspeed=7, mine=False)])
                        rec.pop("as", None)
                    # Each chunk's first edge is a calm, placed plate reading, sure to reach Places'
                    # observation (which alone reads an edge's place): left to the draw, no journal edge
                    # reached it and edge.y's readers hung on one live record, lost to schema 32's draw
                    # (2026-12-15)
                    if kind == "edge" and i == 0:
                        calm = dict(edge="in", npc=9, life=1, near=9, dead=False, loading=False, x=500, y=500, tap=False,
                                    combat=False, target=False, threat=-1, mine=False, speed=0, runspeed=7)
                        rec.update({k: v for k, v in calm.items() if k in fields})
                    # the last of each chunk: a row without each of its cells in turn (a reader may read
                    # one cell only where another is missing: a lesson's level where it needs no rank)
                    cells = rows.get(kind)
                    if i == 29 and cells and "rows" in fields:
                        rec["rows"] = [{c: value(stream, kind + ".rows", c, True) for c in cells if c != left}
                                       for left in cells[1:]]
                    # a kind no longer written (no FIELDS now) is written in its own schema's fields
                    gone = M.Schema.FIELDS[kind] is None
                    if gone:
                        M.Schema.FIELDS[kind] = lua.table_from(fields)
                    lines.append(M.Line(tc.to_lua(lua, rec), 1 + i))
                    if gone:
                        M.Schema.FIELDS[kind] = None
            t += 1000
        # an older schema's line is its FIELDS where BEFORE lacks the kind: Model.lua writes the
        # current shape, so the older one is written by hand from its field list
        if s != schema:
            lines = [older(lua, M, line, s, fields_of, rows) for line in lines]
        chunks.append("\n".join(lines))
    lives = []
    for i in range(300):
        for kind in M.Schema.FIELDS:
            rec = make(rnd, kind, fields_of[(schema, kind)], rows.get(kind), True)
            for k in live.get(kind, []):
                rec[k] = value(rnd, kind, k, True)
            lives.append({k: v for k, v in rec.items() if v is not None})
    return shapes, chunks, lives, t


def older(lua, M, line, s, fields_of, rows):
    """a current line rewritten in schema s's fields: each field its own word, by name"""
    parts = line.split(" ")
    kind = parts[1]
    if kind in ("session", "count") or (s, kind) not in fields_of or not M.Schema.FIELDS[kind]:
        return line
    current = lua_list(M.Schema.FIELDS[kind]) if M.Schema.FIELDS[kind] else []
    words = dict(zip(current, parts[2:]))
    rnd = random.Random(line)
    out = parts[:2]
    for f in fields_of[(s, kind)]:
        out.append(words.get(f) or (str(rnd.randint(1, 9)) if f != "rows" else "-"))
    return " ".join(out)


LOOT_LIVE = r"""
local fns = {}
Harvest = { On = function(a, b) fns[#fns + 1] = b or a end, Model = { KEEP = 600 } }
WC = {  Saved = function() end, LootData = { Changed = function() end } }
WowCompanionLootDB = {}
time = os.time
C_QuestLog = { GetNumQuestLogEntries = function() return 0 end }
C_Item = { GetItemInfo = function() end, GetItemInfoInstant = function() end }
Enum = { ItemClass = { Questitem = 12 } }
function HAND(rec) for _, fn in ipairs(fns) do fn(rec) end end
"""


def reads(g):
    """READ as {path: [where]}"""
    return {path: sorted(at for at in where) for path, where in g.READ.items()}


def harvest_reads(shapes, chunks, lives):
    """{shape: [where it is read: "File.lua:function"]}"""
    lua, _ = tw.setup(0, chunks=chunks)
    lua.execute(PROXY)
    g = lua.globals()
    # every record the journal hands over, and each live one, a proxy
    lua.execute(r"""
local R = HarvestChecklist.Records
local reader = R.Reader
-- (every kind, whatever the takers declared: what each reader reads is what is measured); a live
-- record is read from its line as the journal's are (Checklist.lua), so its reads are noted there
R.Reader = function(text)
	local read, at = reader(text)
	return function(fn, stop) return read(function(rec, time) fn(RECORD(rec), time) end, stop) end, at
end
local line = R.Line
R.Line = function(text, head, fn) return line(text, head, function(rec, time) fn(RECORD(rec), time) end) end
HarvestChecklist.Read()
for _ = 1, 100000 do
	UPDATE(0.1)
	if HarvestChecklist.Ready() then break end
end
assert(HarvestChecklist.Ready(), "the journal was never read")
""")
    # Exercise a complete service sample through the real surface decoder.
    g.HARVEST_ON(lua.eval("RECORD")(lua.table_from(dict(kind="interaction", src="npc", id=8, what="merchant",
        map=MAP, x=300, y=400, inst=1, north=11, west=12, z=20, ze=1, ms=10))))
    for rec in lives:
        g.HARVEST_ON(lua.eval("RECORD")(tc.to_lua(lua, rec)))
    # what was folded is read again as the pages are drawn (a vendor's rows are kept whole): every
    # thing's page, every item and quest a record names, and the lists
    g.SHOW = lua.execute(r"""
local book, keys, has = HarvestChecklist.BookStore.catalogue, {}, {}
local function add(k) if not has[k] then has[k] = true keys[#keys + 1] = k end end
for i = 1, 20 do add("item:" .. i) add("item:" .. (100 + i)) add("quest:" .. i) end
add("item:900")
for _, side in ipairs({ "npc", "object" }) do
	for id in pairs(book[side .. "s"]) do add(side .. ":" .. id) end
end
return keys
""")
    g.IDS = lua.table()
    problems = run_consumers(lua)
    read = reads(g)
    # the journal's read skips every kind no taker declared (Checklist's C.RecordKinds): each kind a
    # reader of the journal reads a field of (here every kind reached them: this read is unfiltered)
    # must be declared, or the game's read would never hand it on. The takers' kinds are their dispatch
    # tables' keys (Book's, Places', the checklist's own), so a handler declares its kind; this holds
    # what reads a field outside them (a kind used by its name alone, as Places' layer, reads none)
    declared = set(tc.plain(g.HarvestChecklist.RecordKinds()))
    handled = {}
    for path, where in read.items():
        kind, _, field = path.partition(":")[2].partition(".")
        if path.startswith("harvest:") and field and field != "kind":
            handled.setdefault(kind, set()).update(where)
    for kind in sorted(set(handled) - declared):
        problems.append("the journal's kind %r is read (%s) but no taker declares it (C.OnRecord's kinds): "
                        "the read would skip it" % (kind, ", ".join(sorted(handled[kind]))))
    loot = luagame.runtime()
    loot.execute(LOOT_LIVE)
    loot.execute(PROXY)
    loot.eval("function(text) return assert(loadstring(text, '@Loot.lua'))() end")(
        open(os.path.join(ROOT, "addon", "WowCompanion_Loot", "Loot.lua"), encoding="utf-8").read())
    for rec in lives:
        loot.globals().HAND(loot.eval("RECORD")(tc.to_lua(loot, rec)))
    for path, where in reads(loot.globals()).items():
        read[path] = sorted(set(read.get(path, [])) | set(where))
    out = {}
    for shape in shapes:
        if shape == "harvest:count":
            out[shape] = sorted(set(w for path, where in read.items() if path.startswith("harvest:count.") for w in where))
        else:
            out[shape] = read.get(shape, [])
    return out, problems


# The data addons' atoms: each record split by tabs into fields, a field by ";" into rows, a row by
# "," into parts, a part by "/" into slots; and a part whose every value in the data is one word
# (letters only: a window's name, a side) each word apart ("f8.p1=merchant"); counted over the data,
# with up to SAMPLE records of each (and 40 to try when those parse it into nothing). A table of the pack holding no strings (its imports) is no data
# of records.
ATOMS = r"""
local SAMPLE = ...
local out = {}
local function count(name, id)
	local a = out[name]
	if not a then a = { n = 0, ids = {}, more = {} } out[name] = a end
	a.n = a.n + 1
	if #a.ids < SAMPLE then a.ids[#a.ids + 1] = id end
	if #a.more < 40 then a.more[#a.more + 1] = id end
end
local function each(prefix, t)
	for table, records in pairs(t) do
		if type(records) == "table" then
			local words, mixed, types = {}, {}, {} -- "fI.pJ" -> { [form] = { ids } }, those not all one kind of form, the kind
			for id, s in pairs(records) do
				if type(s) == "string" then
					local i = 0
					for f in (s .. "\t"):gmatch("([^\t]*)\t") do
						i = i + 1
						if f ~= "" then
							local base = prefix .. table .. ".f" .. i
							count(base, id)
							local parts, slots, said = {}, {}, {}
							for row in f:gmatch("[^;]+") do
								local j = 0
								for p in (row .. ","):gmatch("([^,]*),") do
									j = j + 1
									local at = "f" .. i .. ".p" .. j
									if p ~= "" and not parts[j] then parts[j] = true count(base .. ".p" .. j, id) end
									if p ~= "" then
										-- a word ("=merchant"), or a letter before an ID ("~i" of "i2488")
										local form = p:match("^%a+$") and "=" .. p or p:match("^%a+%d+$") and "~" .. p:match("^%a+")
										local was = types[at]
										if form and (not was or was == form:sub(1, 1)) then
											types[at] = form:sub(1, 1)
											if not said[at .. form] then
												said[at .. form] = true
												words[at] = words[at] or {}
												local w = words[at][form] or {}
												words[at][form] = w
												w[#w + 1] = id
											end
										else
											mixed[at] = true
										end
									end
									if p:find("/", 1, true) then
										local k = 0
										for sl in (p .. "/"):gmatch("([^/]*)/") do
											k = k + 1
											if sl ~= "" and not slots[j .. "." .. k] then
												slots[j .. "." .. k] = true
												count(base .. ".p" .. j .. ".s" .. k, id)
											end
										end
									end
								end
							end
						end
					end
				end
			end
			for at, list in pairs(words) do
				if not mixed[at] then
					for word, ids in pairs(list) do
						for _, id in ipairs(ids) do count(prefix .. table .. "." .. at .. word, id) end
					end
				end
			end
		end
	end
end
if CompendiumEGLink then each("eglink:", CompendiumEGLink) end
if CompendiumDropTables then each("droptables:", CompendiumDropTables) end
-- the loot keys' forms: their side, and each way with its numbers as N
for key in pairs(CompendiumEGLink and CompendiumEGLink.loot or {}) do
	count("eglink:loot[" .. key:gsub("%d+", "N") .. "]", key)
end
return out
"""

# The atom changed in every row of the record (a field, a row's part, a part's slot; with a form, only
# a part of that form: "=word" that word, "~i" a letter i before an ID): its last number one more, a
# value with no number an "x" longer. Changed, never blanked: a blank part can make its whole row
# unreadable, which would credit the row's other parts' readers to it.
PERTURB = r"""
local function of(p, form)
	if not form then return true end
	if form:sub(1, 1) == "=" then return p == form:sub(2) end
	return p:match("^%a+%d+$") ~= nil and p:match("^%a+") == form:sub(2)
end
local function change(v)
	if v == "" then return v end
	local a, num, b = v:match("^(.-)(%d+)(%D*)$")
	if num then return a .. (tonumber(num) + 1) .. b end
	return v .. "x"
end
-- a part changed: slot k of it, else each slot
local function part(p, k)
	local slots, q = {}, 0
	for sl in (p .. "/"):gmatch("([^/]*)/") do
		q = q + 1
		slots[q] = (not k or q == k) and change(sl) or sl
	end
	return table.concat(slots, "/")
end
return function(s, i, j, k, form)
	local out, n = {}, 0
	for f in (s .. "\t"):gmatch("([^\t]*)\t") do
		n = n + 1
		if n == i then
			local rows = {}
			for row in (f .. ";"):gmatch("([^;]*);") do
				local parts, m = {}, 0
				for p in (row .. ","):gmatch("([^,]*),") do
					m = m + 1
					if (not j or m == j) and of(p, form) then p = part(p, k) end
					parts[m] = p
				end
				rows[#rows + 1] = table.concat(parts, ",")
			end
			f = table.concat(rows, ";")
		end
		out[n] = f
	end
	return table.concat(out, "\t")
end
"""

# a Claims answer's paths that differ between two answers (lists' elements as "#")
DIFF = r"""
local function key(k) return type(k) == "number" and "#" or tostring(k) end
local function diff(a, b, path, out)
	if type(a) ~= "table" or type(b) ~= "table" then
		if a ~= b then out[path] = true end
		return
	end
	for k, v in pairs(a) do diff(v, b[k], path .. "." .. key(k), out) end
	for k, v in pairs(b) do if a[k] == nil then diff(nil, v, path .. "." .. key(k), out) end end
end
return function(a, b, path) local out = {} diff(a, b, path, out) return out end
"""

# which Claims function parses which table of the packs (an ID of it its argument)
PARSER = {
    "eglink:npc": "Npc", "eglink:object": "Object", "eglink:quest": "Quest", "eglink:questText": "QuestText", "eglink:questObj": "QuestObjectives",
    "eglink:encounter": "Encounter", "eglink:roll": "Roll", "eglink:instance": "Instance",
    "eglink:turnIn": "TurnIn", "eglink:creaturePay": "CreaturePay", "eglink:factionRep": "FactionRep",
    "eglink:vendor": "Vendor",
    "eglink:trainer": "Trainer", "eglink:loot": "Loot", "eglink:route": "Routes", "eglink:item": "Item",
    "eglink:flight": "Flight", "eglink:lootOf": "LootOf", "eglink:builds": "Source", "eglink:zoneQuests": "QuestsOn",
    "eglink:lootQuest": "LootQuests", "eglink:also": "AlsoDone",
    "droptables:mob": "Drops",
    "droptables:item": "Item",
}
# the Claims functions a consumer calls, each answer a proxy
ANSWERS = ["Npc", "Object", "Quest", "QuestText", "QuestObjectives", "Encounter", "Roll", "Instance",
           "TurnIn", "CreaturePay", "FactionRep",
           "Vendor", "Trainer", "Loot", "Drops", "Item", "Routes", "Master", "Flight", "LootOf",
           "Source", "DropSource", "CREDITS", "QuestsOn", "ItemName", "ItemIds", "LootQuests", "AlsoDone"]


def atom(shape):
    """(table, [field, part, slot], form) of an atom's shape"""
    table, path = shape.split(".", 1)
    form = re.search(r"[=~].*$", path)
    if form:
        path = path[:form.start()]
    return table, [int(p[1:]) for p in path.split(".")], form.group(0) if form else None


def claims_reads():
    """({shape: records holding it}, {shape: ([where read], what it parses into)}, problems)"""
    lua, _ = tw.setup(0, chunks=[], packs=True)
    atoms = lua.execute(ATOMS, 3)
    perturb = lua.execute(PERTURB)
    diff = lua.execute(DIFF)
    g = lua.globals()
    Cl = g.HarvestChecklist.Claims
    stores = Cl.Stores()
    packs = {"eglink": g.CompendiumEGLink, "droptables": g.CompendiumDropTables}

    def ask(fn, id):
        if fn == "QuestsOn":
            return Cl.QuestsOn(id, g.HarvestChecklist.BookStore.book.quests)
        if fn == "LootOf":
            side, n = str(id).split(":")
            return Cl.LootOf(side, int(n))
        return Cl[fn](id)

    def clear():
        Cl.cache = None

    parsed = {}  # shape -> the parsed paths changing it changes
    for shape in atoms:
        if "[" in shape:
            continue
        table, parts, word = atom(shape)
        fn = PARSER.get(table)
        if not fn:
            parsed[shape] = set()
            continue
        source, name = table.split(":")
        data = packs[source][name]
        changed = set()
        # SAMPLE records, and more while none of them parses it into anything (a field another
        # source's answers first for most records: an item's name both packs give)
        for i, id in enumerate(lua_list(atoms[shape].more)):
            if i >= 3 and changed:
                break
            s = data[id]
            clear()
            before = ask(fn, id)
            data[id] = perturb(s, *(parts + [None] * (3 - len(parts))), word)
            clear()
            after = ask(fn, id)
            data[id] = s
            changed |= set(diff(before, after, fn))
        clear()
        parsed[shape] = changed
    # each way of a loot key form ("|group", "|luremaster:2"...) is parsed into something: the same
    # record under the key without it answers otherwise (a way Claims.lua does not know answers alike)
    loot = packs["eglink"]["loot"]
    ways = []
    for shape in atoms:
        if not shape.startswith("eglink:loot["):
            continue
        key = lua_list(atoms[shape].ids)[0]
        for way in re.findall(r"\|[^|]+", key):
            bare = key.replace(way, "", 1)
            had = loot[bare]
            loot[bare] = loot[key]
            clear()
            if not set(diff(Cl.Loot(key), Cl.Loot(bare), "Loot")) - {"Loot.id"}:
                ways.append("loot key %s's way %s is parsed into nothing (Claims.lua's Cl.Loot)" % (key, way))
            loot[bare] = had
            clear()
    # the things to show: every sampled record's own thing, and the items its loot gave
    keys, ids = set(), {"npc": set(), "object": set()}
    for shape in atoms:
        table = shape.split(".", 1)[0].split("[")[0]
        for id in lua_list(atoms[shape].ids):
            for k in things(table, id, Cl):
                keys.add(k)
                side, n = k.split(":")
                if side in ids:
                    ids[side].add(int(n))
    # the consumers, with every Claims answer a proxy and the loot keys asked kept by form
    lua.execute(PROXY)
    g.ANSWERS = lua.table_from(ANSWERS)
    lua.execute(r"""
local Cl = HarvestChecklist.Claims
for _, name in ipairs(ANSWERS) do
	local fn = Cl[name]
	Cl[name] = function(a, b)
		QUIET = QUIET + 1
		local ok, r = pcall(fn, a, b)
		QUIET = QUIET - 1
		if not ok then error(r) end
		if QUIET > 0 then return r end
		local i = debug.getinfo(2, "Sn") or { source = "test" }
		local by = (i.source:match("^@(.*)$") or "test") .. ":" .. (i.name or "?")
		READ[name] = READ[name] or {}
		READ[name][by] = true
		if name == "Loot" then
			local form = "eglink:loot[" .. tostring(a):gsub("%d+", "N") .. "]"
			ASKED[form] = ASKED[form] or {}
			ASKED[form][by] = true
		end
		return WRAP(r, name, by)
	end
end
debugprofilestop = function() return 0 end
""")
    g.SHOW = lua.table_from(sorted(keys))
    g.IDS = tc.to_lua(lua, {k: sorted(v) for k, v in ids.items()})
    g.ZONES = lua.table_from(sorted(set(int(i) for shape in atoms if shape.startswith("eglink:zoneQuests.")
                                        for i in lua_list(atoms[shape].ids))))
    problems = run_consumers(lua) + ways
    read = reads(g)
    asked = {form: sorted(w for w in where) for form, where in g.ASKED.items()}
    out = {}
    for shape in atoms:
        if "[" in shape:
            out[shape] = asked.get(shape, []), "a key of this form"
            continue
        paths = parsed[shape]
        by = sorted(set(w for p in paths for r, where in read.items() if hit(p, r) for w in where))
        out[shape] = by, ", ".join(sorted(paths)) or "nothing"
    counts = {shape: atoms[shape].n for shape in atoms}
    return counts, out, problems


CONSUME = r"""
local C = HarvestChecklist
local Cl, UI = C.Claims, WowCompanionCompendium.BookUI
local problems = {}
local function frames(n)
	for _ = 1, n do TICK(0.1) end
end
Cl.Ids = function(kind) return IDS[kind] or {} end
C.Read()
BOOKPAGE:Show()
for _ = 1, 4000 do
	frames(1)
	if C.BookStore.claimsReady() and C.Ready() then break end
end
if not C.BookStore.claimsReady() then problems[#problems + 1] = "the claims were never folded" end
local book = C.BookStore.catalogue
local SRC, NAV = PROVIDED.itemSource, PROVIDED.nav
-- a thing's page and every page of it a level down (its drops' list, How we know): a door's page reads
-- what the thing's own page only points at
local function drawn(key, seen)
	if seen[key] then return end
	seen[key] = true
	for _, sec in ipairs(C.BookListModel.sectionsOf(key) or {}) do
		for _, row in ipairs(sec.rows or {}) do
			local go = row.dest and row.dest.place
			if go and go.kind == "thing" and C.BookPlaces.LEVEL_SIDE[go.key:match("^(%a+):") or ""] or go and go.kind == "thing" and go.key:match("^questknown:") then
				drawn(go.key, seen)
			end
		end
	end
end
for _, key in ipairs(SHOW) do
	local ok, err = pcall(function()
		drawn(key, {})
		local side, id = key:match("^(%a+):(%d+)$")
		id = tonumber(id)
		local e = side == "npc" and book.npcs[id] or side == "object" and book.objects[id]
		if e then C.BookPlaces.thingRow(e, MAP, true, 500, 500) end
		if SRC and side == "item" then SRC.sources(id) end
		if SRC and side == "npc" then SRC.npc(id) SRC.npcName(id) PROVIDED.compendium.thing("npc", id) end
		if SRC and side == "object" and SRC.object then SRC.object(id) end
		UI.push(C.BookPlaces.thing(key))
		frames(2)
		if side == "item" then drawn(key, {}) end
		while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	end)
	if not ok then problems[#problems + 1] = key .. ": " .. tostring(err) end
end
-- the lists: what there is to do, what is near, the zones and their things, the needs
local P = C.BookPlaces
local places = { P.home(), P.list("todo"), P.list("nearby"), P.list("zones"), P.list("zone", MAP), P.list("zone", "none") }
for _, need in ipairs(C.BookIndex.PICKS) do places[#places + 1] = P.list("pick", need.key) end
-- the zones a data addon's index puts quests on, their lists and their quests' lists
for _, m in ipairs(ZONES or {}) do
	places[#places + 1] = P.list("zone", m)
	places[#places + 1] = P.list("zonequests", m)
end
-- the zones whose own lists the journal holds (their flight points, points of interest, graveyards,
-- dungeon entrances: a zone's list shows them)
for _, field in ipairs({ "taxis", "pois", "graveyards", "entrances" }) do
	for m in C.Checkpoint.Each(C.BookStore.book[field] or {}) do places[#places + 1] = P.list("zone", m) end
end
for _, place in ipairs(places) do
	local ok, err = pcall(function()
		UI.push(place)
		frames(2)
		while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	end)
	if not ok then problems[#problems + 1] = tostring(place.id) .. ": " .. tostring(err) end
end
if NAV then
	for _, need in ipairs({ "repair", "vendor", "trainer", "flight", "innkeeper", "mailbox", "bank", "auction", "stable" }) do
		pcall(NAV.nearest, need)
	end
end
-- a service other players' records name is a service only with a name a page can say (BookTab's
-- SERVICE): a window word the Services list takes and no row shows is data read and never shown
local said = {}
for _, side in ipairs({ "npcs", "objects" }) do
	for _, e in pairs(book[side]) do
		if e.claims then
			for _, w in ipairs(C.Book.Services(e)) do
				if not C.BookFormat.SERVICE[w] and not said[w] then
					said[w] = true
					problems[#problems + 1] = ("other players' window %q is a service no page names (BookTab's SERVICE)"):format(w)
				end
			end
		end
	end
end
return problems
"""


def hit(path, r):
    """whether the read path r reads the parsed path: itself, a path inside it (a list's element's
    field), or a table holding it walked whole (pairs: ".*")"""
    for whole, part in ALIAS.items():
        if r.startswith(whole + "."):
            r = part + r[len(whole):]
    return r == path or r.startswith(path + ".") or (r.endswith(".*") and path.startswith(r[:-1]))


# a Claims answer held inside another (Cl.Npc's drops is Cl.Drops' answer)
ALIAS = {"Npc.drops": "Drops"}


def run_consumers(lua):
    return list(lua.execute(CONSUME).values())


def things(table, id, Cl):
    """the things whose pages show a record of table: "npc:ID", "item:ID"..."""
    out = []
    name = table.split(":")[1]
    if table.startswith("droptables:"):
        out.append(("npc:%s" if name == "mob" else "item:%s") % id)
    elif name in ("npc", "vendor", "trainer", "flight", "creaturePay"):
        out.append("npc:%s" % id)
    elif name in ("object", "quest", "item", "encounter", "instance"):
        out.append("%s:%s" % (name, id))
    elif name in ("also", "questObj", "questText", "turnIn"):
        out.append("quest:%s" % id)
    elif name == "factionRep":
        out.append("faction:%s" % id)
    elif name == "roll":
        m = re.match(r"encounter:(\d+)\|", str(id))
        if m:
            out.append("encounter:%s" % m.group(1))
        rl = Cl.Roll(id)
        for it in lua_list(rl["items"])[:3] if rl else []:
            out.append("item:%s" % it["item"])
    elif name == "route":
        for node in [id]:
            master = Cl.Master(node)
            if master:
                out.append("npc:%s" % master)
    elif name in ("loot", "lootOf"):
        side, n = re.match(r"(\w+):(\d+)", str(id)).groups()
        if side in ("npc", "object", "item"):
            out.append("%s:%s" % (side, n))
        if name == "loot":
            l = Cl.Loot(id)
            for it in lua_list(l["items"])[:3] if l else []:
                out.append("item:%s" % it["item"])
    return out


def allowed():
    """[(glob, word)] from the allow file"""
    out = []
    if not os.path.exists(ALLOW):
        return out
    for line in open(ALLOW, encoding="utf-8"):
        line = line.rstrip("\n")
        if not line.strip() or line.startswith("#"):
            continue
        globs, _, word = line.partition("\t")
        out += [(glob, word.strip()) for glob in globs.split()]
    return out


def main():
    table = "--table" in sys.argv
    problems = []
    lua = luagame.runtime()
    lua.execute("Harvest = {}")
    M = lua.execute(open(os.path.join(HARVEST, "Model.lua"), encoding="utf-8").read())
    shapes, chunks, lives, _ = harvest_shapes(lua, M)
    hread, hproblems = harvest_reads(shapes, chunks, lives)
    problems += ["pages: " + p for p in hproblems]
    counts, cread, cproblems = claims_reads()
    problems += ["pages: " + p for p in cproblems]
    rows = []
    for shape in sorted(hread):
        rows.append((shape, "", ", ".join(hread[shape]), sorted(shapes[shape], key=str)))
    for shape in sorted(cread):
        by, parsed = cread[shape]
        rows.append((shape, counts[shape], ", ".join(by), parsed))
    allow = allowed()
    used = set()
    for shape, n, by, extra in rows:
        words = [(g, w) for g, w in allow if fnmatch.fnmatchcase(shape, g)]
        for g, _ in words:
            used.add(g)
        if table:
            print("\t".join([shape, str(n), by or "NOT READ", extra if not isinstance(extra, list) else
                             "schemas " + ",".join(map(str, extra)), words[0][1] if words else ""]))
        if not by and not words:
            problems.append("%s is read by nothing and not listed in %s (%s)" % (shape, os.path.basename(ALLOW), extra))
        if by and words and words[0][1].startswith("gap"):
            problems.append("%s is read now (%s): its gap in %s is closed, so its line goes" % (shape, by, os.path.basename(ALLOW)))
    for g, w in allow:
        if g not in used:
            problems.append("%s in %s matches no shape the data holds" % (g, os.path.basename(ALLOW)))
    for p in problems:
        print("FAIL", p)
    print("data coverage: %d shapes, %d problems" % (len(rows), len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
