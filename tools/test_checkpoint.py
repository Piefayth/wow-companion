"""The journal's checkpoint (addon/Harvest_Checklist/Checkpoint.lua): what it keeps is a tree (no table
held twice, none a key); a fold restored from it and then fed the chunks closed after its cut is the fold
of the whole journal, table for table; and a checkpoint of another format, install or build is refused
(the journal folded whole).

    python -I tools/guard.py tools/test_checkpoint.py [runs] [seed]

Each run a random journal (harness_compendium's) of at least two chunks: read whole (A); read up to a
cut, the checkpoint written after that read, a live record arriving meanwhile (held, then folded after
it), external queries leaving the personal fold unchanged; then a new session's read of the
whole journal from it (B), and one of the chunks up to the cut (folding none, writing none). The
checkpoints A and B wrote are read back and compared, and every map whose ground the restore brought has
its stamp grown (what was laid from the ground before is laid again). First, trees whose nodes end on every
side of a row's and a page's end, empty tables after it, written and read back whole; an immutable part traversed over many slices and a write that fails (a page that would not pack) said once, the last
checkpoint kept, and the read going on to fold the live records and apply the claims. The client's encoding is
luagame.ENCODING's (CBOR, deflate and Base64, as the client's)."""
import os
import random
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import harness_compendium as book  # noqa: E402

ENCODING = r"""
-- the checkpoint's writer of a whole tree, its tables written in any order
function WRITER(tree)
	local plain, parts = {}, {}
	for k, v in pairs(tree) do
		if type(v) == "table" then parts[#parts + 1] = { k, function() return v end } else plain[k] = v end
	end
	return HarvestChecklist.Checkpoint.Writer(plain, parts)
end
-- a checkpoint's pages read back whole
function READ(saved)
	local r = HarvestChecklist.Checkpoint.Reader(saved, function() end)
	local done, back repeat done, back = r(function() return false end) until done
	return assert(back, HarvestChecklist.LoadLog.checkpointError)
end
-- frames until done() or the limit
function FRAMES_UNTIL(done, limit)
	for i = 1, limit do
		if done() then return i end
		for _, f in ipairs(FRAMES) do if f:IsShown() and f.scripts.OnUpdate then f.scripts.OnUpdate(f, 0.05) end end
	end
	error("not done in " .. limit .. " frames")
end
-- t a tree: no table held twice, no table a key
function TREE(t)
	local seen = {}
	local function walk(x, path)
		if seen[x] then error("a table held twice: " .. seen[x] .. " and " .. path) end
		seen[x] = path
		for k, v in pairs(x) do
			if type(k) == "table" then error("a table as a key in " .. path) end
			if type(v) == "table" then walk(v, path .. "." .. tostring(k)) end
		end
	end
	walk(t, "root")
end
"""

# frames until the read's checkpoint is written, its cut the journal's last chunk
KEPT_WRITTEN = """local c = HarvestChecklist
FRAMES_UNTIL(function() return c.LoadLog.read.kept and c.LoadLog.read.kept.ended end, 200000)
assert(HarvestChecklistDB.checkpoint.cut == HarvestDB.seq)"""

# a and b the same graph: each table of a matched to one of b, both ways, fields equal, table keys bound
# to the matched table
SAME = r"""
return function(a, b)
	local seen, rev, pending = {}, {}, {}
	local function equal(x, y, path)
		if type(x) ~= type(y) then error("type differs at " .. path .. ": " .. type(x) .. " " .. type(y)) end
		if type(x) ~= "table" then
			if x ~= y and not (x ~= x and y ~= y) then error("value differs at " .. path .. ": " .. tostring(x) .. " " .. tostring(y)) end
			return
		end
		if seen[x] then if seen[x] ~= y then error("a shared table lost at " .. path) end return end
		if rev[y] then error("two tables made one at " .. path) end
		seen[x], rev[y] = y, x
		local n, m = 0, 0
		for k, v in pairs(x) do
			n = n + 1
			if type(k) == "table" then pending[#pending + 1] = { k, v, y, path }
			else equal(v, y[k], path .. "." .. tostring(k)) end
		end
		for _ in pairs(y) do m = m + 1 end
		if n ~= m then error("field count differs at " .. path .. ": " .. n .. " " .. m) end
	end
	equal(a, b, "root")
	local i = 1
	while pending[i] do
		local k, v, y, path = unpack(pending[i])
		local yk = seen[k]
		if not yk then error("a table key unbound at " .. path) end
		equal(v, y[yk], path .. "[table]")
		i = i + 1
	end
	return true
end
"""


def world(seed, chunks, checkpoint=None):
    """The world of harness_compendium's seed with this journal, read (from checkpoint, when given)."""
    lua, _ = book.setup(seed, chunks=chunks, claims=True)
    lua.execute(ENCODING)
    lua.globals().SAME = SAME
    if checkpoint is not None:
        lua.globals().HarvestChecklistDB.checkpoint = to_lua(lua, checkpoint)
    lua.execute("HarvestChecklist.Read() FRAMES_UNTIL(HarvestChecklist.Ready, 200000)")
    return lua


