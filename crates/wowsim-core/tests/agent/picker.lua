local win = WC.Window.Get()
local badge, meters = win.modelBadge, win.usageMeters
local settings = {
	catalog = {
		{ cli="one", label="First", models={{id="",short="Default",efforts={"low","high"}},
		  {id="bright",short="Bright",efforts={"low","high"}}} },
		{ cli="two", label="Second", models={{id="green",short="Green",efforts={"","low"}},
		  {id="blue",short="Blue",efforts={"","low"}}}, preferred="" },
	},
	agents = {
		{ slot="main", mode="player", cli="one", label="First", model="bright", full="bright", short="Bright", effort="high", rank=2, icon="Sun" },
		{ slot="l1", mode="dev", cli="two", label="Second", model="custom-id", full="custom-id", short="custom-id", effort="", efforts={"","low"}, rank=0, icon="Leaf" },
	},
}
WC.Link.Settings = function() return settings end
WC.Strip.Post = function(cmd) table.insert(STRIP_CMDS, cmd) end
local tip = GameTooltip
function tip:SetOwner(b, anchor) self.owner, self.anchor = b, anchor end
function tip:IsOwned(b) return self.owner == b end
function tip:SetText(s) self.lines = {s} end
function tip:AddLine(s) table.insert(self.lines, s) end
win:Show()
START_FOCUS(win)
WC.Send("COMPANION_STATUS", { settings = settings })
assert(IGNORED_FRAMES[badge] and not FOCUSABLE_FRAMES[badge] and not badge.mouse)
assert(badge:IsVisible() and badge.children[1].texture == [[Interface\Icons\Sun]])
local function pad(key)
	assert(PRESS_KEY(key, true) and PRESS_KEY(key, false), key)
end
local menu = WCConvMenu
local drawer = WC.Kept("Window/Drawer")
local function checkDrawer(from, dir)
	local page = drawer.page
	assert(drawer.motion:IsActive() and drawer.clip.clips)
	assert(page:GetAlpha() >= .65 and page:GetAlpha() < 1)
	assert(menu:GetHeight()==from and drawer.height:Target()~=from)
	assert(menu.rows[1]:GetParent()==page and menu.hits[1]:GetParent()==page)
	for i=1,18 do
		WC.Motion.Step(1/120)
		local u = i/18
		local expected = from+(drawer.height:Target()-from)*u*u*(3-2*u)
		assert(math.abs(menu:GetHeight()-expected)<1e-6, "submenu height diverged from curve")
		local _, _, _, ox = page:GetPoint(page:GetNumPoints())
		local x = ox + 6
		assert(math.abs(x-dir*10*(1-u)^3)<1e-6, "submenu nudge diverged from curve")
	end
	assert(not drawer.motion:IsActive() and not drawer.clip.clips and page:GetAlpha()==1)
	return menu:GetHeight()
end
local function row(name)
	for i, entry in ipairs(menu.list) do if entry[1]:find(name, 1, true) then return i end end
	error("missing menu entry " .. name)
end
pad("PAD4")
-- Model lives inside Conversation submenu (not on Chat More front page)
for _, entry in ipairs(menu.list) do
	assert(not entry[1]:find("Model ·", 1, true), "Model must live inside Conversation submenu, not Chat More front page")
