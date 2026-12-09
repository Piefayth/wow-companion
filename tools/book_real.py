"""The Compendium's words held to the real journal, on this PC only (the developers'; never run by
the agents, never committed data): the PC's copies of Harvest's closed chunks
(%LOCALAPPDATA%\\wow-companion\\harvest\\<install>\\<n>.txt, src/harvest.rs) folded through the real
Records.lua and Book.lua, as the game folds them. Prints counts only, and fails on a fact the
Compendium would say wrongly of them (the critique's third round, 2026-12-04: a generator's
invented records hid gaps that could never fire; only the real journal shows what Harvest writes).

    python -I tools/book_real.py          (needs `pip install lupa`)

Each list: its entries, how many have a gap, the most on one map. Then the checks:
  - a giver with no quest list read is a gap (its row: "quests not read" when nothing was handed in
    there either), never "0 quests"
  - a trainer is one whose lessons were read (Harvest writes no trainer dialog), and a list read
    with a filter on, or with a lesson hidden, is a gap
  - every creature listed falls under its reaction's section, or "not read"; none killed is said
    never to have been a foe (the sections are the reaction last read)
  - (the fifth round) a giver whose reward window is on record has its quests read, whichever
    line wrote the window
"""
import glob
import os
import sys

from lupa import lua51
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")