def pages_of(t):
    """A checkpoint as plain Python (strings and numbers), to hand to another runtime."""
    return {k: (list(v.values()) if hasattr(v, "values") else v) for k, v in t.items()}


def pages(lua):
    return pages_of(lua.globals().HarvestChecklistDB.checkpoint)


def to_lua(lua, saved):
    return lua.table_from({k: (lua.table_from(v) if isinstance(v, list) else v) for k, v in saved.items()})


# a node of n numbers, then empty tables and a table of one empty table, for each n of SIZES: each tree
# read back the same (the rows after a page's end are written too)
ENDS = r"""
local same = loadstring(SAME)()
for _, n in ipairs(SIZES) do
	local big = { e1 = {}, e2 = {}, e3 = { {} } }
	for i = 1, n do big[i] = i end
	local tree = { big = big, after = {} }
	local w = WRITER(tree)
	local done, out repeat done, out = w(function() return false end) until done
	local r = HarvestChecklist.Checkpoint.Reader(out, function() end)
	local back repeat done, back = r(function() return false end) until done
	assert(back, HarvestChecklist.LoadLog.checkpointError)
	local ok, err = pcall(same, tree, back)
	if not ok then error("a node of " .. n .. " numbers: " .. err, 0) end
end
"""


# The journal owner holds the part through release, with derived answers stored separately.
PACED = r"""
local big = {}
for i = 1, 10000 do big[i] = { n = i } end
local w = WRITER({part = big})
local round, done, out, why = 0
repeat
    done, out, why = w(function() return true end)
    round = round + 1
until done
assert(out, why)
assert(round > 3)
local back = READ(out)
TREE(back)
assert(loadstring(SAME)()(back, {part=big}))
"""


# a write whose pages will not pack: said once, the last checkpoint kept, every part released, and the
# read going on (the live record held while it wrote folded, the claims applied)
FAILED = r"""
local c = HarvestChecklist
local problems = {}
WC.Problem = function(text) problems[#problems + 1] = text end
c.Game.Pack = function() return nil end
local last = { format = -1, pages = {}, nodes = 0 }
HarvestChecklistDB.checkpoint = last
c.Read()
HARVEST_ON({ kind = "session", time = NOW, start = "reload", character = "c1", schema = 7 }, true)
FRAMES_UNTIL(function() return c.LoadLog.read.ended end, 200000)
assert(#problems == 1, #problems .. " problems: " .. table.concat(problems, " / "))
assert(problems[1]:find("would not pack"), problems[1])
assert(c.LoadLog.read.kept.error and not c.LoadLog.read.kept.ended)
assert(HarvestChecklistDB.checkpoint == last, "the last checkpoint replaced")
assert(c.Ready(), "publication lost after a failed write")
FRAMES_UNTIL(function() return c.BookIndex.claimsDone end, 200000)
"""


