local legend = false
for owner in pairs(WC.Kept("Engine").listeners.COMBAT_CHANGED) do
	legend = legend or owner.name == "WindowLegend"
end
assert(legend, "WindowLegend must hear COMBAT_CHANGED")
local function agree(tag)
	assert(win.currentTab == nil and win.selectedTab == nil and win.activePage == nil, tag .. ": cached tab")
	assert(win:GetAttribute("combatIdx") == nil and win:GetAttribute("onChat") == nil, tag .. ": second secure index")
	local id = win:GetAttribute("tab")
	assert(win:GetAttribute("panelTab") == "Chat", tag .. ": Chat target")
	for _, tab in ipairs(win.Tabs) do
		local name = tab.Text:GetText()
		local page = win.pages[name]
		assert(page:IsShown() == (name == id), tag .. ": page " .. name)
		assert(page.host.head:IsVisible() == (name == id), tag .. ": header " .. name)
		assert(tab.plaque:IsShown() == (name ~= id), tag .. ": tab " .. name)
	end
end
START_FOCUS(win)
win.SelectTab("Chat")
ENTER_COMBAT()
for _, menu in ipairs({ true, false }) do
	win.Tabs[errIdx]:Click("LeftButton", false)
	assert(win:GetAttribute("tab") == "Errands")
	agree("clicked Errands")
	if menu then assert(PRESS_KEY("PAD4", true)) end
	assert(WC.Drawer.Open() == menu)
	assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
	assert(win:GetAttribute("tab") == "Counter" and not WC.Drawer.Open() and not win:GetAttribute("menuOpen"))
	agree("R1 after click")
	win.Tabs[chatIdx]:Click("LeftButton", false)
	assert(win:GetAttribute("tab") == "Chat")
	agree("clicked Chat")
