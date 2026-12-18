DEVCHECK_BUS, DEVCHECK_HEARD, DEVCHECK_FILLED = 0, false, false
local m = WC.Module("dev-load check")
m:On("DEVCHECK", function() DEVCHECK_BUS = DEVCHECK_BUS + 1 end)
if WC.Link then
	WC.Link.Handle("devcheck", function() DEVCHECK_HEARD = true end)
	WC.Link.Slash("devcheck", function() DEVCHECK_HEARD = true end)
end
if WC.Companion and WC.Companion.AddTab then
	WC.Companion.AddTab("dev-load check", function() DEVCHECK_FILLED = true end)
	WC.Companion.Opens("devcheck", function() end)
end
local function sorted(t) table.sort(t) return table.concat(t, " ") end
-- the Companion window (what it draws is asked tab by tab), and whether f is in it
function WINDOW() return WC.Companion and WC.Companion.built and WC.Companion.built() end
-- f and every frame it is in shown (the frames' own flags, whatever a stand-in's IsVisible answers)
function SHOWN(f)
	while f do
		if not rawget(f, "shown") then return false end
		f = rawget(f, "parent")
	end
	return true
end
function INSIDE(f, w)
	while w and f do
		if f == w then return true end
		f = rawget(f, "parent")
	end
	return false
end
-- a short fingerprint of a long text
function DEVCHECK_HASH(text)
	local a, b = 0, 0
	for i = 1, #text do
		a = (a + text:byte(i)) % 65521
		b = (b + a) % 65521
	end
	return ("%04x%04x"):format(b, a)
end
function DEVCHECK_SIG()
	local s = {}
	DEVCHECK_BUS = 0
	WC.Send("DEVCHECK")
	s[#s + 1] = "bus " .. DEVCHECK_BUS
	local mods = {}
	for _, e in ipairs(WC.List()) do mods[#mods + 1] = e.name .. (e.enabled and "+" or "-") end
	s[#s + 1] = "modules " .. sorted(mods)
	local caps = {}
	for _, c in ipairs(WC.Capabilities() or {}) do caps[#caps + 1] = c.name .. "=" .. table.concat(c.using, ",") end
	s[#s + 1] = "capabilities " .. sorted(caps)
	if WC.Link then
		DEVCHECK_HEARD = false
		WC.Link.Dispatch({ kind = "devcheck" }, "Mail.write", "devcheck")
		local run = DEVCHECK_HEARD
		DEVCHECK_HEARD = false
		SlashCmdList.WOWCOMPANION("devcheck")
		s[#s + 1] = "link " .. tostring(run) .. " slash " .. tostring(DEVCHECK_HEARD)
	end
	local w = WC.Companion and WC.Companion.built and WC.Companion.built()
	if WC.Companion and WC.Companion.AddTab then
		s[#s + 1] = "window " .. tostring(w)
		local names = {}
		for _, t in ipairs(w and w.Tabs or {}) do names[#names + 1] = t.Text and t.Text:GetText() or "?" end
		s[#s + 1] = "tabs " .. table.concat(names, " ")
		-- each tab chosen, and what the window then draws: every shown frame, text and texture in it
		local chosen = {}
		local open = w and w:IsShown()
		if w then w:Show() end
		for i, name in ipairs(names) do
			-- (a tab's draw the stand-in cannot answer fails the same way every time: said, not stopped)
			local ok, shown = pcall(WC.Companion.ShowTab, name)
			chosen[#chosen + 1] = not ok and "E" or (shown and w:GetAttribute("tab") == name) and "y" or "N"
			local drawn = {}
			local function walk(f)
				if not rawget(f, "shown") then return end
				drawn[#drawn + 1] = ("%s %s %s %s %dx%d"):format(f.kind, tostring(rawget(f, "_text") or ""), tostring(rawget(f, "texture") or ""),
					tostring(rawget(f, "atlas") or ""), math.floor(tonumber(rawget(f, "w")) or 0), math.floor(tonumber(rawget(f, "h")) or 0))
				for _, c in ipairs(rawget(f, "children") or {}) do walk(c) end
			end
			walk(w)
			table.sort(drawn)
			s[#s + 1] = ("drawn on %s: %d parts, %s"):format(name, #drawn, DEVCHECK_HASH(table.concat(drawn, "\n")))
		end
		if w and not open then w:Hide() end
		s[#s + 1] = "ShowTab " .. table.concat(chosen)
		DEVCHECK_FILLED = false
		WC.Companion.AddTab("dev-load check", function() DEVCHECK_FILLED = true end)
		s[#s + 1] = "AddTab " .. tostring(DEVCHECK_FILLED and #(w and w.Tabs or {}) == #names)
		s[#s + 1] = "Opens " .. tostring(WC.Companion.CanOpen("devcheck"))
	end
	do
		local drawn, w = {}, WINDOW()
		for _, f in ipairs(FRAMES) do
			if f.kind ~= "Font" and #(rawget(f, "points") or {}) > 0 and SHOWN(f) and not INSIDE(f, w) then
				drawn[#drawn + 1] = ("%s %s %s %s"):format(f.kind, tostring(rawget(f, "_text") or ""), tostring(rawget(f, "texture") or ""),
					tostring(rawget(f, "atlas") or ""))
			end
		end
		table.sort(drawn)
		s[#s + 1] = ("drawn outside the window: %d parts, %s"):format(#drawn, DEVCHECK_HASH(table.concat(drawn, "\n")))
	end
	if WC.Export and WC.Export.Sections then s[#s + 1] = "export " .. #WC.Export.Sections() end
	if WC.SettingsPage and WC.SettingsPage.Count then s[#s + 1] = "settings rows " .. WC.SettingsPage.Count() end
	-- Drawing the tabs can start listeners, including the item name timer on first use.
	local n = 0
	for _, list in pairs(EVENTS) do for _, f in ipairs(list) do if f.scripts.OnEvent then n = n + 1 end end end
	s[#s + 1] = "events " .. n
	n = 0
	for _, f in ipairs(UPDATERS) do if f.scripts.OnUpdate and SHOWN(f) then n = n + 1 end end
	s[#s + 1] = "updates " .. n
	s[#s + 1] = "hooks " .. #HOOKS .. " " .. HOOKED
	return s
end
