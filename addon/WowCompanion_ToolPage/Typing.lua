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
local K = WC.Kept("Typing") -- kept across this file's second run (Startup.lua's WC.Kept)
-- { tool, key, ident (the row's, Style.Ident), change, done, tab, row, box } while a box is over a row
K.line = K.line or WC.Style.FieldBox("WowCompanionToolBox")
K.area = K.area or WC.Style.AreaBox("WowCompanionToolArea")
K.line.Open, K.line.Shut = K.line.Show, K.line.Hide
local function letGo()
	local t = K.typing
	if not (t and t.box:IsShown()) then return end
	K.typing = nil
	t.box:ClearFocus()
	t.box:Shut()
	if t.done then t.done() end
	t.tool:Later()
end
local function current(t)
	return t.row:IsVisible() and t.row.entry and t.row.entry.ident == t.ident
		and t.place == t.tool:Top() and t.subject == t.tool.formSubject
		and (not t.cell or t.cell:IsVisible())
end
for i, box in ipairs({ K.line, K.area }) do
	box:SetScript("OnTextChanged", function(self, userInput)
		if userInput then WC.Input() end
		if not (self:IsShown() and K.typing and K.typing.box == self) then return end
		if not current(K.typing) then return letGo() end
		K.typing.change((self:GetText() or ""):match("^%s*(.-)%s*$"))
		K.typing.tool:Later()
	end)
	box:SetScript("OnEscapePressed", WC.InputHandler(function(self) if K.typing and K.typing.box == self then letGo() end end))
	WC.KeptHook(K, "focusLost" .. i, box, "OnEditFocusLost", function(self) if K.typing and K.typing.box == self then letGo() end end)
	-- the box lives while its row does
	box:SetScript("OnUpdate", function(self)
		if not (K.typing and K.typing.box == self) then return end
		if not current(K.typing) then letGo() end
	end)
	box:RegisterEvent("PLAYER_REGEN_DISABLED")
	box:SetScript("OnEvent", function() letGo() end)
end
-- Enter lets the line go; in an area it is a new line. Tab moves on where the line says where to
K.line:SetScript("OnEnterPressed", WC.InputHandler(letGo))
K.line:SetScript("OnTabPressed", function(self)
	WC.Input()
	local t = K.typing
	if not (t and t.box == self and t.tab) then return end
	local tab = t.tab
	letGo()
	tab(IsShiftKeyDown() and -1 or 1)
end)
if SimpleControllerKeyboard and SimpleControllerKeyboard.OnClosed then
	SimpleControllerKeyboard.OnClosed(function(served) if K.typing and served == K.typing.box then letGo() end end)
end
function WC.CanType() return not InCombatLockdown() and (WC.Mouse() or SimpleControllerKeyboard ~= nil) end
function WC.ToolType(tool, key, text, change, cell, done, most, tab)
	if not WC.CanType() then return end
	local row = tool:FieldRow(key)
	if not row then return end
	local over = cell and cell(row)
	if K.typing then
		local same = K.typing.tool == tool and K.typing.place == tool:Top() and K.typing.key == key and K.typing.cell == over and current(K.typing)
		letGo()
		if same then return end
	end
	local box = row.isArea and K.area or K.line
	K.typing = { tool = tool, place = tool:Top(), subject = tool.formSubject, key = key, ident = row.entry.ident, change = change, done = done, tab = tab, row = row, box = box, cell = over }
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