end
assert(PRESS_KEY("PAD4", true) and WC.Drawer.Open() and win:GetAttribute("menuOpen"))
win.Tabs[chatIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Chat" and WC.Drawer.Open() and win:GetAttribute("menuOpen"))
win.Tabs[setIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Chat" and WC.Drawer.Open() and win:GetAttribute("menuOpen"))
win.Tabs[cntIdx]:Click("LeftButton", false)
assert(win:GetAttribute("tab") == "Counter" and not WC.Drawer.Open() and not win:GetAttribute("menuOpen"))
agree("clicked out of Chat's drawer")
assert(WC.Pages.ShowTab("Chat"))
assert(WC.Pages.ShowTab("Errands"))
assert(win:GetAttribute("tab") == "Counter", "the link must wait for combat to end")
agree("link in combat")
LEAVE_COMBAT()
assert(win:GetAttribute("tab") == "Errands")
agree("deferred link")
win.SelectTab("Errands")
agree("out of a fight")
ENTER_COMBAT()
agree("a fight entered on Errands")
assert(PRESS_KEY("PAD4", true) and WC.Drawer.Open(), "triangle opens Errands' menu in a fight")
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
assert(win:GetAttribute("tab") == "Counter" and not WC.Drawer.Open(), "R1 must close the Errands menu and select Counter")
agree("R1 with a menu open")
LEAVE_COMBAT()
assert(win:GetAttribute("tab") == "Counter")
agree("Counter after combat")
ENTER_COMBAT()
for _, key in ipairs({ "PADRSHOULDER", "PADRSHOULDER", "PADLSHOULDER" }) do
	assert(PRESS_KEY(key, true) and PRESS_KEY(key, false))
	agree(key)
end
local before = win:GetAttribute("tab")
win.SelectTab("Counter")
assert(before ~= "Counter" and win:GetAttribute("tab") == before)
agree("code in combat")
LEAVE_COMBAT()
assert(win:GetAttribute("tab") == "Counter")
agree("the fight's end")
-- the combat driver moves off Settings even after lockdown
win.SelectTab("Settings")
ENTER_COMBAT_LATE(true)
assert(win:GetAttribute("tab") == "Chat")
agree("a late fight from Settings")
assert(PRESS_KEY("PADRSHOULDER", true))
LEAVE_COMBAT()
assert(WC.Pages.ShowTab("Settings"))
assert(PRESS_KEY("PADRSHOULDER", false))
assert(win:GetAttribute("tab") == "Settings", "a combat release must not undo a later Settings selection")
-- Walk each input from every available page, including while a link is queued.
-- The expected strip comes from the fixture, independently of the secure attributes.
local free = { "Chat", "Errands", "Counter", "Compendium", "Settings" }
local fight = { "Chat", "Errands", "Counter", "Compendium" }
local function errandsLink()
	for _, entry in ipairs(WC.Panel.RowMenu({ dest = WC.Row.To("errands") })) do
		if entry[1] == "Open in Errands" then
			assert(not entry.off())
			return entry[2]()
		end
	end
	error("missing panel link to Errands")
end
win.SelectTab("Chat")
WC.Link.Dispatch({kind="panel", slot="", rev=4, page=4, job=0, writer=0, body={ title = "Tab test", sections = { { kind = "list", entries = { { text = "Open" } } } } }}, "Mail.state", "panel")
local panel = assert(WowCompanionPanel)
local function expect(name, input)
	assert(win:GetAttribute("tab") == name, input .. " expected " .. name .. ", got " .. tostring(win:GetAttribute("tab")))
	agree(input)
	assert(win:GetAttribute("panelWant") and panel:IsShown() == (name == "Chat"), input .. ": panel on " .. name)
	assert(GamepadMode.FrameControlsManager.focusedFrame == win and win.FrameGlow:IsShown(), input .. ": focus")
end
local function click(name)
	local i = tabByName(name)
	win.Tabs[i]:Click("LeftButton", false)
end
for _, strip in ipairs({ free, fight }) do
	local locked = strip == fight
	for i, from in ipairs(strip) do
		assert(WC.Pages.ShowTab(from))
		if locked then ENTER_COMBAT() end
		expect(from, "entry")
		for _, to in ipairs(free) do
			local allowed = not locked or to ~= "Settings"
			assert(WC.Pages.ShowTab(to) == allowed)
			expect(locked and from or to, "ShowTab")
			assert(WC.Pages.ShowTab(from))
			expect(from, "ShowTab")
			click(to)
			expect(allowed and to or from, "click")
			click(from)
			expect(from, "return")
		end
		for _,dir in ipairs({-1,1}) do
			local key = dir == 1 and "PADRSHOULDER" or "PADLSHOULDER"
			assert(PRESS_KEY(key,true))
			expect(from, "press")
			assert(PRESS_KEY(key,false))
			expect(strip[(i-1+dir)%#strip+1], "release")
			click(from)
			expect(from, "click after shoulder")
			assert(PRESS_KEY(key,true))
			local nextName = strip[i%#strip+1]
			click(nextName)
			assert(PRESS_KEY(key,false))
			expect(nextName,"click during shoulder")
			click(from)
		end
		click("Chat")
		errandsLink()
		expect(locked and "Chat" or "Errands", "panel link")
		if locked then
			click("Counter")
			expect("Counter","click before regen")
			LEAVE_COMBAT()
			expect("Errands","deferred link")
		end
	end
end
for _,key in ipairs({"PADLSHOULDER","PADRSHOULDER"}) do
	assert(PRESS_KEY(key,true))
	ENTER_COMBAT_LATE(true)
	click("Chat")
	assert(PRESS_KEY(key,false))
	expect("Chat","free press released in combat")
	assert(PRESS_KEY(key,true))
	assert(WC.Pages.ShowTab("Counter"))
	LEAVE_COMBAT()
	expect("Counter","queued during press")
	click("Settings")
	assert(PRESS_KEY(key,false))
	expect("Settings","combat press released after click")
end
-- Registration may shift the index of both the current and requested tabs.
ENTER_COMBAT()
WC.Window.AddTab("Before Chat", function() end, { first = true })
assert(WC.Pages.ShowTab("Counter"))
LEAVE_COMBAT()
chatIdx = tabByName("Chat")
expect("Counter","insertion before deferred ShowTab")
ENTER_COMBAT()
click("Chat")
expect("Chat","reindexed panel")
assert(PRESS_KEY("PADLSHOULDER",true) and PRESS_KEY("PADLSHOULDER",false))
expect("Compendium","skip unavailable tabs on wrap")
LEAVE_COMBAT()
-- Showing WCBindCapture directly (without BIND_CAPTURE) still pauses WindowKeys out of combat.
assert(WC.Tap.SetKey == nil and WC.Tap.SetWindow == nil, "Tap.lua must stay untouched (Finding 21 is out of scope)")
click("Chat")
local beforeCap = win:GetAttribute("tab")
_G.WCBindCapture:Show()
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
assert(win:GetAttribute("tab") == beforeCap, "direct WCBindCapture:Show() must block shoulder switching")
_G.WCBindCapture:Hide()
-- Activating (WC.InCombat() true, InCombatLockdown() false): Settings switches off at once,
-- and both tab clicks and L1/R1 keep working across combat tabs.
click("Settings")
expect("Settings", "before Activating")
FIRE("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Activating)
assert(WC.InCombat() and not InCombatLockdown(), "Activating must set WC.InCombat before lockdown")
expect("Chat", "Activating switches off Settings")
click("Errands")
expect("Errands", "click during Activating")
click("Settings")
expect("Errands", "unavailable click during Activating")
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
expect("Counter", "R1 during Activating")
click("Compendium")
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
expect("Chat", "R1 skips Settings during Activating")
assert(PRESS_KEY("PADLSHOULDER", true) and PRESS_KEY("PADLSHOULDER", false))
expect("Compendium", "L1 skips Settings during Activating")
ENTER_COMBAT_LATE(true)
assert(PRESS_KEY("PADRSHOULDER", true) and PRESS_KEY("PADRSHOULDER", false))
expect("Chat", "R1 continues cleanly into lockdown")
LEAVE_COMBAT()
-- A layout that does not change the tab must not touch any tab header.
do
	local touches, saved = 0, {}
	for _, p in pairs(win.pages) do
		local h = p.host.head
		saved[h] = { h.SetShown, h.Show, h.Hide }
		h.SetShown = function(self, ...) touches = touches + 1 return saved[h][1](self, ...) end
		h.Show = function(self, ...) touches = touches + 1 return saved[h][2](self, ...) end
		h.Hide = function(self, ...) touches = touches + 1 return saved[h][3](self, ...) end
	end
	win.placeRoom()
	WC.Window.LayoutRoom(win)
	for h, fns in pairs(saved) do
		h.SetShown, h.Show, h.Hide = fns[1], fns[2], fns[3]
	end
	assert(touches == 0, "non-tab-change layout touched tab headers " .. touches .. " times")
end
-- Adding a tab before the current tab keeps the current tab's own identity,
-- leaves an open drawer and any active hold untouched, and renders once.
do
	click("Errands")
	assert(PRESS_KEY("PAD4", true) and WC.Drawer.Open(), "open Errands drawer before AddTab")
	local beforeTab = win:GetAttribute("tab")
	local renders, cancels = 0, 0
	local origDress, origCancel = WC.FocusArt.Dress, WC.Drawer.CancelHold
	WC.FocusArt.Dress = function(...) renders = renders + 1 return origDress(...) end
	WC.Drawer.CancelHold = function(...) cancels = cancels + 1 return origCancel(...) end
	WC.Window.AddTab("EarlierTab", function() end, { first = true, combat = true })
	WC.FocusArt.Dress, WC.Drawer.CancelHold = origDress, origCancel
	assert(win:GetAttribute("tab") == beforeTab, "adding a tab must not shift the current tab identifier")
	assert(WC.Drawer.Open(), "adding a tab must not close an open drawer")
	assert(cancels == 0, "adding a tab must not cancel a hold (" .. cancels .. ")")
	assert(renders == 1, "adding a tab must render once, got " .. renders)
	WC.Drawer.Close()
end
return "ok"
