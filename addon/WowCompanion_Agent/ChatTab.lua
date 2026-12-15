-- WowCompanion_Agent: the Chat tab registered into WowCompanion_Window.
-- Owns the transcript well, conversation header rail (ConvList), Ask input box,
-- model badge + usage meters footer, Agent side-panel split-room layout, combat
-- conversation-slot publication, Agent/Link Status facts, and Settings heartbeat text.

local K = WC.Kept("Agent/ChatTab")
local ASK_H = 28

-- The secure button and the ordinary handler step through the same publication.
-- Conversations.Apply replaces its array, so the snapshot stays fixed in combat.
local function publishSlots(w)
	if not w or InCombatLockdown() then return end
	local slots, view = WC.Conversations.list, WowCompanion_ViewSlot()
	local selected = 1
	for i, slot in ipairs(slots) do
		if slot == view then selected = i end
		w:SetAttribute("convPanel" .. i, WC.Panel and WC.Panel.IsOpen and WC.Panel.IsOpen(slot) or false)
	end
	w:SetAttribute("convCount", #slots)
	w:SetAttribute("convIdx", selected)
	w:SetAttribute("panelWant", WC.Panel and WC.Panel.IsOpen and WC.Panel.IsOpen(view) or false)
	K.slots = slots
end

local function stepConversation(dir)
	local list = InCombatLockdown() and K.slots or WC.Conversations.list
	local view = WowCompanion_ViewSlot()
	for i, slot in ipairs(list) do
		if slot == view then
			local target = list[(i - 1 + dir) % #list + 1]
			if WC.Conversations.Index(target) then WowCompanion_SetConversation(target) end
			return
		end
	end
end

local function stepConversationCombat(w)
	-- The secure click already advanced convIdx and applied its panel bit.
	local slot = K.slots and K.slots[w:GetAttribute("convIdx")]
	if slot and WC.Conversations.Index(slot) then WowCompanion_SetConversation(slot) end
end

-- Agent/Link Status facts interleaved with WowCompanion_Window's neutral Status facts.
if not K.facts then
	K.facts = true
	local S = WC.Style
	local function fact(order, label, text, value, key)
		WC.SettingsPage.Add({ kind = "fact", section = "Status", order = order, key = key, label = label, text = text, value = value })
	end
	fact(1001, "Companion app", "Whether the companion on the PC is heard from: its heartbeat, the minimap button in colour.", function()
		if not WC.Link.Unheard() then return S.GOOD .. "connected|r" end
		return S.BAD .. "not heard from|r " .. S.GREY .. "(is it running on the PC?)|r"
	end)
	fact(1002, "Messages", "The companion's messages this session, of the slots the game gives them; a reload resets it.", function()
		local taken, slots = 0, 0
		if WC.Link and WC.Link.Slots then taken, slots = WC.Link.Slots() end
		return ("%d of %d"):format(taken, slots)
	end)
	local function modules()
		local list = {}
		for name in pairs(WC.AgentStore.Modules()) do list[#list + 1] = name end
		table.sort(list)
		return #list > 0 and table.concat(list, ", ") or S.GREY .. "none|r"
	end
	fact(1005, "My modules", function() return "The agents' modules running in game: " .. modules() end, modules)
	local function blocked()
		local list = WC.AgentStore.Blocked()
		local b = list[#list]
		return b and S.BAD .. ("%d kinds|r %slast %s: %s x%d|r"):format(#list, S.GREY,
			date("%H:%M", b.at or 0), b.what, b.count or 1) or S.GOOD .. "none|r"
	end
	fact(1006, "Blocked actions", function() return "Actions the game refused to our code, with the last: " .. blocked() end, blocked)
	local function export()
		local failed = WC.Export and WC.Export.Failures and WC.Export.Failures()
		return failed and S.BAD .. ("%d part%s failed|r %s%s|r"):format(#failed,
			#failed == 1 and "" or "s", S.GREY, failed[1]) or S.GOOD .. "whole|r"
	end
	fact(1008, "Export", function() return "What the agents read of the game, as last written at a reload: " .. export() end, export)
end

-- Settings header right-hand companion heartbeat status.
WC.WindowStore.SetSettingsStatus(function()
	local up = not WC.Link.Unheard()
	return up and WC.Style.GOOD .. "connected|r" or WC.Style.BAD .. "not heard from|r"
end)

-- The two focus roots share one room. Only the secure bindings move protected
-- visibility in lockdown. The unprotected content follows the actual root.
local function layoutChatRoom(frame, publication, active)
	local mouse = WC.Mouse()
	local chat = active ~= nil and active or ((frame.currentTab or 1) == 1)
	if frame.modelBadge then frame.modelBadge:EnableMouse(mouse) end
	if frame.askWell then frame.askWell:SetShown(mouse and chat) end
	if frame.askLine then frame.askLine:Fit() end
	local RIM = WC.Window.RIM or 6
	local RULE_FOOT = WC.Window.RULE_FOOT or 37
	local FOOT_TOP = WC.Window.FOOT_TOP or 41
	local ui = WC.Panel and WC.Panel.Prepare(frame)
	local foot = frame.footRule
	local visible, inset = false, 0
	if ui then
		local root, style = ui.root, WC.Style
		local width = math.max(200, frame:GetWidth() - 2 * RIM)
		local left = math.floor(width * style.SPLIT)
		local right = math.max(120, width - left - style.SEAM)
		ui.width, ui.height = right, frame:GetHeight() - RULE_FOOT - FOOT_TOP
		local open = chat and frame:IsShown() and WC.Panel.IsOpen()
		visible = open and (root:IsShown() or WC.CanShowPassive())
		if visible and not root:IsShown() and WC.Panel.IsLive() then
			visible = (mouse or WC.IsFocused(frame)) and not WC.Drawer.Open()
		end
		if InCombatLockdown() then
			if not mouse then visible = open and root:IsShown() end
			ui.panel:SetShown(visible)
		else
			publishSlots(frame)
			ui.panel:Show()
			root:SetFrameStrata(frame:GetFrameStrata() or "DIALOG")
			root:SetFrameLevel(frame:GetFrameLevel() + 5)
			root:SetScale(frame:GetScale() or 1)
			root:ClearAllPoints()
			root:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -RIM, -RULE_FOOT)
			root:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT", -(RIM + right), FOOT_TOP)
			if visible then
				WC.ShowPassive(root)
			elseif root:IsShown() then
				local focused = not mouse and WC.IsFocused(root)
				root:Hide()
				if focused and frame:IsShown() and not WC.IsFocused(frame) then WC.ReturnFocus(frame) end
			end
			local hint = frame.LeftJumpHint
			if hint then
				hint:SetAlpha(mouse and 0 or 1)
				hint:ClearAllPoints()
				hint:SetPoint("CENTER", frame, "BOTTOM", visible and -math.floor((right + style.SEAM) / 2) or 0, WC.Window.FOOT_MID)
			end
		end
		if visible then
			inset = -(right + style.SEAM + RIM)
			local x = RIM + left + style.SEAM / 2
			ui.spineHost:SetFrameLevel(frame:GetFrameLevel() + style.OVER_SHADE)
			ui.spine:ClearAllPoints()
			ui.spine:SetPoint("TOP", frame, "TOPLEFT", x, -RULE_FOOT)
			ui.spine:SetPoint("BOTTOM", foot, "TOPLEFT", x - RIM, 0)
		end
		ui.spineHost:SetShown(visible)
	end
	if chat and frame.chatWell then
		frame.chatWell:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT", inset, mouse and ASK_H or 0)
		if frame.askWell then frame.askWell:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT", inset, 0) end
	end
	if ui then
		if visible then WC.Panel.Draw(publication) else WC.Panel.Deactivate() end
	end
end

local function chatInsides(chat, messages)
	local level = chat:GetFrameLevel()
	messages.scroll:ClearAllPoints()
	messages.scroll:SetAllPoints(chat)
	messages.scroll:SetFrameLevel(level + 1)
	messages.content:SetFrameLevel(level + 2)
	return WC.ScrollBar.Build(chat, messages.scroll, 0, level)
end

-- A cropped spell icon in the game's action-slot trim. Its hit box belongs
-- only to the mouse. The controller reaches the same picker through Triangle.
local function modelBadge(meters)
	local b = WC.ChildFrame("Button", meters, true)
	b:SetSize(26, 26)
	b:SetPoint("LEFT", meters, "LEFT", 0, -WC.Style.Line(WC.Style.SIZE.row))
	WC.MarkIgnored(b)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetSize(21, 21)
	icon:SetPoint("CENTER")
	icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local trim = b:CreateTexture(nil, "OVERLAY")
	trim:SetTexture([[Interface\Buttons\UI-Quickslot2]])
	trim:SetVertexColor(1, 0.81, 0.47)
	trim:SetSize(32, 32)
	trim:SetPoint("CENTER")
	local pips = {}
	for i = 1, 3 do
		local pip = b:CreateTexture(nil, "OVERLAY", nil, 1)
		pip:SetColorTexture(1, 0.83, 0.36)
		pip:SetSize(4, 2)
		pip:SetPoint("BOTTOM", b, "BOTTOM", (i - 2) * 6, 1)
		pip:Hide()
		pips[i] = pip
	end
	local function tip()
		local a = b.agent
		if not a then return end
		GameTooltip:SetOwner(b, "ANCHOR_TOPRIGHT")
		GameTooltip:SetText(WC.Conversations.ModelTitle(a))
		if a.effort then
			GameTooltip:AddLine("Effort: " .. WC.Conversations.Effort(a.effort), 1, 1, 1)
		end
		GameTooltip:AddLine("Click to change model", 0.8, 0.73, 0.58)
		GameTooltip:Show()
	end
	local function dismiss()
		if GameTooltip:IsOwned(b) then GameTooltip:Hide() end
	end
	b:SetScript("OnEnter", tip)
	b:SetScript("OnLeave", dismiss)
	b:SetScript("OnHide", dismiss)
	b:SetScript("OnClick", function()
		dismiss()
		WC.ConvMenu.Models(WowCompanion_ViewSlot())
	end)
	b:Hide()
	function b:Paint(agent)
		if agent == self.agent then return end
		self.agent = agent
		self:SetShown(agent ~= nil)
		if not agent then return end
		local name = agent.icon or "INV_Misc_QuestionMark"
		local custom = name:sub(1, 6) == "Model-"
		icon:SetTexCoord(custom and 0 or 0.07, custom and 1 or 0.93, custom and 0 or 0.07, custom and 1 or 0.93)
		icon:SetTexture((custom and [[Interface\AddOns\WowCompanion_Agent\Art\]] or [[Interface\Icons\]]) .. name)
		for i, pip in ipairs(pips) do pip:SetShown(i <= (agent.rank or 0)) end
		if GameTooltip:IsOwned(self) then tip() end
	end
	return b
end

local focusAskFn

local function fillChat(p, frame)
	frame.chatPage = p
	local footRule = frame.footRule

	-- Conversation header strip inside p.host.head (shown/hidden automatically by RefreshPage).
	local well = WC.ChildFrame("Frame", p.host.head, true)
	well:SetAllPoints()
	WC.MarkIgnored(well)
	frame.convWell = well

	-- Footer left: model badge + context/5h/7d usage meters.
	local meters = WC.ChildFrame("Frame", p, true)
	meters:SetPoint("LEFT", frame, "BOTTOMLEFT", WC.Window.FOOT_PAD,
		WC.Window.FOOT_MID + WC.Style.Line(WC.Style.SIZE.row))
	meters:SetHeight(20)
	WC.MarkIgnored(meters)
	local badge = modelBadge(meters)
	meters:SetWidth(badge:GetWidth())
	frame.modelBadge = badge
	frame.usageMeters = meters
	p.footLeft = meters
	meters:HookScript("OnSizeChanged", function() WC.Send("LEGEND_REFRESH") end)
	local bars = {}
	local width, gap = 72, 8
	local titles = { "Conversation context", "Five-hour usage", "Weekly usage" }
	local function tip(bar)
		GameTooltip:SetOwner(bar, "ANCHOR_TOPLEFT")
		GameTooltip:SetText(titles[bar.metric])
		if bar.metric == 1 then
			if meters.tokens and meters.window then
				local prefix = meters.estimated and "About " or ""
				GameTooltip:AddLine(("%s%s of %s tokens used"):format(prefix, BreakUpLargeNumbers(meters.tokens), BreakUpLargeNumbers(meters.window)), 1, 1, 1)
				GameTooltip:AddLine(("%s%s tokens available"):format(prefix, BreakUpLargeNumbers(math.max(0, meters.window - meters.tokens))))
			else
				GameTooltip:AddLine("Token counts not reported.")
			end
		else
			local reset = bar.reset
			local line = "Reset time not reported."
			if reset then
				line = (time() >= reset and "Last reported reset: " or "Resets: ") .. date("%a, %b %d at %H:%M", reset) .. " (local)"
			end
			GameTooltip:AddLine(line, 1, 1, 1)
		end
		GameTooltip:Show()
	end
	local function dismiss(bar)
		if GameTooltip:IsOwned(bar) then GameTooltip:Hide() end
	end
	for i, label in ipairs({ "Ctx", "5h", "7d" }) do
		local bar = WC.Style.Bar(meters, 5)
		bar:SetWidth(width)
		bar.fill:SetStatusBarColor(0.46, 0.36, 0.21)
		local name = WC.Style.Font(bar, WC.Style.FONT.caption, { 0.93, 0.85, 0.69 })
		name:SetPoint("LEFT", bar, "TOPLEFT", 3, 7.5)
		name:SetText(label)
		bar.percent = WC.Style.Font(bar, WC.Style.FONT.caption, { 1, 0.94, 0.84 })
		bar.percent:SetPoint("RIGHT", bar, "TOPRIGHT", -3, 7.5)
		bar.metric = i
		bar:SetHitRectInsets(0, 0, -15, 0)
		bar:SetScript("OnEnter", tip)
		bar:SetScript("OnLeave", dismiss)
		bar:SetScript("OnHide", dismiss)
		bar:SetMouseMotionEnabled(true)
		bar:SetMouseClickEnabled(false)
		WC.MarkIgnored(bar)
		bar:Hide()
		bars[i] = bar
	end
	function meters:Paint(context, five, week, tokens, window, fiveReset, weekReset, estimated, agent)
		badge:Paint(agent)
		if self.context == context and self.five == five and self.week == week and self.tokens == tokens
			and self.window == window and bars[2].reset == fiveReset and bars[3].reset == weekReset and self.estimated == estimated then return end
		self.tokens, self.window, bars[2].reset, bars[3].reset, self.estimated = tokens, window, fiveReset, weekReset, estimated
		self.context, self.five, self.week = context, five, week
		local x = badge:GetWidth() + gap
		for i, bar in ipairs(bars) do
			local value = select(i, context, five, week)
			bar:SetShown(value ~= nil)
			if value then
				bar:ClearAllPoints()
				bar:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", x, 0)
				local used = 100 - value
				bar:Value(used, 100)
				bar.percent:SetText(("%d%%"):format(used))
				if GameTooltip:IsOwned(bar) then tip(bar) end
				x = x + width + gap
			end
		end
		self:SetWidth(x - gap)
	end

	-- The transcript well, from the header's rule to the foot's (or Ask line).
	local chatWell = WC.ChildFrame("Frame", p, true)
	chatWell:SetPoint("TOPLEFT", p, "TOPLEFT")
	WC.MarkIgnored(chatWell)
	chatWell:EnableMouse(true)
	chatWell:SetScript("OnMouseUp", function(_, button) if button == "RightButton" then WC.WindowKeys.Menu() end end)

	local messages = WC.Transcript.newTranscript(chatWell)
	frame.messages = messages
	C_Timer.After(0, function()
		if frame.messages then WC.MarkTextScroll(frame.messages.scroll) end
	end)

	-- One Ask line, with the mouse, straight under the transcript on the foot's rule.
	local askWell = WC.ChildFrame("Frame", p, true)
	askWell:SetHeight(ASK_H)
	askWell:SetPoint("BOTTOMLEFT", footRule, "TOPLEFT")
	askWell:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT")
	WC.MarkIgnored(askWell)
	local askLine = WC.Style.Hairline(askWell, "ARTWORK")
	askLine:SetColorTexture(WC.Style.BRONZE[1], WC.Style.BRONZE[2], WC.Style.BRONZE[3], WC.Style.CONTAINER_LINE)
	askLine:SetPoint("TOPLEFT")
	askLine:SetPoint("TOPRIGHT")
	frame.askLine = askLine

	local editors, box = {}, nil
	local function editor(slot)
		local eb = WC.ChildFrame("EditBox", askWell, true)
		eb:SetPoint("TOPLEFT", WC.Transcript.PAD_X, -WC.Style.CLEAR)
		eb:SetPoint("BOTTOMRIGHT", -WC.Transcript.PAD_X, WC.Style.CLEAR)
		eb:SetFontObject(_G[WC.Style.FONT.row])
		eb:SetTextColor(unpack(WC.Style.BRONZE))
		eb:SetAutoFocus(false)
		eb:SetHistoryLines(32)
		local hint = eb:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
		hint:SetPoint("LEFT")
		hint:SetPoint("RIGHT")
		hint:SetJustifyH("LEFT")
		hint:SetWordWrap(false)
		hint:SetTextColor(unpack(WC.Style.DIM))
		local function paintHint()
			hint:SetText(WC.Link.Unheard() or "Ask")
			hint:SetShown(eb:GetText() == "" and not eb:HasFocus())
		end
		eb.paintHint = paintHint
		paintHint()
		eb:SetScript("OnEditFocusGained", paintHint)
		eb:SetScript("OnEditFocusLost", paintHint)
		local revision = 0
		eb:SetScript("OnTextChanged", function() revision = revision + 1; paintHint() end)
		eb:SetScript("OnEscapePressed", eb.ClearFocus)
		eb:SetScript("OnTabPressed", function() stepConversation(IsShiftKeyDown() and -1 or 1) end)
		local sending, history = {}, nil
		eb:SetScript("OnEnterPressed", function(self)
			local sentRevision = revision
			local text = strtrim(self:GetText())
			if text == "" or not WC.Conversations.Index(slot) then return end
			local unheard = WC.Link.Unheard()
			if unheard then
				return WC.Problem(("%s: not sent, %s; the draft is kept"):format(WC.Conversations.Label(slot), unheard))
			end
			local request = ("ask %s %s"):format(WC.Conversations.Wire(slot), text)
			if sending[request] then return end
			sending[request] = true
			if history ~= revision then self:AddHistoryLine(text) history = revision end
			WowCompanion_Strip.Command(request, function(accepted, receipt)
				sending[request] = nil
				if accepted then
					if revision == sentRevision and strtrim(self:GetText()) == text then self:SetText("") end
					return
				end
				if revision == sentRevision and not (receipt and receipt.rejected) then
					WC.Problem(("%s: acceptance unconfirmed. Press Enter to retry your draft."):format(WC.Conversations.Label(slot)))
				end
			end)
		end)
		return eb
	end

	local function writingSurface(hit)
		if not hit then return end
		if WC.Panel and WC.Panel.Contains and WC.Panel.Contains(hit) then return end
		if hit == frame or hit == p or hit == chatWell or hit == askWell or hit == well or hit == frame.convTitle
			or (frame.Tabs and hit == frame.Tabs[1]) then return true end
		for _, tab in pairs(frame.convButtons or {}) do if hit == tab then return true end end
		while hit and not hit:IsForbidden() do
			if hit == messages.scroll or hit == messages.content then return true end
			if hit:IsObjectType("Button") or hit:IsObjectType("EditBox") then return end
			hit = hit:GetParent()
		end
	end
	local inCombat = false
	local function fighting()
		return inCombat or WC.InCombat() or (UnitAffectingCombat and UnitAffectingCombat("player"))
	end
	local function focusAsk(previous)
		if fighting() or not (WC.Mouse() and box and box:IsVisible()) or IsModifierKeyDown() or WC.Drawer.Open() then return end
		local focus = GetCurrentKeyBoardFocus()
		if focus ~= box and (not focus or focus == previous) then box:SetFocus() end
	end
	focusAskFn = focusAsk
	function frame.selectAsk(slot)
		if box and box == editors[slot] then return end
		local typing = box and box:HasFocus()
		if typing then box:ClearFocus() end
		if box then box:Hide() end
		box = editors[slot] or editor(slot)
		editors[slot] = box
		box:Show()
		if typing and not fighting() and box:IsVisible() and not GetCurrentKeyBoardFocus() then box:SetFocus() end
	end
	frame.selectAsk(WowCompanion_ViewSlot())
	local down, before
	askWell:SetScript("OnShow", function(self)
		self:RegisterEvent("GLOBAL_MOUSE_DOWN")
		self:RegisterEvent("GLOBAL_MOUSE_UP")
		focusAsk()
	end)
	askWell:SetScript("OnHide", function(self)
		down, before = nil, nil
		self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
		self:UnregisterEvent("GLOBAL_MOUSE_UP")
		if box and box:HasFocus() then box:ClearFocus() end
	end)
	askWell:SetScript("OnEvent", function(self, event, button)
		if event == "PLAYER_REGEN_DISABLED" then
			inCombat = true
			down, before = nil, nil
			if box and box:HasFocus() then box:ClearFocus() end
			return
		elseif event == "PLAYER_REGEN_ENABLED" then
			inCombat = false
			return
		end
		if button ~= "LeftButton" then return end
		local hit = WC.Mouse() and GetMouseFoci()[1]
		if event == "GLOBAL_MOUSE_DOWN" then
			down = not IsModifierKeyDown() and not WC.Drawer.Open() and writingSurface(hit) and hit or nil
			before = down and GetCurrentKeyBoardFocus()
			if not down and hit ~= box and box and box:HasFocus() and not IsModifierKeyDown() then box:ClearFocus() end
		else
			if down and down == hit then focusAsk(before) end
			down, before = nil, nil
		end
	end)
	askWell:RegisterEvent("PLAYER_REGEN_DISABLED")
	askWell:RegisterEvent("PLAYER_REGEN_ENABLED")

	local requestBox = WC.Module("RequestBox")
	requestBox:On("INPUT_MODE", function()
		if not WC.Mouse() and box and box:HasFocus() then box:ClearFocus() end
		frame.placeRoom()
	end)
	requestBox:On("COMPANION_HEARD", function()
		for _, each in pairs(editors) do each.paintHint() end
	end)

	local _, up, downBtn = chatInsides(chatWell, messages)
	WC.MarkIgnored(up)
	WC.MarkIgnored(downBtn)
	WC.ConvList.Build(frame, well, WowCompanion_ViewSlot(), stepConversation)

	frame.chatWell = chatWell
	frame.askWell = askWell

	p.pad = {
		step = stepConversation,
		stepCombat = stepConversationCombat,
		scroll = function(pixels)
			local cur = WC.Transcript and WC.Transcript.Current and WC.Transcript.Current()
			if not cur then return end
			local s = cur.scroll
			local range = cur.scroller and cur.scroller:Range() or s:GetVerticalScrollRange()
			s:SetVerticalScroll(math.max(0, math.min(range, s:GetVerticalScroll() + pixels)))
		end,
		squarePress = function(isDown)
			if WC.Jobs and WC.Jobs.CancelPress then WC.Jobs.CancelPress(isDown) end
		end,
		cancelHold = function()
			if WC.Jobs and WC.Jobs.ResetCancel then WC.Jobs.ResetCancel() end
		end,
		openMenu = function() WC.ConvMenu.More() end,
		menu = true,
		prompts = function()
			local prompts = { { "DIRPADHORIZONTAL", "Conversation" } }
			if WC.Jobs and WC.Jobs.CancelPrompt then prompts[2] = WC.Jobs.CancelPrompt() end
			return prompts
		end,
	}
end

WC.Module("ChatTabSlots"):On("PANEL_SLOTS_CHANGED", publishSlots)

WC.Window.AddTab("Chat", fillChat, {
	first = true,
	combat = true,
	isChat = true,
	footHeight = function() return WC.Window.FOOT or 32 end,
	onLayout = layoutChatRoom,
	onTabMouseDown = function(tab, button)
		tab.askFrom = nil
		if button == "LeftButton" and WC.Mouse() and not IsModifierKeyDown() and not WC.Drawer.Open() then
			tab.askFrom = GetCurrentKeyBoardFocus()
		end
	end,
	onTabClick = function(tab, blocked)
		if not blocked and focusAskFn then focusAskFn(tab.askFrom) end
		tab.askFrom = nil
	end,
})

WC.ChatTab = {
	PublishSlots = publishSlots,
	StepConversation = stepConversation,
	LayoutRoom = layoutChatRoom,
}
