"""The Compendium's map of a creature across reloads (BookMap.lua, BookFind.lua's kept places): the
player, 2026-12-09, after a /reload, on a creature's page: the old layout of the shapes every time, the
stars first, the new shape and the heat map each taking ages with no word that they were coming.

    python -I tools/test_map_look.py

The planted world (harness_compendium's, other players' records too), the heat map on, four sessions in a
row, each a reload of the one before (its saves carried over: the journal's checkpoint and the places
kept apart; the third's read of a chunk closed since writes a new checkpoint), each opening, once the session's checkpoint is written (as the player opens it a while after a
reload), the page of creature 4 (known by an area, looked at: a shape and a heat map), of creature 7 (it
moves: its shape grows with where it walks) and of creature 8 (it stands at a spot, no shape; other
players' records put it there too: the old look's stars). Every frame of each page:
  - nothing of another look: every inside drawn is a shape of the look picked (BookMap's UI.WHERE),
    never the areas or the blue tiers, and no star (a pin of a kill or of others' records)
  - what is not drawn yet (the shape; where a mover walks; the heat) the map says it works out (a frame
    after it is asked), its bar never going back
  - its shape and its heat drawn within LIMIT frames of the page's open
and after a reload (every session after the first) each is on the map at once: nothing of its shape (the
shape, where it walks) worked out again, and its shape and heat drawn within RELOADED frames of its place
answering (the frames its layers take to lay). Prints the frames each took.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401
import harness_compendium as book  # noqa: E402

SEED = 20261209
# frames from the page's open to its shape and its heat, on the stand-in's clock (1.5 ms a read of it,
# so a frame's slice is a few steps of a job, its layers laid over several); measured 2026-12-09: a first
# session's at most 294 (creature 7's shape: it has none until where it walks is made), after a reload a
# shape 11 frames after its place answered and a heat map 40 (the frames their layers take to lay here)
LIMIT = 400
RELOADED = {"shape": 15, "heat": 55}
# each page: its key, whether it has a shape, whether it has a heat map
PAGES = (("npc:4", True, True), ("npc:7", True, False), ("npc:8", False, False))

WATCH = r"""
local C = HarvestChecklist
local bs = C.BookState
local E, laid, UI = bs.E, C.BookShapes, bs.UI
-- the page of key opened (the heat map on), frames until what it should draw is drawn or limit: the
-- frames each took, and the problems
return function(key, hasShape, hasHeat, limit, reloaded, within)
	local out = { problems = {} }
	local function problem(...) out.problems[#out.problems + 1] = string.format(...) end
	UI.heat = true
	C.BookUI.push(C.BookPlaces.thing(key))
	local ones = setmetatable({}, { __mode = "k" })
	local answered, silent
	for i = 1, limit do
		TICK(1 / 60, true)
		if E.one then ones[E.one.shape] = true end
		local shape, heat, other = false, false, false
		for _, l in ipairs(laid.pool) do
			if l.on and l.kind == "fill" then
				if ones[l.key] then shape = true else other = true end
			elseif l.on and l.kind == "heat" then heat = true end
		end
		if other then problem("%s, frame %d: another look's inside drawn (areas or tiers), not the shape", key, i) end
		for _, k in ipairs(E.marks or {}) do
			if k.other and E.sub and k.e == E.sub.e then problem("%s, frame %d: a star drawn (a kill or others' record)", key, i) break end
		end
		if E.sub and E.sub.placed and not answered then
			answered = i
			-- the place restored as the last session left it: its shape and where it walks kept with it, and
			-- its heat map's view (laid from it at once, made again behind it from the occupancy)
			for slot in pairs(reloaded and bs.jobs or {}) do
				if slot:find("^extent:") or slot:find("^tiers:") then problem("%s after a reload: %s worked out again", key, slot) end
			end
			if reloaded and hasHeat and type(E.sub.placed.heat) ~= "table" then problem("%s after a reload: its heat map not kept with its place", key) end
		end
		-- (the bar is drawn by the page's tick, before the frame's background asks the next job)
		-- what it should draw and has not yet, once its place answered: said on the map (a frame after: the
		-- bar is drawn by the page's tick, before the frame's background asks the next job)
		local working = UI.working and UI.working:IsShown() and not UI.working.ending
		local part = answered and (hasShape and not shape and "shape" or hasHeat and not heat and "heat") or nil
		if part and not working and silent then problem("%s, frame %d: its %s not drawn and the map says nothing", key, i, part) end
		silent = part and not working
		local f = E.work and E.work.shown
		if f and out.was and f < out.was then problem("%s, frame %d: the bar went back from %.2f to %.2f", key, i, out.was, f) end
		out.was = f
		if shape and not out.shape then out.shape = i end
		if heat and not out.heat then out.heat = i end
		if (out.shape or not hasShape) and (out.heat or not hasHeat) and i > 60 then break end
	end
	out.answered = answered
	if hasShape and not out.shape then problem("%s: no shape drawn in %d frames", key, limit) end
	if hasHeat and not out.heat then problem("%s: no heat drawn in %d frames", key, limit) end
	if reloaded and answered then
		if out.shape and out.shape > answered + within.shape then problem("%s after a reload: its shape drawn %d frames after its place answered", key, out.shape - answered) end
		if out.heat and out.heat > answered + within.heat then problem("%s after a reload: its heat drawn %d frames after its place answered", key, out.heat - answered) end
	end
	C.BookUI.pop()
	TICK(1 / 60, true)
	return out
end
"""


def to_py(v):
    """A saved table as plain Python (strings, numbers, booleans, tables of them), for the next session."""
    if hasattr(v, "items"):
        return {k: to_py(x) for k, x in v.items()}
    return v


def to_lua(lua, v):
    if isinstance(v, dict):
        return lua.table_from({k: to_lua(lua, x) for k, x in v.items()})
    return v


def session(saved, closed):
    """A session of the planted world, read from the last one's saves (none: the first), the journal
    holding closed chunks more than the planted one (each a session begun: a reload closes one, and the
    read that folds it writes a new checkpoint)."""
    lua, _ = book.setup(SEED, plant=True, claims=True, closed=closed)
    if saved is not None:
        lua.globals().HarvestChecklistDB = to_lua(lua, saved)
    lua.execute("""local c = HarvestChecklist
        c.Read(); c.BookWork()
        BOOKPAGE.shown = true; BOOKPAGE.scripts.OnShow(BOOKPAGE)
        for _ = 1, 200000 do
            if c.Ready() and not (c.LoadLog.read.kept and not c.LoadLog.read.kept.ended) then break end
            TICK(1 / 60, true)
        end""")
    return lua


def main():
    print(f"test_map_look: seed {SEED}", flush=True)
    problems, saved = [], None
    # each session's closed chunks: the second a reload that writes no checkpoint (none closed since), the
    # third one that writes one (holding what the second restored, the places kept apart dropped), the
    # fourth restoring that
    for n, closed in enumerate((0, 0, 1, 1)):
        lua = session(saved, closed)
        watch = lua.execute(WATCH)
        for key, shape, heat in PAGES:
            out = watch(key, shape, heat, LIMIT, n > 0, lua.table_from(RELOADED))
            print(f"  session {n + 1}, {key}: its place at frame {out.answered}, its shape at {out.shape}, its heat at {out.heat}",
                  flush=True)
            problems += [f"session {n + 1}: {p}" for p in out.problems.values()]
        saved = to_py(lua.globals().HarvestChecklistDB)
        kept = len((saved.get("later") or {}).get("places") or {})
        print(f"  session {n + 1}: the checkpoint {'written' if lua.eval('HarvestChecklist.LoadLog.read.kept') else 'not written'}, "
              f"{kept} places kept apart", flush=True)
    for p in problems[:40]:
        print("  FAIL " + p)
    if problems:
        print(f"test_map_look: {len(problems)} problems")
        sys.exit(1)
    print("test_map_look: ok")


if __name__ == "__main__":
    main()
