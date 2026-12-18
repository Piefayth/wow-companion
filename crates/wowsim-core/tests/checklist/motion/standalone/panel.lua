assert(WC.AgentStore == nil, "AgentStore must not exist without WowCompanion_Agent")
assert(WC.Sandbox == nil, "Sandbox must not exist without WowCompanion_Agent")
assert(WC.Companion == nil, "WC.Companion must not exist without WowCompanion_Agent")
assert(WC.Panel and WC.PanelBuild, "WowCompanion_Panels API missing")
assert(type(WowCompanionPanelsDB) == "table", "WowCompanionPanelsDB must initialize on ADDON_LOADED")

local issues = {}
WC.Module("StandalonePanelIssues"):On("PANEL_ISSUE", function(msg) issues[#issues + 1] = msg end)

local win = assert(WC.Window.Show(), "Window.Show failed")
assert(win:IsShown())

local ok, out = WC.Link.Dispatch({ kind = "panel", slot = "", rev = 1, page = 1, job = 0, writer = 0, body = {
    title = "Standalone Panel",
    lead = "Rendered with zero WowCompanion_Agent",
    sections = {
        { kind = "facts", label = "Metrics", rows = {
            { label = "Status", kind = "text", value = "Independent" },
            { label = "Count", kind = "count", n = 7 },
        } },
    },
}}, "Mail.state", "panel")
assert(ok and out == "panel", "Unexpected result: " .. tostring(out))
assert(WC.Panel.IsOpen(""), "Panel must be open on default slot")
assert(WC.Panel.Title("") == "Standalone Panel")
assert(WowCompanionPanelsDB.panels and WowCompanionPanelsDB.panels[""] and WowCompanionPanelsDB.panels[""].open == true)

local visible, right, inset = WC.Panel.Layout(win, true)
assert(visible == true, "WC.Panel.Layout must show panel")
assert(right and right >= 120, "WC.Panel.Layout must return right width")
assert(inset and inset < 0, "WC.Panel.Layout must return negative chat inset")
assert(_G.WowCompanionPanel and _G.WowCompanionPanel:IsShown(), "WowCompanionPanel root must be shown")
assert(WC.Kept("Panels/Panel").built and WC.Kept("Panels/Panel").built.title == "Standalone Panel")

WC.Panel.OnConversation("alt", "")
assert(not WC.Panel.IsOpen(), "Alt slot must start closed")
WC.Panel.OnConversation("", "alt")
assert(WC.Panel.IsOpen() and WC.Panel.Title() == "Standalone Panel")

WC.Panel.Issues({ "bad section" })
assert(#issues == 1 and issues[1] == "bad section", "PANEL_ISSUE must emit without Sandbox")