end
local convAt = row("Conversation")
assert(menu.list[convAt].sub == true and menu.subs[convAt]:IsShown())
for _ = 1, #menu.list do if menu.sel == convAt then break end pad("PADDDOWN") end
assert(menu.sel == convAt)
pad("PAD1")
WC.Motion.Step(1)
local at = row("Model · Bright (High)")
assert(menu.list[at].sub == true and menu.subs[at]:IsShown(), "expanding rows must show submenu indicator")
for _ = 1, #menu.list do if menu.sel == at then break end pad("PADDDOWN") end
assert(menu.sel == at)
local convH = menu:GetHeight()
pad("PAD1")
local modelH = checkDrawer(convH, 1)
assert(menu.sel == row("Bright") and menu.list[menu.sel][1]:find("checkmark") and menu.list[menu.sel].sub == true)
-- Step 2: drill into Bright's efforts, verify High is marked, Circle returns cleanly to Step 1, then Conversation, then More
pad("PAD1")
assert(menu.list[row("High")][1]:find("checkmark") and menu.list[row("Low")])
WC.Motion.Step(.03)
local interrupted = menu:GetHeight()
pad("PAD2")
assert(menu:GetHeight()==interrupted and drawer.height:Target()==modelH)
assert(menu:IsShown() and menu.sel == row("Bright") and #STRIP_CMDS == 0)
pad("PAD2")
assert(menu:IsShown() and menu.sel == at and #STRIP_CMDS == 0)
pad("PAD1")
pad("PADDDOWN")
pad("PAD1")
assert(menu:IsShown() and menu.sel == row("Auto") and #STRIP_CMDS == 0)
pad("PAD1")
assert(not menu:IsShown() and STRIP_CMDS[1].kind == "set" and STRIP_CMDS[1].field == "agent_cli_main" and STRIP_CMDS[1].value == "two green -")
for _, width in ipairs({980, 760, 560, 320}) do
	win:SetWidth(width)
	meters:Paint(1, 2, 3, nil, nil, nil, nil, nil, settings.agents[1])
	TRIGGER(win,"OnSizeChanged",width,win:GetHeight())
	local foot = win.jobsLegend.foot
	local edge = width + foot.points[1][4] - foot:GetWidth()
	assert(meters.points[1][4] + meters:GetWidth() + 4 <= edge, "legend overlap at " .. width)
	assert(badge:GetHeight() <= 32 and badge:GetWidth() + 3 * 80 == meters:GetWidth())
end
assert(WC.MousePreview(true))
assert(badge.mouse)
badge.scripts.OnEnter(badge)
assert(tip.owner == badge and tip.anchor == "ANCHOR_TOPRIGHT")
assert(table.concat(tip.lines, "/") == "First · bright/Effort: High/Click to change model")
WowCompanion_SetConversation("l1")
assert(badge.children[1].texture == [[Interface\Icons\Leaf]])
assert(table.concat(tip.lines, "/") == "Second · custom-id/Effort: Auto/Click to change model")
badge:Click()
assert(menu:IsShown() and menu.list[menu.sel][1]:find("custom%-id"))
menu.hits[row("Green")]:Click()
menu.hits[row("Low")]:Click()
assert(STRIP_CMDS[2].kind == "set" and STRIP_CMDS[2].field == "agent_cli_l1" and STRIP_CMDS[2].value == "two green low")
WowCompanion_SetConversation("")
WC.ConvMenu.More()
menu.hits[row("Conversation")]:Click()
WC.Motion.Step(1)
convH = menu:GetHeight()
menu.hits[row("Model ·")]:Click()
modelH = checkDrawer(convH, 1)
menu.hits[1]:Click("RightButton")
checkDrawer(modelH, -1)
assert(menu:IsShown() and row("Model ·") and #STRIP_CMDS == 2)
menu.hits[row("Model ·")]:Click()
menu.hits[row("First · Bright")]:Click()
menu.hits[row("Low")]:Click()
assert(STRIP_CMDS[3].kind == "set" and STRIP_CMDS[3].field == "agent_cli_main" and STRIP_CMDS[3].value == "one bright low")
assert(badge.agent.effort == "high", "unconfirmed edit changed the badge")
settings.agents[1] = { slot="main", mode="player", cli="one", label="First", model="bright", full="bright",
	short="Bright", effort="low", rank=1, icon="Sun" }
WC.Send("COMPANION_STATUS", { settings=settings })
assert(badge.agent.effort == "low" and not badge.children[4]:IsShown())
WC.ConvMenu.More()
menu.hits[row("Conversation")]:Click()
assert(row("Model · Bright (Low)"))
WC.ConvMenu.Close()
WowCompanion_SetConversation("l1")
WC.ConvMenu.More()
menu.hits[row("Conversation")]:Click()
menu.hits[row("Model · custom-id (Auto)")]:Click()
assert(menu:IsShown() and menu.list[menu.sel][1]:find("custom%-id"))
menu.hits[row("First · Bright")]:Click()
menu.hits[row("High")]:Click()
assert(STRIP_CMDS[4].kind == "set" and STRIP_CMDS[4].field == "agent_cli_l1" and STRIP_CMDS[4].value == "one bright high" and WowCompanion_ViewSlot() == "l1")
WowCompanion_SetConversation("")
WC.ConvMenu.More()
menu.hits[row("Conversation")]:Click()
menu.hits[row("Mode · Player")]:Click()
menu.hits[row("Live")]:Click()
assert(STRIP_CMDS[5].field == "mode_main" and STRIP_CMDS[5].value == "live")
win.SelectTab("Settings")
assert(not badge:IsVisible(), "the Chat badge must stay off Settings")
for _, entry in ipairs(WC.Kept("SettingsPage").rows) do
	assert(entry.row.section ~= "Models" and not entry.row.key:match("^agent_model_"))
end
assert(#WC.Pages.Resolve("settings:Models").items == 0)
return "ok"
