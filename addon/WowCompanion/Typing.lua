-- Typing into a tool page's row (WC.ToolPage): one box for every line of every tab that is typed into
-- (the Counter tab's search words, a Sell page's price and quantity; the mailbox's To, Subject and
-- Body), laid in place over the row (UIParent's, never a child of the protected window: Simple
-- Controller: Keyboard refuses a box inside a protected frame, and names this one safe). The press
-- focuses it, nothing more: the player types with what types into a focused box (the keyboard addon's
-- own key, or the keys). It lets go of the focus at Enter, Escape, the row pressed again, the keyboard
-- addon closing on it (a focused box keeps the pad's buttons), or its row leaving the screen (the window
-- closed, another tab or place, the row scrolled or redrawn as another, a fight's hide: it stood alone
-- over the world when the window closed, 2026-12-05).
--   WC.ToolType(tool, key, text, change, cell, done, most, tab) lays it over the row whose key that is,
--     holding text; change(text) at each letter, the page drawn again; cell(row) -> a money field's cell
--     lays it over that cell instead (the coin being typed); done() as it lets go; most the letters it
--     takes (60 unless said: a mail's body takes Blizzard's 500); tab(dir): Tab (Shift+Tab: -1) lets
--     go and moves on (a money field's next coin, as Blizzard's money input). Over a row that is an area (its
--     `area`, Style.AreaBox) the box is the area's: several lines, Enter a new line, scrolling within
--     its height (a new line from a keyboard alone: the controller keyboard's Done lets go); it lets go
--     at Escape, the row pressed again or the keyboard addon closing on it.
--   WC.CanType() whether anything can type now: the keys with the mouse, the keyboard addon with the
--     pad; never in a fight.
-- The line's box is the shared field box (Style.FieldBox: no art of its own, in place of the row's word;
-- InputBoxTemplate's border sat inside the field over its hint, "[earch", 2026-12-05); an area's,
-- Style.AreaBox.
local typing -- { tool, key, change, done, tab, row, box } while a box is over a row
local line = WC.Style.FieldBox("WowCompanionToolBox")
local area = WC.Style.AreaBox("WowCompanionToolArea")
line.Open, line.Shut = line.Show, line.Hide
local function letGo()
	local t = typing
	if not (t and t.box:IsShown()) then return end
	typing = nil
	t.box:ClearFocus()
	t.box:Shut()
	if t.done then t.done() end
	t.tool:Later()
end
local function current(t)
	return t.row:IsVisible() and t.row.entry and t.row.entry.key == t.key
		and t.place == t.tool:Top() and t.subject == t.tool.formSubject
		and (not t.cell or t.cell:IsVisible())
end
for _, box in ipairs({ line, area }) do
	box:SetScript("OnTextChanged", function(self)
		if not (self:IsShown() and typing and typing.box == self) then return end
		if not current(typing) then return letGo() end
		typing.change((self:GetText() or ""):match("^%s*(.-)%s*$"))
		typing.tool:Later()
	end)
	box:SetScript("OnEscapePressed", function(self) if typing and typing.box == self then letGo() end end)
	box:HookScript("OnEditFocusLost", function(self) if typing and typing.box == self then letGo() end end)
	-- the box lives while its row does
	box:SetScript("OnUpdate", function(self)
		if not (typing and typing.box == self) then return end
		if not current(typing) then letGo() end
	end)
	box:RegisterEvent("PLAYER_REGEN_DISABLED")
	box:SetScript("OnEvent", function() letGo() end)
end
-- Enter lets the line go; in an area it is a new line. Tab moves on where the line says where to
line:SetScript("OnEnterPressed", letGo)
line:SetScript("OnTabPressed", function(self)
	local t = typing
	if not (t and t.box == self and t.tab) then return end
	local tab = t.tab
	letGo()
	tab(IsShiftKeyDown() and -1 or 1)
end)
if SimpleControllerKeyboard and SimpleControllerKeyboard.OnClosed then
	SimpleControllerKeyboard.OnClosed(function(served) if typing and served == typing.box then letGo() end end)
end
function WC.CanType() return not InCombatLockdown() and (WC.Mouse() or SimpleControllerKeyboard ~= nil) end
function WC.ToolType(tool, key, text, change, cell, done, most, tab)
	if not WC.CanType() then return end
	local row = tool:FieldRow(key)
	if not row then return end
	local over = cell and cell(row)
	if typing then
		local same = typing.tool == tool and typing.place == tool:Top() and typing.key == key and typing.cell == over and current(typing)
		letGo()
		if same then return end
	end
	local box = row.isArea and area or line
	typing = { tool = tool, place = tool:Top(), subject = tool.formSubject, key = key, change = change, done = done, tab = tab, row = row, box = box, cell = over }
	-- at the page's own scale, over it
	local page = tool.page.scroll
	local holder = box.scroll or box
	holder:SetScale(page:GetEffectiveScale() / UIParent:GetEffectiveScale())
	holder:SetFrameStrata(page:GetFrameStrata())
	holder:SetFrameLevel(page:GetFrameLevel() + 40)
	if over then box:OverCell(over)
	else box:Over(row, row.text, row.picker and row.picker:IsShown() and row.picker:GetWidth() + 16 or 40) end
	box:SetMaxLetters(most or 60)
	box:SetText(text)
	box:Open()
	box:SetFocus()
	box:SetCursorPosition(#text)
	if over and WC.Mouse() then box:HighlightText() end
end