def main():
    files = sorted(glob.glob(os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "harvest", "*", "*.txt")),
                   key=lambda p: (os.path.dirname(p), int(os.path.splitext(os.path.basename(p))[0])))
    if not files:
        print("no journal copies on this PC")
        return 0
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("Harvest = {}")
    lua.globals().Harvest.Model = lua.execute(open(os.path.join(ROOT, "addon", "Harvest", "Model.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(ROOT, "addon", "Harvest_Checklist", "Sources.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(ROOT, "addon", "Harvest_Checklist", "Records.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(ROOT, "addon", "Harvest_Checklist", "Book.lua"), encoding="utf-8").read())
    fold = lua.eval(r"""
function(texts)
	local B, R = HarvestChecklist.Book, HarvestChecklist.Records
	local b = B.Facts()
	local who = "?"
	-- each giver's quests by character as its last whole list (gossip or greeting, nothing hidden)
	-- showed them, and the offers seen after it: an offer no later whole list showed lapses (the
	-- critique's sixth round: 13 of 64 offers outlived a later whole list)
	local whole, after = {}, {}
	for _, text in ipairs(texts) do
		R.Read(text, function(rec, time)
			if rec.kind == "session" then who = rec.character or "?" end
			if rec.kind == "offer" and rec.id and rec.rows then
				local key = rec.src .. ":" .. rec.id .. ":" .. who
				if (rec.window == "gossip" or rec.window == "greeting") and not rec.hid then
					local shows = {}
					for _, row in ipairs(rec.rows) do shows[row.quest] = true end
					whole[key], after[key] = shows, {}
				elseif whole[key] then
					for _, row in ipairs(rec.rows) do after[key][row.quest] = true end
				end
			end
			B.Add(b, rec, time, who)
		end)
	end
	local out, bad = {}, {}
	local function say(...) out[#out + 1] = string.format(...) end
	local function wrong(...) bad[#bad + 1] = string.format(...) end
	local function gapped(e, key)
		for _, g in ipairs(B.Gaps(e)) do if g.key == key then return true end end
		return false
	end
	-- the entries Nearby's filter key holds (B.Holds)
	local function list(key)
		local l = {}
		for _, t in ipairs({ b.npcs, b.objects }) do
			for _, e in pairs(t) do if B.Holds(e, key) then l[#l + 1] = e end end
		end
		return l
	end
	for _, k in ipairs(B.KINDS) do
		local l = list(k.key)
		local per, gaps, most = {}, 0, 0
		for _, e in ipairs(l) do
			for map in pairs(e.maps) do
				per[map] = (per[map] or 0) + 1
				most = math.max(most, per[map])
			end
			if #B.Gaps(e) > 0 then gaps = gaps + 1 end
		end
		say("%-9s %4d entries, %4d with a gap, at most %d on one map", k.key, #l, gaps, most)
	end
	local unread, filtered, sections = 0, 0, {}
	local handedUnread, unknownFilter = 0, 0
	for _, e in ipairs(list("giver")) do
		if not e.read then
			unread = unread + 1
			if not gapped(e, "quests") then wrong("giver %s: no quest list read, and no gap", tostring(e.npc or e.object)) end
			if next(e.handins) then handedUnread = handedUnread + 1 end
		end
	end
	-- a reward window read is a read of the giver, whichever line wrote it (the fifth round)
	if handedUnread > 0 then wrong("%d givers with a reward window on record still marked unread", handedUnread) end
	for _, e in ipairs(list("trainer")) do
		if not e.trainer and not (e.gossip and e.gossip.trainer) then wrong("trainer %d listed with no lessons read nor a gossip option to them", e.npc) end
		if e.trainer and not e.trainer.whole then
			filtered = filtered + 1
			if e.trainer.filtered == nil and not e.trainer.hid then unknownFilter = unknownFilter + 1 end
			if not gapped(e, "teaches") then wrong("trainer %d: lessons read with a filter on, and no gap", e.npc) end
		end
	end
	local killedUnread = 0
	for _, e in ipairs(list("creature")) do
		local s = B.Standing(e) or "unread"
		sections[s] = (sections[s] or 0) + 1
		if e.kills > 0 and s == "unread" then killedUnread = killedUnread + 1 end
	end
	say("givers with no quest list read (each a gap): %d", unread)
	say("trainers read with a filter on or a lesson hidden (each a gap): %d; of those, read before schema 5 (filters not known): %d",
		filtered, unknownFilter)
	say("creatures by the reaction last read: hostile %d, neutral %d, friendly %d, not read %d (of those, killed: %d)",
		sections.hostile or 0, sections.neutral or 0, sections.friendly or 0, sections.unread or 0, killedUnread)
	local lessons, ranked = 0, 0
	for _, e in pairs(b.npcs) do
		if e.trainer then
			for _, w in ipairs(e.trainer.rows) do
				lessons = lessons + 1
				if (w.rank and w.rank > 0) or (w.level and w.level > 0) then ranked = ranked + 1 end
			end
		end
	end
	say("lessons: %d, with a rank or level to show: %d", lessons, ranked)
	-- To do's items the journal alone decides (quests to hand in and take need the live log, a spot
	-- the places solved): every listed entry's gaps and first kills, by section
	local todo = {}
	for _, e in ipairs(list("all")) do
		for _, t in ipairs(B.Todo(e, nil, nil, nil)) do todo[t.key] = (todo[t.key] or 0) + 1 end
		if e.npc and e.kills > 0 then
			for _, t in ipairs(B.Todo(e, nil, nil, nil)) do
				if t.key == "kill" then wrong("creature %d killed %d times, and a first kill to do", e.npc, e.kills) end
			end
		end
	end
	say("to do (from the journal alone): to visit %d, never killed %d", todo.visit or 0, todo.kill or 0)
	local standing, lapsed = 0, 0
	for _, t in pairs({ npc = b.npcs, object = b.objects }) do
		for id, e in pairs(t) do
			for q, by in pairs(e.offers) do
				for character, state in pairs(by) do
					if state == "offer" then
						standing = standing + 1
						local key = (e.npc and "npc:" or "object:") .. id .. ":" .. character
						if whole[key] and not whole[key][q] and not after[key][q] then
							lapsed = lapsed + 1
							wrong("quest %d still offered at %s, which a later whole list lacked", q, key)
						end
					end
				end
			end
		end
	end
	say("offers standing: %d; standing though a later whole list lacked them: %d", standing, lapsed)
	return out, bad
end
""")
    texts = [open(p, encoding="utf-8").read() for p in files]
    out, bad = fold(lua.table_from({i + 1: t for i, t in enumerate(texts)}))
    print("%d chunks" % len(files))
    for line in out.values():
        print(line)
    for line in bad.values():
        print("FAIL", line)
    return 1 if len(bad) else 0


if __name__ == "__main__":
    sys.exit(main())
