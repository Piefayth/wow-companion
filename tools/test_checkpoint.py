"""The journal's checkpoint (addon/Harvest_Checklist/Checkpoint.lua): what it keeps is a tree (no table
held twice, none a key); a fold restored from it and then fed the chunks closed after its cut is the fold
of the whole journal, table for table; and a checkpoint of another format, install or build is refused
(the journal folded whole).

    python -I tools/test_checkpoint.py [runs] [seed]

Each run a random journal (harness_compendium's) of at least two chunks: read whole (A); read up to a
cut, the checkpoint written as that read ends, a live record arriving meanwhile (held, then folded after
it) and no claim applied while it is written; then a new session's read of the whole journal from it
(B), and one of the chunks up to the cut (folding none, writing none). A and B are compared. First,
trees whose nodes end on every side of a row's and a page's end, empty tables after it, written and read
back whole. The client's encoding stands in as Lua literals (harness_compendium's GAME,
luagame.ENCODING)."""
import os
import random
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401
import harness_compendium as book  # noqa: E402

ENCODING = r"""
-- frames until done() or the limit
function FRAMES_UNTIL(done, limit)
	for i = 1, limit do
		if done() then return i end
		for _, f in ipairs(FRAMES) do if f:IsShown() and f.scripts.OnUpdate then f.scripts.OnUpdate(f, 0.05) end end
	end
	error("not done in " .. limit .. " frames")
end
-- what the fold keeps, as the checkpoint keeps it (Checklist.lua's)
function KEPT()
	local c = HarvestChecklist
	local s = c.Stores()
	return { places = { facts = c.Places.Kept(c.Facts()), serial = c.Places.Serial() }, book = c.BookStores().book,
		whole = s.whole, visited = s.visited, points = s.points, lifted = s.lifted, clear = s.clear }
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
    lua, _ = book.setup(seed, chunks=chunks)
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
	local w = HarvestChecklist.Checkpoint.Writer(tree)
	local done, out repeat done, out = w(function() return false end) until done
	local r = HarvestChecklist.Checkpoint.Reader(out, function() end)
	local back repeat done, back = r(function() return false end) until done
	assert(back, HarvestChecklist.LoadLog.checkpointError)
	local ok, err = pcall(same, tree, back)
	if not ok then error("a node of " .. n .. " numbers: " .. err, 0) end
end
"""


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
    rnd = random.Random(seed)
    done = 0
    while done < runs:
        s = rnd.randrange(1 << 30)
        probe, _ = book.setup(s)
        db = probe.globals().HarvestDB
        chunks = [db.chunks[i] for i in range(1, db.seq + 1)]
        if len(chunks) < 2:
            continue
        cut = rnd.randint(1, len(chunks) - 1)
        whole = world(s, chunks)
        whole.execute("TREE(KEPT())")
        # the checkpoint: the read of the chunks up to the cut writes it as it ends
        first = world(s, chunks[:cut])
        first.execute("""local c = HarvestChecklist
            HARVEST_ON({ kind = "session", time = NOW, start = "reload", character = "c1", schema = 7 }, true)
            FRAMES_UNTIL(function() return c.LoadLog.read.kept.ended end, 200000)
            assert(not c.Keeping() and HarvestChecklistDB.checkpoint.cut == HarvestDB.seq)""")
        saved = pages(first)
        # a read that folds no chunk past it writes none
        again = world(s, chunks[:cut], saved)
        assert again.eval("HarvestChecklist.LoadLog.read.restored") == cut and again.eval("HarvestChecklist.LoadLog.read.kept") is None
        later = world(s, chunks, saved)
        restored = later.eval("HarvestChecklist.LoadLog.read.restored")
        assert restored == cut, f"seed {s}: {restored} chunks restored of the cut's {cut}"
        # compared in one runtime: A's kept tree written whole by the checkpoint's own writer, read back
        # in B's, and the two matched there
        whole.execute("""local w = HarvestChecklist.Checkpoint.Writer(KEPT())
            local done, out repeat done, out = w(function() return false end) until done
            ALL = out""")
        later.globals().ALL = to_lua(later, pages_of(whole.eval("ALL")))
        later.execute("""local r = HarvestChecklist.Checkpoint.Reader(ALL, function() end)
            local done, a repeat done, a = r(function() return false end) until done
            assert(a, HarvestChecklist.LoadLog.checkpointError)
            local same = loadstring(SAME)()
            same(a, KEPT())""")
        # refused: another format, install or build
        for change in ("format", "install", "build"):
            other = dict(saved)
            other[change] = (other[change] + 1) if change == "format" else "other"
            refused = world(s, chunks, other)
            assert refused.eval("HarvestChecklist.LoadLog.read.restored") is None, f"a checkpoint of another {change} restored"
        done += 1
        print(f"  seed {s}: {len(chunks)} chunks, cut {cut}: the restored fold is the whole read's; other format, install, build refused", flush=True)
    print("test_checkpoint: ok")


if __name__ == "__main__":
    main()
