local out = {}
-- Blizzard's AddOns entry opens the settings window, and a second press leaves it open
OPENED = 0
WC.ShowPanel = function() OPENED = OPENED + 1 end
WC.PanelShown = function() return OPENED > 0 end
WC.HidePanel = function() OPENED = -1 end
WC.Style.NoPortrait = function() end
WC.Style.Stone = function() end
WC.SettingsPage.Toggle(true)
WC.SettingsPage.Toggle(true)
out.addons_entry = OPENED
-- the minimap button and the drawer's entry
local button = _G.WowCompanionMinimapButton
button.scripts.OnClick(button, "LeftButton")
WowCompanion_OnCompartmentClick()
out.taps = TAPS
out.clicks = table.concat(button.clicks or {}, ",")
-- Talk feedback's choices, with a controller and without
local feedback
for _, r in ipairs(ROWS) do if r.label == "Talk feedback" then feedback = r end end
PAD = nil
out.no_pad = table.concat(feedback.options(), ",")
PAD = {}
out.pad = table.concat(feedback.options(), ",")
-- the talk button set to a mouse's sixth button: named as Key Bindings names it
local talk
for _, r in ipairs(ROWS) do if r.label == "Talk button" then talk = r end end
talk.onClick()
local firstStart = COMMANDS[#COMMANDS]
talk.onClick()
talk.onClick()
assert(firstStart.capture ~= COMMANDS[#COMMANDS].capture, "restarting the same row must give the capture a new identity")
for _, fn in ipairs(BUS.COMPANION_ANSWER or {}) do fn({ binding = "5.2" }) end
local capture = _G.WCBindCapture
capture.scripts.OnMouseDown(capture, "Button6")
out.bound = COMMANDS[#COMMANDS]
talk.onClick()
for _, fn in ipairs(BUS.COMPANION_ANSWER or {}) do fn({ binding = "5.3" }) end
capture.scripts.OnMouseDown(capture, "MiddleButton")
out.middle = COMMANDS[#COMMANDS]
-- a command the companion never reads (it is not running; the strip gives it up): the row says so,
-- never "Applying..." or "Waiting..." for ever (2026-12-09)
feedback.set("rumble")
local applying = feedback.text()
if DONES[#DONES] then DONES[#DONES](false) end
out.unread_value = applying:find("Applying", 1, true) and feedback.text() or ("never applying: " .. applying)
local l1
for _, r in ipairs(ROWS) do if type(r.label) == "function" and r.label() == "Two conversation" then l1 = r end end
l1.onClick()
local waiting = l1.button()
if DONES[#DONES] then DONES[#DONES](false) end
out.unread_bind = waiting .. " then " .. l1.button() .. ": " .. l1.text()
local config = {}
WC.Link.Settings = function() return config end
local count = 0
for _, row in ipairs(ROWS) do
	if row.section == "Live addon edits" then
		count = count + 1
		local slot = WC.Conversations.list[count]
		local key = "dev_load_" .. WC.Conversations.Wire(slot)
		config[key] = "off"
		assert(row.key == key and row.label() == WC.Conversations.Label(slot))
		assert(row.get() == "off" and table.concat(row.options(), ",") == "off,on")
		row.set("on")
		local m=COMMANDS[#COMMANDS]
		assert(m.kind=="set" and m.field==key and m.value=="on")
		config[key] = "on"
		for _, fn in ipairs(BUS.COMPANION_STATUS) do fn({ settings = config }) end
		assert(row.get() == "on" and not row.text():find("Applying"))
	end
end
assert(count == #WC.Conversations.list)
return out
