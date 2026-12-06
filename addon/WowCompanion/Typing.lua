-- Typing into a tool page's row (WC.ToolPage): one box for every row of every tab that is typed into
-- (the Auction tab's search words, a Sell page's price and quantity; the Mail tab's To, Subject and
-- Body), laid in place over the row (UIParent's, never a child of the protected window: Simple
-- Controller: Keyboard refuses a box inside a protected frame, and names this one safe). The press
-- focuses it, nothing more: the player types with what types into a focused box (the keyboard addon's
-- own key, or the keys). It lets go of the focus at Enter, Escape, a click away, the keyboard addon
-- closing on it (a focused box keeps the pad's buttons), or its row leaving the screen (the window
-- closed, another tab or place, the row scrolled or redrawn as another, a fight's hide: it stood alone
-- over the world when the window closed, 2026-12-05).
--   WC.ToolType(tool, key, text, change, cell, done, most) lays it over the row whose key that is,
--     holding text; change(text) at each letter, the page drawn again; cell(row) -> a money field's cell
--     lays it over that cell instead (the coin being typed); done() as it lets go; most the letters it
--     takes (60 unless said: a mail's body takes Blizzard's 500).
--   WC.CanType() whether anything can type now: the keys with the mouse, the keyboard addon with the
--     pad; never in a fight.
-- The box is the shared field box (Style.FieldBox: no art of its own, in place of the row's word;
-- InputBoxTemplate's border sat inside the field over its hint, "[earch", 2026-12-05).
local typing -- { tool, key, change, done, row } while the box is over a row
local box = WC.Style.FieldBox("WowCompanionToolBox")
local function letGo()
	if not box:IsShown() then return end
	box:ClearFocus()
	box:Hide()
	local t = typing
	if t and t.done then t.done() end
	if t then t.tool:Later() end
end
box:SetScript("OnTextChanged", function(self)
	if not (self:IsShown() and typing) then return end
	typing.change((self:GetText() or ""):match("^%s*(.-)%s*$"))
	typing.tool:Later()
end)
box:SetScript("OnEnterPressed", letGo)
box:SetScript("OnEscapePressed", letGo)
box:HookScript("OnEditFocusLost", letGo)
box:SetScript("OnUpdate", function()
	local row = typing and typing.row
	if not (row and row:IsVisible() and row.entry and row.entry.key == typing.key) then letGo() end
end)
if SimpleControllerKeyboard and SimpleControllerKeyboard.OnClosed then
	SimpleControllerKeyboard.OnClosed(function(served) if served == box then letGo() end end)
end
function WC.CanType() return not InCombatLockdown() and (WC.Mouse() or SimpleControllerKeyboard ~= nil) end
function WC.ToolType(tool, key, text, change, cell, done, most)
	if not WC.CanType() or box:IsShown() then return end
	local row = tool.list:RowOf(key)
	if not row then return end
	typing = { tool = tool, key = key, change = change, done = done, row = row }
	-- at the page's own scale, over it
	local page = tool.page.scroll
	box:SetScale(page:GetEffectiveScale() / UIParent:GetEffectiveScale())
	box:SetFrameStrata(page:GetFrameStrata())
	box:SetFrameLevel(page:GetFrameLevel() + 40)
	local over = cell and cell(row)
	if over then box:OverCell(over) else box:Over(row, row.text, 40) end
	box:SetMaxLetters(most or 60)
	box:SetText(text)
	box:Show()
	box:SetFocus()
	box:SetCursorPosition(#text)
end
