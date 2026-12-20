local C, p = HarvestChecklist, BOOKPAGE
local u, P, nav = WowCompanionCompendium.BookUI, C.BookPlaces, WowCompanionCompendium.BookNav
WC.Companion.window = function() return WINDOW end
WINDOW:SetAttribute('tab', 2) WINDOW.pages = { [2] = p }
function WINDOW:GetAlpha() return 1 end -- the window full, as it is while focused (WindowKeys' fade)
p:Show(); WowCompanionCompendium.BookMode(1)
local function frames(n)
	for _ = 1, n do
		TICK(0.6)
	end
end
SETTLE(0.6, 300)
local returns = 0
WowCompanionCompendium.OpenPlace({key="panel", tab="Chat", trail={"Chat"}, back=function() returns=returns+1 end}, P.home())
assert(nav:Top().place.kind == "home", "linked Compendium Home must be drawable")
frames(1); assert(p.pad.circle); p.pad.circle()
assert(returns == 1, "Circle from linked Home must return to Chat")
local misses, opened = {}, nil
local open = WC.Companion.Open
WC.Companion.Open = function(...) opened = true if open then return open(...) end end
u.push(P.thing("npc:4"))
SETTLE(0.6, 300)
local secure = false
for i = 1, #WowCompanionCompendium.BookList.stops() do
	WowCompanionCompendium.BookList.choose(i)
	frames(1)
	CROSS_TICK()
	local it = WowCompanionCompendium.BookList.padItem()
	local here = "Compendium > npc:4 > " .. tostring(it and (it.name or it.key))
	-- the list as drawn: its rows each their own identity, one of them lit (luagame.rows)
	local lit = 0
	for _, b in pairs(WowCompanionCompendium.BookList.painted()) do if b.isLit then lit = lit + 1 end end
	local bad = ROWS_ONE(WowCompanionCompendium.BookList.items(), here, lit)
	if bad then misses[#misses + 1] = bad end
	local want = "WCWinCross"
	if BOUND.PAD1 ~= want then misses[#misses + 1] = here .. ": cross bound to " .. tostring(BOUND.PAD1) .. ", wanted " .. want end
	local says
	for _, q in ipairs(p.pad.prompts()) do if q[1] == "PAD1" and not q.dim then says = q[2] end end
	if says and BOUND.PAD1 then
		local b = _G[BOUND.PAD1]
		local acted
		opened = nil
		local top = nav:Top()
		CROSS_SCRIPT(b, "PreClick", "LeftButton", true)
		CROSS_SCRIPT(b, "PostClick", "LeftButton", true)
		CROSS_SCRIPT(b, "PreClick", "LeftButton", false)
		if it and it.action and it.action.macro then
			acted = b:GetAttribute("macrotext") == it.action.macro
			secure = secure or acted
		else
			frames(2)
			acted = opened or nav:Top() ~= top
			if nav:Top() ~= top then u.pop() frames(2) end
		end
		CROSS_SCRIPT(b, "PostClick", "LeftButton", false)
		if not acted then misses[#misses + 1] = here .. ": the legend says cross is " .. tostring(says) .. ", and cross did nothing" end
	end
end
if not secure then misses[#misses + 1] = "Compendium > npc:4: no Target and mark pressed" end
return table.concat(misses, "\n")
