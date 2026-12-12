"""The Compendium's map of a creature across reloads (BookMap.lua, BookStore.lua's kept places): the
player, 2026-12-09, after a /reload, on a creature's page: the old layout of the shapes every time, the
stars first, the new shape and the heat map each taking ages with no word that they were coming.

    python -I tools/guard.py tools/test_map_look.py

The planted world (harness_compendium's, other players' records too), the heat map on, four sessions in a
row, each a reload of the one before (its saves carried over: the journal's checkpoint and the places
kept apart; the third's read of a chunk closed since writes a new checkpoint), each opening, once the session's checkpoint is written (as the player opens it a while after a
reload), the page of creature 4 (known by an area, looked at: a shape and a heat map), of creature 7 (it
moves: its shape grows with where it walks) and of creature 8 (it stands at a spot, no shape; other
players' records put it there too: the old look's stars). Every frame of each page:
  - nothing of another look: every inside drawn is a shape of the look picked (BookMap's C.BookMap.WHERE),
    never the areas or the blue tiers, and no star (a pin of a kill or of others' records)
  - what is not drawn yet (the shape; where a mover walks; the heat) the map says it works out (a frame
    after it is asked), its bar never going back
  - its shape and its heat drawn within LIMIT frames of the page's open
and after a reload (every session after the first) each is on the map at once: nothing of its shape (the
shape, where it walks) worked out again, and its shape and heat drawn within RELOADED frames of its place
answering (the frames its layers take to lay). Prints the frames each took. Then every list's map (Nearby's
and To do's previews, each row chosen, in every look) and the panel's (Provide's compendium.map): no pin of a thing
that moves anywhere; and while a mover's walks are worked out the bar moves with their parts (it stood at
three quarters through them) (the player, 2026-12-10: stars on the Nearby preview over a mover's area and heat).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import harness_compendium as book  # noqa: E402

SEED = 20261209
# frames from the page's open to its shape and its heat, on the stand-in's clock (1.5 ms a read of it,
# so a frame's slice is a few steps of a job, its layers laid over several); measured 2026-12-09: a first
# session's at most 294 (creature 7's shape: it has none until where it walks is made), after a reload a
# shape 11 frames after its place answered and a heat map 40 (the frames their layers take to lay here);
# 2026-12-10, creature 7 given a spot apart from where it walks (two pieces to lay): its shape 312 frames in
# a first session, 18 after a reload
LIMIT = 400
RELOADED = {"shape": 22, "heat": 55}
# each page: its key, whether it has a shape, whether it has a heat map
PAGES = (("npc:4", True, True), ("npc:7", True, False), ("npc:8", False, False))

WATCH = r"""
local C = HarvestChecklist
local Store = C.BookStore
local E, laid, UI = C.BookMap.E, C.BookMap.laid, C.BookUI
-- every map view a list draws (Nearby's and To do's previews, each row chosen in turn), in every look: no
-- pin of a thing that moves, in the set's pins or the chosen thing's; and the panel's drawing of a mover's
-- place (Provide's compendium.map) its ground alone. The problems, and how many movers were seen chosen
VIEWS = function()
	local problems, movers = {}, 0
	local function problem(...) problems[#problems + 1] = string.format(...) end
	local function check(where)
		local sub = E.sub
		if not sub then return end
		local moving = {}
		for _, it in ipairs(sub.set or {}) do
			if it.e and it.placed and it.placed.moved then moving[it.e] = true end
		end
		if sub.e and sub.placed and sub.placed.moved then
			moving[sub.e] = true
			movers = movers + 1
		end
		for _, k in ipairs(E.marks or {}) do
			if k.e and moving[k.e] then return problem("%s: a pin of a thing that moves", where) end
		end
	end
	local was = C.BookMap.where
	for w = 1, #C.BookMap.WHERE do
		C.BookMap.where = w
		for i, mode in ipairs(C.BookModes) do
			if mode.set == "nearby" or mode.set == "todo" then
				C.BookMode(i)
				for _ = 1, 3 do TICK(1 / 60, true) end
				for k = 1, #UI.stops do
					HarvestChecklist.BookList.choose(k)
					for _ = 1, 3 do TICK(1 / 60, true) end
					check(("%s %s, look %d, row %d"):format(mode.set, tostring(mode.filter), w, k))
				end
			end
		end
	end
	C.BookMap.where = was
	-- the panel's map of creature 7 (Provide's compendium.map, the same layers as the Compendium's): its
	-- ground, no pin
	local view
	for _ = 1, LIMIT_PANEL do
		view = PROVIDED.compendium.map("npc", 7, MAP)
		if not view.loading then break end
		TICK(1 / 60, true)
	end
	if view.loading then problem("the panel's map of creature 7 still working after %d frames", LIMIT_PANEL)
	elseif #view.areas == 0 then problem("the panel's map: creature 7's ground not drawn")
	elseif #view.marks > 0 then problem("the panel's map: %d pins of a thing that moves", #view.marks) end
	return problems, movers
end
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
			for slot in pairs(reloaded and Store.jobs or {}) do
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
		-- while it works out where it walks, the bar moves with its parts: the share at the stage's first
		-- frame and its last, and the longest it stood still (it stood at three quarters through all of
		-- it, the player, 2026-12-10)
		if working and E.work and E.work.words and E.work.words:find("^" .. C.BookMap.WORKING.walks) then
			local w = out.walks or { from = f, frames = 0, still = 0, run = 0 }
			out.walks = w
			w.frames, w.to = w.frames + 1, f
			if w.last == f then w.run = w.run + 1 else w.run = 0 end
			w.last, w.still = f, math.max(w.still, w.run)
		end
		if shape and not out.shape then out.shape = i end
		if heat and not out.heat then out.heat = i end
		if (out.shape or not hasShape) and (out.heat or not hasHeat) and i > 60 then break end
	end
	out.answered = answered
	local w = out.walks
	if w and w.frames > 1 then
		out.walkFrames, out.walkStill = w.frames, w.still
		if not (w.to > w.from) then problem("%s: the bar stood at %.2f all the %d frames it worked out where it walks", key, w.from, w.frames) end
		if 2 * w.still > w.frames then problem("%s: the bar stood still %d of the %d frames it worked out where it walks", key, w.still, w.frames) end
	end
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
        c.Read(); c.BookStore.wake()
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
        lua.globals().LIMIT_PANEL = LIMIT
        watch = lua.execute(WATCH)
        for key, shape, heat in PAGES:
            out = watch(key, shape, heat, LIMIT, n > 0, lua.table_from(RELOADED))
            print(f"  session {n + 1}, {key}: its place at frame {out.answered}, its shape at {out.shape}, its heat at {out.heat}"
                  + (f"; where it walks worked out over {out.walkFrames} frames, the bar still at most {out.walkStill}" if out.walkFrames else ""),
                  flush=True)
            problems += [f"session {n + 1}: {p}" for p in out.problems.values()]
        bad, movers = lua.eval("VIEWS")()
        print(f"  session {n + 1}: the lists' maps walked, a mover chosen {movers} times", flush=True)
        problems += [f"session {n + 1}: {p}" for p in bad.values()]
        if not movers:
            problems.append(f"session {n + 1}: no list's map chose a thing that moves")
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
