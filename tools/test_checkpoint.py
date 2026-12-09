"""The journal's checkpoint (addon/Harvest_Checklist/Checkpoint.lua): a fold restored from it and then
fed the chunks closed after its cut is the fold of the whole journal, table for table, every shared
table still shared and every table key bound to the same table; and a checkpoint of another format,
install or build is refused (the journal folded whole).

    python -I tools/test_checkpoint.py [runs] [seed]

Each run a random journal (harness_compendium's) of at least two chunks: read whole (A); read up to a
cut, the checkpoint written as that session ends (Harvest.OnEnd); then a new session's read of the whole
journal from it (B). A and B are compared. Claims planted before the checkpoint is written are left out
of it. The client's encoding stands in as Lua literals (load_all.py's)."""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401
import harness_compendium as book  # noqa: E402

ENCODING = r"""
Enum.CompressionMethod = { Deflate = 0 }
local function literal(v, out)
	local t = type(v)
	if t == "table" then
		out[#out + 1] = "{"
		for k, x in pairs(v) do out[#out + 1] = "[" literal(k, out) out[#out + 1] = "]=" literal(x, out) out[#out + 1] = "," end
		out[#out + 1] = "}"
	elseif t == "string" then out[#out + 1] = ("%q"):format(v)
	elseif t == "number" then out[#out + 1] = v ~= v and "0/0" or v == math.huge and "1/0" or v == -math.huge and "-1/0" or ("%.17g"):format(v)
	else out[#out + 1] = tostring(v) end
end
local function same(s) return s end
C_EncodingUtil = {
	SerializeCBOR = function(v) local out = { "return " } literal(v, out) return table.concat(out) end,
	DeserializeCBOR = function(s) return assert(loadstring(s))() end,
	CompressString = same, DecompressString = same, EncodeBase64 = same, DecodeBase64 = same,
}
-- frames until done() or the limit
function FRAMES_UNTIL(done, limit)
	for i = 1, limit do
		if done() then return i end
		for _, f in ipairs(FRAMES) do if f:IsShown() and f.scripts.OnUpdate then f.scripts.OnUpdate(f, 0.05) end end
	end
	error("not done in " .. limit .. " frames")
end
-- what the fold keeps, as the checkpoint keeps it (Checklist.lua's keeper)
function KEPT()
	collectgarbage("collect")
	local c = HarvestChecklist
	local s, p = c.Stores(), c.KeptPlaces()
	return { facts = p.facts, events = p.events, serial = p.serial, book = c.BookStores().book,
		whole = s.whole, visited = s.visited, points = s.points, lifted = s.lifted, clear = s.clear }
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


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 6
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    print(f"test_checkpoint: {runs} runs, seed {seed}", flush=True)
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
        # the checkpoint: the read of the chunks up to the cut, written as that session ends
        first = world(s, chunks[:cut])
        # other players' claims, never kept: an entry only they know, and claims on an entry of ours
        first.execute("""local B, b = HarvestChecklist.Book, HarvestChecklist.BookStores().book
            B.Claim(b, "npc", 990001, { points = { [MAP] = { { x = 1, y = 1 } } } })
            for id, e in pairs(b.npcs) do if not e.unseen then B.Claim(b, "npc", id, {}) break end end""")
        first.execute("""HARVEST_END()
            local kept = HarvestChecklistDB.checkpoint
            assert(kept.cut == HarvestDB.seq)
            HARVEST_END() -- a session that closed no chunk keeps the checkpoint it has
            assert(HarvestChecklistDB.checkpoint == kept)""")
        saved = pages(first)
        later = world(s, chunks, saved)
        restored = later.eval("HarvestChecklist.LoadLog.read.restored")
        assert restored == cut, f"seed {s}: {restored} chunks restored of the cut's {cut}"
        # compared in one runtime: A's kept graph written whole by the checkpoint's own writer, read back
        # in B's, and the two graphs matched there
        whole.execute("ALL = HarvestChecklist.Checkpoint.Encode(KEPT(), {})")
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
