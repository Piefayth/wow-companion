LOGIN()
local win
WC.AgentStore.SetConversationHandler(function(slot)
	local prev = WC.AgentStore.ViewSlot()
	WC.AgentStore.SetViewSlot(slot)
	if WC.Panel and WC.Panel.OnConversation then WC.Panel.OnConversation(WC.AgentStore.ViewSlot(), prev) end
end)

-- Two real ToolPage tabs (Errands + Counter) with a door->row-1-macro subplace, plus Compendium
local errandsTool, errandsPage, counterTool, counterPage
SECURE_ACT_COUNT = 0
WC.Window.AddTab("Errands", function(p)
	errandsPage = p
	local macroSub = {
		id = "macro_sub", title = "Target Place",
		items = function()
			return {
				{ key = "m1", kind = "command", name = "Target mob", action = { words = "Target", macro = "/targetexact Scorpid" } },
			}
		end,
	}
	local place = {
		id = "front", title = "Errands",
		items = function()
			return {
				{ key = "read", kind = "thing", name = "Inspect errand",
					action = { words = "Buy", secure = true, fn = function()
						assert(WC.Pressing(), "WCWinPress must run inside WC.Press!")
						SECURE_ACT_COUNT = SECURE_ACT_COUNT + 1
					end },
					menu = { { "Remove errand", function() REMOVED_ERRAND = (REMOVED_ERRAND or 0) + 1 end, hold = 0.8 } } },
				{ key = "door_to_macro", kind = "door", name = "Open target place", dest = { place = macroSub } },
				{ key = "cmd_fight", kind = "command", name = "Cast hearth", action = { words = "Cast", macro = "/use Hearthstone" } },
				{ key = "nonsec_hold", kind = "thing", name = "Clear note",
					action = { words = "Clear", hold = 0.6, fn = function() NONSEC_HOLD_RAN = (NONSEC_HOLD_RAN or 0) + 1 end } },
			}
		end,
	}
	errandsTool = WC.ToolPage(p, place, "Errands", { "INPUT_MODE" }, {})
end, { combat = true })

WC.Window.AddTab("Counter", function(p)
	counterPage = p
	local place = {
		id = "counter", title = "Counter",
		items = function()
			return {
				{ key = "posts", kind = "thing", name = "Your posts", action = { words = "Cancel", secure = true, fn = function() end } },
			}
		end,
	}
	counterTool = WC.ToolPage(p, place, "Counter", { "INPUT_MODE" }, {})
end, { combat = true })

local compMoves = 0
WC.Window.AddTab("Compendium", function(p)
	p.pad = {
		first = function() return p.host.stop end,
		move = function(_, dy) compMoves = compMoves + dy end,
		prompts = function() return {} end,
	}
end, { combat = true })

-- Add a fact row to Settings so we verify bronze pointer visibility on fact rows!
WC.SettingsPage.Add({ kind = "fact", section = "Status", order = 1, key = "test_fact", label = "State",
	value = function() return "connected" end, text = "Current companion status." })

win = WC.Window.Get()
assert(not errandsPage.failed, "Errands tab fill failed: " .. tostring(errandsPage.failed))
assert(not counterPage.failed, "Counter tab fill failed: " .. tostring(counterPage.failed))
win:Show()
local driver = WC.Kept("Background")
local rowsK = WC.Kept("Rows")
local function tickWindowKeys(dt)
	if driver.runner:IsVisible() then driver.runner.scripts.OnUpdate(driver.runner, dt or .05) end
	local n=math.ceil((dt or .05)/.05)
	for i=1,n do WC.Motion.Step((dt or .05)/n) end
end
local function tickRows(dt) rowsK.keys.scripts.OnUpdate(rowsK.keys, dt or 0.1) end
local function tabByName(name)
	for i, tab in ipairs(win.Tabs) do
		if tab.Text:GetText() == name then return i, tab end
	end
end
local chatIdx = tabByName("Chat")
local errIdx = tabByName("Errands")
local cntIdx = tabByName("Counter")
local setIdx = tabByName("Settings")