def stamps(seed):
    """The planted journal (it walks), its checkpoint restored by a read that folds nothing after it: every
    map the restore brought ground to has its stamp grown, though no record walked it then."""
    probe, _ = book.setup(seed, plant=True)
    db = probe.globals().HarvestDB
    chunks = [db.chunks[i] for i in range(1, db.seq + 1)]
    first = world(seed, chunks)
    first.execute(KEPT_WRITTEN)
    again = world(seed, chunks, pages(first))
    assert again.eval("HarvestChecklist.LoadLog.read.restored") == len(chunks)
    maps = again.execute("""local c, n = HarvestChecklist, 0
        for map, cells in pairs(c.Stores().clear) do
            if next(cells) then
                n = n + 1
                assert(c.ClearStamp(map) > 0, "map " .. map .. "'s ground restored, its stamp not grown")
            end
        end
        return n""")
    assert maps > 0, "the planted journal restored no map's ground"
    print(f"  the planted journal restored: {maps} maps' ground, each map's stamp grown", flush=True)


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 6
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    print(f"test_checkpoint: {runs} runs, seed {seed}", flush=True)
    # node sizes near every multiple of the writer's row up to past two pages
    source = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "addon", "Harvest_Checklist",
                               "Checkpoint.lua"), encoding="utf-8").read()
    page, split = (int(re.search(r"(?m)^local %s = (\d+)" % name, source).group(1)) for name in ("PAGE", "SPLIT"))
    sizes = sorted({n for m in range(split, 2 * page + 2 * split, split) for n in range(m - 8, m + 9)})
    ends, _ = book.setup(seed)
    ends.execute(ENCODING)
    ends.globals().SAME, ends.globals().SIZES = SAME, ends.table_from(sizes)
    ends.execute(ENDS)
    print(f"  nodes of {len(sizes)} sizes about every {split} fields, empty tables after: read back whole", flush=True)
    ends.execute(PACED)
    ends.execute("""
        local c=HarvestChecklist
        local place={movers={},areas={{shape={fill={},outline={}}}}}
        local original=c.Game.Pack
        c.Game.Pack=function(v)
            assert(not v.movers and not v.areas[1].shape.fill)
            error("packing unavailable")
        end
        local ok,why=pcall(c.BookStore.checkpoint.pack,place)
        c.Game.Pack=original
        assert(not ok and tostring(why):find("packing unavailable"))
        assert(place.movers and place.areas[1].shape.fill and place.areas[1].shape.outline)
    """)
    print("  a held part traversed over many slices", flush=True)
    rnd = random.Random(seed)
    done, failed = 0, False
    while done < runs:
        s = rnd.randrange(1 << 30)
        probe, _ = book.setup(s)
        db = probe.globals().HarvestDB
        chunks = [db.chunks[i] for i in range(1, db.seq + 1)]
        if len(chunks) < 2:
            continue
        cut = rnd.randint(1, len(chunks) - 1)
        whole = world(s, chunks)
        whole.execute(KEPT_WRITTEN)
        # the checkpoint: the read of the chunks up to the cut writes it
        first = world(s, chunks[:cut])
        first.execute("""local c = HarvestChecklist
            HARVEST_ON({ kind = "session", time = NOW, start = "reload", character = "c1", schema = 7 }, true)
            FRAMES_UNTIL(function() return c.LoadLog.read.kept.ended end, 200000)
            assert(HarvestChecklistDB.checkpoint.cut == HarvestDB.seq)""")
        saved = pages(first)
        # a read that folds no chunk past it writes none
        again = world(s, chunks[:cut], saved)
        assert again.eval("HarvestChecklist.LoadLog.read.restored") == cut and again.eval("HarvestChecklist.LoadLog.read.kept") is None
        if not failed:
            broken, _ = book.setup(s, chunks=chunks, claims=True)
            broken.execute(ENCODING)
            broken.execute(FAILED)
            failed = True
            print(f"  seed {s}: a write that failed said once, the last checkpoint kept, the read gone on", flush=True)
        later = world(s, chunks, saved)
        restored = later.eval("HarvestChecklist.LoadLog.read.restored")
        assert restored == cut, f"seed {s}: {restored} chunks restored of the cut's {cut}"
        later.execute(KEPT_WRITTEN)
        # compared in one runtime: the checkpoint A wrote and the one B wrote (each the fold at its cut,
        # the book written before any claim was applied over it), read back in B's, a tree each, the same
        later.globals().ALL = to_lua(later, pages(whole))
        later.execute("""local same = loadstring(SAME)()
            local a, b = READ(ALL), READ(HarvestChecklistDB.checkpoint)
            TREE(a)
            assert(not a.solved and not b.solved)  -- mutable answers are independent of the fold
            same(a, b)
            local c = HarvestChecklist
            local store = c.BookStore
            same(b.book, store.book)
            same(b.places, c.Facts())
            for _, kind in ipairs({"npc", "object"}) do
                for _, id in ipairs(c.Claims.Ids(kind)) do
                    local e = store.entry(kind, id)
                    assert(store.entryOf(kind .. ":" .. id) == e)
                    if e then
                        c.BookIndex.answersOf(e)
                        for map in pairs(e.maps) do store.placeOf(e, map) end
                    end
                end
            end
            FRAMES_UNTIL(function() return c.BookIndex.claimsDone end, 200000)
            assert(next(store.catalogue.npcs))
            store.sliceEnd = math.huge
            store.solve()
            for npc, e in pairs(store.catalogue.npcs) do
                for map in pairs(e.maps) do
                    local m = c.Map(map)
                    if m then c.Places.Occupancy(c.Facts(), map, m, npc) end
                end
            end
            same(b.book, store.book)
            same(b.places, c.Facts())
            for _, set in ipairs({ b.book.npcs, b.book.objects }) do
                for id, e in pairs(set) do assert(e.claims == nil and not e.unseen, "a claim in the book written: " .. id) end
            end""")
        if done == 0:
            damaged = dict(saved, pages=[*saved["pages"][:-1], "invalid page"])
            for bad in (damaged, dict(saved, checksum=saved["checksum"] + 1)):
                cold = world(s, chunks, bad)
                assert cold.eval("HarvestChecklist.LoadLog.read.restored") is None
                cold.execute(KEPT_WRITTEN)
                cold.globals().EXPECTED = to_lua(cold, pages(whole))
                cold.execute("assert(loadstring(SAME)()(READ(EXPECTED), READ(HarvestChecklistDB.checkpoint)))")
        # refused: another format, install or build
        for change in ("format", "install", "build"):
            other = dict(saved)
            other[change] = (other[change] + 1) if change == "format" else "other"
            refused = world(s, chunks, other)
            assert refused.eval("HarvestChecklist.LoadLog.read.restored") is None, f"a checkpoint of another {change} restored"
        done += 1
        print(f"  seed {s}: {len(chunks)} chunks, cut {cut}: the restored fold is the whole read's; other format, install, build refused", flush=True)
    stamps(seed)
    print("test_checkpoint: ok")


if __name__ == "__main__":
    main()
