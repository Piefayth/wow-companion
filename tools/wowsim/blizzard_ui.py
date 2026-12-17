"""Opt-in Forever 1.60.1 Blizzard UI frame/panel hierarchy (`WoWSim(..., blizzard_ui=True)`).

Instantiates the standard Blizzard HUD, action bar, chat, unit frame, minimap,
cast bar, tooltip, and panel globals expected by full UI-replacement & skinner
addons (e.g., ElvUI, EllesmereUIBlizzardSkin) with zero overhead when
`blizzard_ui=False` (default). Bytecode-compiled once per process.
"""
from __future__ import annotations

from typing import Any, Optional

import luagame

_BLIZZARD_UI_LUA = r"""
-- Standard Blizzard Font objects used by UI skinners & font managers
for _, fname in ipairs({
	"QuestTitleFont", "QuestFontNormalSmall", "ObjectiveFont",
	"ObjectiveTrackerLineFont", "ObjectiveTrackerHeaderFont",
	"GameTooltipHeaderText", "GameTooltipText", "GameTooltipTextSmall",
	"SystemFont_Outline_Small", "SystemFont_Tiny", "SystemFont_Small",
	"SystemFont_Med1", "SystemFont_Med2", "SystemFont_Med3",
	"SystemFont_Large", "SystemFont_Huge1", "SystemFont_Shadow_Small",
	"SystemFont_Shadow_Med1", "SystemFont_Shadow_Med2", "SystemFont_Shadow_Med3",
	"SystemFont_Shadow_Large", "SystemFont_Shadow_Large2", "SystemFont_Shadow_Huge1",
	"SystemFont_Shadow_Huge2", "SystemFont_Shadow_Huge3", "SystemFont_Shadow_Outline_Huge2",
	"SystemFont_OutlineThick_Huge2", "SystemFont_OutlineThick_Huge4", "SystemFont_OutlineThick_WTF",
	"NumberFont_OutlineThick_Mono_Small", "NumberFont_Outline_Huge", "NumberFont_Outline_Large",
	"NumberFont_Outline_Med", "NumberFont_Shadow_Med", "NumberFont_Shadow_Small",
	"ChatFontNormal", "ChatFontSmall", "CombatTextFont", "CombatTextFontOutline",
	"FriendsFont_Normal", "FriendsFont_Small", "FriendsFont_Large", "FriendsFont_UserText",
	"MailFont_Large", "InvoiceFont_Med", "InvoiceFont_Small", "Tooltip_Med", "Tooltip_Small",
	"BossEmoteNormalHuge", "SubZoneTextFont", "ZoneTextFont", "PVPInfoTextFont",
	"RaidWarningFrameSlot1", "RaidWarningFrameSlot2",
	"ObjectiveTrackerFont12", "ObjectiveTrackerFont13", "ObjectiveTrackerFont14",
	"ObjectiveTrackerFont15", "ObjectiveTrackerFont16", "ObjectiveTrackerFont17",
	"ObjectiveTrackerFont18", "ObjectiveTrackerFont19", "ObjectiveTrackerFont20",
	"ObjectiveTrackerFont21", "ObjectiveTrackerFont22",
}) do
	if not _G[fname] then
		CreateFont(fname)
	end
end

-- Each stand-in takes the anchors its frame has in Blizzard's XML (ANCHORS, read by
-- `_xml_anchors`), set once every stand-in exists so a relative frame made later is there.
local ANCHORS = ...
local made = {}
local function ensureFrame(kind, name, parent, w, h)
	local f = _G[name]
	if not f then
		f = CreateFrame(kind, name, parent or UIParent)
	end
	made[#made + 1] = name
	if w and h then f:SetSize(w, h) end
	return f
end

-- Global FX ModelScenes
for _, name in ipairs({ "GlobalFXDialogModelScene", "GlobalFXMediumModelScene", "GlobalFXBackgroundModelScene" }) do
	local ms = ensureFrame("ModelScene", name, UIParent, 1280, 800)
	ms:SetAllPoints(UIParent)
end

-- TalkingHeadFrame structure
do
	local th = ensureFrame("Frame", "TalkingHeadFrame", UIParent, 570, 155)
	th:Hide()
	th.MainFrame = th.MainFrame or CreateFrame("Frame", nil, th)
	th.MainFrame.Model = th.MainFrame.Model or CreateFrame("PlayerModel", nil, th.MainFrame)
	th.BackgroundFrame = th.BackgroundFrame or CreateFrame("Frame", nil, th)
	th.PortraitFrame = th.PortraitFrame or CreateFrame("Frame", nil, th)
	th.NameFrame = th.NameFrame or CreateFrame("Frame", nil, th)
	th.NameFrame.Name = th.NameFrame.Name or th.NameFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	th.TextFrame = th.TextFrame or CreateFrame("Frame", nil, th)
	th.TextFrame.Text = th.TextFrame.Text or th.TextFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
end

local function ensureScrollBox(parent, existing)
	local sb = existing or CreateFrame("Frame", nil, parent, "WowScrollBoxList")
	if sb.Init and CreateScrollBoxListLinearView and (not sb.GetView or not sb:GetView()) then
		sb:Init(CreateScrollBoxListLinearView())
	end
	return sb
end

-- Action Bars & Buttons (Forever 1.60.1 / Modern EditMode layout)
local function initActionButton(btn, id)
	btn:SetID(id or 1)
	btn:SetSize(36, 36)
	btn.icon = btn.icon or btn:CreateTexture(btn:GetName() and (btn:GetName() .. "Icon") or nil, "ARTWORK")
	btn.cooldown = btn.cooldown or CreateFrame("Cooldown", btn:GetName() and (btn:GetName() .. "Cooldown") or nil, btn)
	btn.Count = btn.Count or btn:CreateFontString(btn:GetName() and (btn:GetName() .. "Count") or nil, "OVERLAY", "NumberFont_Outline_Med")
	btn.HotKey = btn.HotKey or btn:CreateFontString(btn:GetName() and (btn:GetName() .. "HotKey") or nil, "OVERLAY", "NumberFont_Outline_Med")
	btn.Name = btn.Name or btn:CreateFontString(btn:GetName() and (btn:GetName() .. "Name") or nil, "OVERLAY", "GameFontHighlightSmallOutline")
	btn.Border = btn.Border or btn:CreateTexture(btn:GetName() and (btn:GetName() .. "Border") or nil, "OVERLAY")
	btn.Flash = btn.Flash or btn:CreateTexture(btn:GetName() and (btn:GetName() .. "Flash") or nil, "ARTWORK")
	btn.NormalTexture = btn.NormalTexture or btn:CreateTexture(btn:GetName() and (btn:GetName() .. "NormalTexture") or nil, "ARTWORK")
	btn.PushedTexture = btn.PushedTexture or btn:CreateTexture(nil, "ARTWORK")
	btn.HighlightTexture = btn.HighlightTexture or btn:CreateTexture(nil, "HIGHLIGHT")
	btn.CheckedTexture = btn.CheckedTexture or btn:CreateTexture(nil, "ARTWORK")
	btn.SlotBackground = btn.SlotBackground or btn:CreateTexture(nil, "BACKGROUND")
	btn.SlotArt = btn.SlotArt or btn:CreateTexture(nil, "BACKGROUND")
	btn.FlyoutBorderShadow = btn.FlyoutBorderShadow or btn:CreateTexture(nil, "ARTWORK")
	btn.NewActionTexture = btn.NewActionTexture or btn:CreateTexture(nil, "OVERLAY")
	btn.SpellHighlightTexture = btn.SpellHighlightTexture or btn:CreateTexture(nil, "OVERLAY")
	btn.AutoCastOverlay = btn.AutoCastOverlay or CreateFrame("Frame", nil, btn)
	btn.UpdateAction = btn.UpdateAction or function() end
	btn.UpdateState = btn.UpdateState or function() end
	btn.UpdateHotkeys = btn.UpdateHotkeys or function() end
	btn.UpdateUsable = btn.UpdateUsable or function() end
	btn.UpdateFlyout = btn.UpdateFlyout or function() end
	btn.StartFlash = btn.StartFlash or function(self) self._flashing = true end
	btn.StopFlash = btn.StopFlash or function(self) self._flashing = false end
	return btn
end

do
	local mab = ensureFrame("Frame", "MainActionBar", UIParent, 500, 44)
	mab.EndCaps = mab.EndCaps or CreateFrame("Frame", nil, mab)
	mab.ActionBarPageNumber = mab.ActionBarPageNumber or CreateFrame("Frame", nil, mab)
	mab.ActionBarPageNumber.UpButton = mab.ActionBarPageNumber.UpButton or CreateFrame("Button", nil, mab.ActionBarPageNumber)
	mab.ActionBarPageNumber.DownButton = mab.ActionBarPageNumber.DownButton or CreateFrame("Button", nil, mab.ActionBarPageNumber)
	mab.ActionBarPageNumber.Text = mab.ActionBarPageNumber.Text or mab.ActionBarPageNumber:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	mab.actionButtons = mab.actionButtons or {}
	for i = 1, 12 do
		local b = initActionButton(ensureFrame("CheckButton", "ActionButton" .. i, mab, 36, 36), i)
		mab.actionButtons[i] = b
	end
	if not MainMenuBar then MainMenuBar = mab end

	local multiBars = {
		{ "MultiBarBottomLeft", "MultiBarBottomLeftButton" },
		{ "MultiBarBottomRight", "MultiBarBottomRightButton" },
		{ "MultiBarRight", "MultiBarRightButton" },
		{ "MultiBarLeft", "MultiBarLeftButton" },
		{ "MultiBar5", "MultiBar5Button" },
		{ "MultiBar6", "MultiBar6Button" },
		{ "MultiBar7", "MultiBar7Button" },
	}
	for _, spec in ipairs(multiBars) do
		local bar = ensureFrame("Frame", spec[1], UIParent, 500, 44)
		bar.actionButtons = bar.actionButtons or {}
		for i = 1, 12 do
			bar.actionButtons[i] = initActionButton(ensureFrame("CheckButton", spec[2] .. i, bar, 36, 36), i)
		end
	end

	local pab = ensureFrame("Frame", "PetActionBar", UIParent, 360, 36)
	pab.actionButtons = pab.actionButtons or {}
	pab.ClearPetActionHighlightMarks = pab.ClearPetActionHighlightMarks or function() end
	pab.Update = pab.Update or function() end
	for i = 1, 10 do
		pab.actionButtons[i] = initActionButton(ensureFrame("CheckButton", "PetActionButton" .. i, pab, 30, 30), i)
	end

	local sb = ensureFrame("Frame", "StanceBar", UIParent, 300, 36)
	sb.actionButtons = sb.actionButtons or {}
	sb.Update = sb.Update or function() end
	sb.UpdateState = sb.UpdateState or function() end
	for i = 1, 10 do
		sb.actionButtons[i] = initActionButton(ensureFrame("CheckButton", "StanceButton" .. i, sb, 30, 30), i)
	end

	local poss = ensureFrame("Frame", "PossessActionBar", UIParent, 100, 36)
	poss:Hide()
	poss.actionButtons = poss.actionButtons or {}
	for i = 1, 2 do
		poss.actionButtons[i] = initActionButton(ensureFrame("CheckButton", "PossessButton" .. i, poss, 30, 30), i)
	end

	local oab = ensureFrame("Frame", "OverrideActionBar", UIParent, 500, 60)
	oab:Hide()
	local eab = ensureFrame("Frame", "ExtraAbilityContainer", UIParent, 128, 64)
	local eabFrame = ensureFrame("Frame", "ExtraActionBarFrame", eab, 64, 64)
	eabFrame.button = initActionButton(ensureFrame("CheckButton", "ExtraActionButton1", eabFrame, 52, 52), 1)
	local zaf = ensureFrame("Frame", "ZoneAbilityFrame", eab, 64, 64)
	zaf.Style = zaf.Style or zaf:CreateTexture(nil, "ARTWORK")
	local mbc = ensureFrame("Frame", "MainMenuBarVehicleLeaveButton", UIParent, 32, 32)
	mbc:Hide()
	ActionBarController_UpdateAll = ActionBarController_UpdateAll or function() end
	ActionBarController_UpdateAllSpellHighlights = ActionBarController_UpdateAllSpellHighlights or function() end
	MultiActionBar_Update = MultiActionBar_Update or function() end
	MultiActionBar_ShowAllGrids = MultiActionBar_ShowAllGrids or function() end
	MultiActionBar_HideAllGrids = MultiActionBar_HideAllGrids or function() end
	ActionButton_Update = ActionButton_Update or function() end
	ActionButton_UpdateHotkeys = ActionButton_UpdateHotkeys or function() end
	ActionButton_UpdateRangeIndicator = ActionButton_UpdateRangeIndicator or function() end
	ActionButton_UpdateUsable = ActionButton_UpdateUsable or function() end
	ClearPetActionHighlightMarks = ClearPetActionHighlightMarks or pab.ClearPetActionHighlightMarks
end

-- Chat Frames 1..10 & Dock Manager
do
	CHAT_FRAMES = CHAT_FRAMES or {}
	local dock = ensureFrame("Frame", "GeneralDockManager", UIParent, 430, 26)
	dock.primary = nil
	dock.DOCKED_CHAT_FRAMES = dock.DOCKED_CHAT_FRAMES or {}
	dock.scrollFrame = dock.scrollFrame or CreateFrame("ScrollFrame", "GeneralDockManagerScrollFrame", dock)
	dock.scrollFrame.child = dock.scrollFrame.child or CreateFrame("Frame", "GeneralDockManagerScrollFrameChild", dock.scrollFrame)
	dock.overflowButton = dock.overflowButton or CreateFrame("Button", "GeneralDockManagerOverflowButton", dock)
	dock.overflowButton.list = dock.overflowButton.list or CreateFrame("Frame", "GeneralDockManagerOverflowButtonList", dock.overflowButton)
	ensureFrame("Button", "QuickJoinToastButton", UIParent, 32, 32)
	ensureFrame("Button", "ChatFrameMenuButton", UIParent, 24, 24)
	ensureFrame("Button", "ChatFrameChannelButton", UIParent, 24, 24)
	ensureFrame("Button", "ChatFrameToggleVoiceDeafenButton", UIParent, 24, 24)
	ensureFrame("Button", "ChatFrameToggleVoiceMuteButton", UIParent, 24, 24)
	ensureFrame("Button", "TextToSpeechButton", UIParent, 24, 24)
	ensureFrame("Frame", "VoiceActivityManager", UIParent, 1, 1):Hide()
	ensureFrame("Frame", "ChatAlertFrame", UIParent, 200, 40)
	ensureFrame("Frame", "BNToastFrame", UIParent, 250, 50):Hide()

	for i = 1, 10 do
		local cname = "ChatFrame" .. i
		local cf = _G[cname]
		if not cf then
			cf = CreateFrame("ScrollingMessageFrame", cname, UIParent)
			cf:SetSize(430, 140)
			cf:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 32, 48)
		end
		cf:SetID(i)
		cf.isDocked = (i <= 2)
		cf.isLocked = true
		cf.name = (i == 1 and "General") or (i == 2 and "Combat Log") or ("Chat " .. i)
		cf.channelList = cf.channelList or {}
		cf.zoneChannelList = cf.zoneChannelList or {}
		cf.messageTypeList = cf.messageTypeList or {}
		cf.Background = cf.Background or cf:CreateTexture(cname .. "Background", "BACKGROUND")
		cf.TopTexture = cf.TopTexture or cf:CreateTexture(cname .. "TopTexture", "BORDER")
		cf.BottomTexture = cf.BottomTexture or cf:CreateTexture(cname .. "BottomTexture", "BORDER")
		cf.LeftTexture = cf.LeftTexture or cf:CreateTexture(cname .. "LeftTexture", "BORDER")
		cf.RightTexture = cf.RightTexture or cf:CreateTexture(cname .. "RightTexture", "BORDER")
		cf.TopLeftTexture = cf.TopLeftTexture or cf:CreateTexture(cname .. "TopLeftTexture", "BORDER")
		cf.TopRightTexture = cf.TopRightTexture or cf:CreateTexture(cname .. "TopRightTexture", "BORDER")
		cf.BottomLeftTexture = cf.BottomLeftTexture or cf:CreateTexture(cname .. "BottomLeftTexture", "BORDER")
		cf.BottomRightTexture = cf.BottomRightTexture or cf:CreateTexture(cname .. "BottomRightTexture", "BORDER")
		cf.ResizeButton = cf.ResizeButton or CreateFrame("Button", cname .. "ResizeButton", cf)
		cf.ScrollBar = cf.ScrollBar or CreateFrame("EventFrame", cname .. "ScrollBar", cf, "MinimalScrollBar")
		cf.ScrollToBottomButton = cf.ScrollToBottomButton or CreateFrame("Button", cname .. "ScrollToBottomButton", cf)
		local bf = ensureFrame("Frame", cname .. "ButtonFrame", cf, 28, 120)
		bf.Background = bf.Background or bf:CreateTexture(cname .. "ButtonFrameBackground", "BACKGROUND")
		bf.MinimizeButton = bf.MinimizeButton or CreateFrame("Button", cname .. "ButtonFrameMinimizeButton", bf)
		cf.buttonFrame = bf
		local tab = ensureFrame("Button", cname .. "Tab", UIParent, 72, 24)
		tab:SetID(i)
		tab.Text = tab.Text or tab:CreateFontString(cname .. "TabText", "OVERLAY", "GameFontNormalSmall")
		tab:SetFontString(tab.Text)
		tab:SetText(cf.name)
		tab.Left = tab.Left or tab:CreateTexture(cname .. "TabLeft", "BACKGROUND")
		tab.Middle = tab.Middle or tab:CreateTexture(cname .. "TabMiddle", "BACKGROUND")
		tab.Right = tab.Right or tab:CreateTexture(cname .. "TabRight", "BACKGROUND")
		tab.ActiveLeft = tab.ActiveLeft or tab:CreateTexture(cname .. "TabSelectedLeft", "BACKGROUND")
		tab.ActiveMiddle = tab.ActiveMiddle or tab:CreateTexture(cname .. "TabSelectedMiddle", "BACKGROUND")
		tab.ActiveRight = tab.ActiveRight or tab:CreateTexture(cname .. "TabSelectedRight", "BACKGROUND")
		tab.HighlightLeft = tab.HighlightLeft or tab:CreateTexture(cname .. "TabHighlightLeft", "HIGHLIGHT")
		tab.HighlightMiddle = tab.HighlightMiddle or tab:CreateTexture(cname .. "TabHighlightMiddle", "HIGHLIGHT")
		tab.HighlightRight = tab.HighlightRight or tab:CreateTexture(cname .. "TabHighlightRight", "HIGHLIGHT")
		tab.glow = tab.glow or tab:CreateTexture(cname .. "TabGlow", "OVERLAY")
		tab.conversationIcon = tab.conversationIcon or tab:CreateTexture(nil, "ARTWORK")
		local eb = ensureFrame("EditBox", cname .. "EditBox", cf, 430, 28)
		eb:Hide()
		eb.chatFrame = cf
		eb.header = eb.header or eb:CreateFontString(cname .. "EditBoxHeader", "OVERLAY", "ChatFontNormal")
		eb.headerSuffix = eb.headerSuffix or eb:CreateFontString(cname .. "EditBoxHeaderSuffix", "OVERLAY", "ChatFontNormal")
		eb.language = eb.language or eb:CreateFontString(cname .. "EditBoxLanguage", "OVERLAY", "ChatFontNormal")
		eb.focusLeft = eb.focusLeft or eb:CreateTexture(cname .. "EditBoxFocusLeft", "BACKGROUND")
		eb.focusMid = eb.focusMid or eb:CreateTexture(cname .. "EditBoxFocusMid", "BACKGROUND")
		eb.focusRight = eb.focusRight or eb:CreateTexture(cname .. "EditBoxFocusRight", "BACKGROUND")
		eb.left = eb.left or eb:CreateTexture(cname .. "EditBoxLeft", "BACKGROUND")
		eb.mid = eb.mid or eb:CreateTexture(cname .. "EditBoxMid", "BACKGROUND")
		eb.right = eb.right or eb:CreateTexture(cname .. "EditBoxRight", "BACKGROUND")
		cf.editBox = eb
		if i > 2 then cf:Hide(); tab:Hide() end
		CHAT_FRAMES[i] = cname
		if i <= 2 then dock.DOCKED_CHAT_FRAMES[i] = cf end
	end
	dock.primary = ChatFrame1
	DEFAULT_CHAT_FRAME = ChatFrame1
	SELECTED_CHAT_FRAME = ChatFrame1
	SELECTED_DOCK_FRAME = ChatFrame1
	-- the chat frames take each chat type's colour as the client sends it (ChatFrameOverrides.lua)
	local colors = CreateFrame("Frame")
	colors:RegisterEvent("UPDATE_CHAT_COLOR")
	colors:SetScript("OnEvent", function(_, _, chatType, r, g, b)
		for _, key in ipairs(chatType:upper() == "WHISPER" and { "WHISPER", "REPLY" } or { chatType:upper() }) do
			local info = ChatTypeInfo[key]
			if info then info.r, info.g, info.b = r, g, b end
		end
	end)
	if not ChatFrame1Tab then ChatFrame1Tab = _G.ChatFrame1Tab end
	FCF_GetChatWindowInfo = FCF_GetChatWindowInfo or function(id)
		local cf = _G["ChatFrame" .. tostring(id or 1)]
		return cf and cf.name or "General", 12, 0, 0, 0, 0.2, id == 1, true, id <= 2, false
	end
	GetChatWindowInfo = GetChatWindowInfo or FCF_GetChatWindowInfo
	GetChatWindowSavedPosition = GetChatWindowSavedPosition or function() return "BOTTOMLEFT", 0.02, 0.05, false end
	GetChatWindowSavedDimensions = GetChatWindowSavedDimensions or function() return 430, 140 end
	GetChatWindowMessages = GetChatWindowMessages or function() return "SAY", "EMOTE", "YELL", "GUILD", "PARTY", "RAID", "WHISPER", "SYSTEM" end
	GetChatWindowChannels = GetChatWindowChannels or function() return "General", 1, "Trade", 2 end
	FCF_SetWindowName = FCF_SetWindowName or function(cf, name) if cf then cf.name = name end end
	FCF_SetWindowColor = FCF_SetWindowColor or function() end
	FCF_SetWindowAlpha = FCF_SetWindowAlpha or function() end
	FCF_SetLocked = FCF_SetLocked or function(cf, locked) if cf then cf.isLocked = locked end end
	FCF_SavePositionAndDimensions = FCF_SavePositionAndDimensions or function() end
	FCF_RestorePositionAndDimensions = FCF_RestorePositionAndDimensions or function() end
	FCF_DockUpdate = FCF_DockUpdate or function() end
	FCF_UpdateButtonSide = FCF_UpdateButtonSide or function() end
	FCF_SelectDockFrame = FCF_SelectDockFrame or function(cf) SELECTED_DOCK_FRAME = cf; SELECTED_CHAT_FRAME = cf end
	FCF_SetChatWindowFontSize = FCF_SetChatWindowFontSize or function() end
	FCF_Tab_OnClick = FCF_Tab_OnClick or function() end
	FCF_OpenTemporaryWindow = FCF_OpenTemporaryWindow or function() return ChatFrame1 end
	FCF_Close = FCF_Close or function() end
	FCF_FadeInChatFrame = FCF_FadeInChatFrame or function() end
	FCF_FadeOutChatFrame = FCF_FadeOutChatFrame or function() end
	FCF_IsChatWindowIndexActive = FCF_IsChatWindowIndexActive or function(idx) return idx == 1 or idx == 2 end
	FCFTab_UpdateAlpha = FCFTab_UpdateAlpha or function() end
	FCFTab_UpdateColors = FCFTab_UpdateColors or function() end
	FCF_GetNumActiveChatFrames = FCF_GetNumActiveChatFrames or function() return 2 end
	FCF_DockFrame = FCF_DockFrame or function() end
	FCF_UnDockFrame = FCF_UnDockFrame or function() end
	FCF_ResetChatWindows = FCF_ResetChatWindows or function() end
	FCF_SetButtonSide = FCF_SetButtonSide or function() end
	RedockChatWindows = RedockChatWindows or function() end
	FCFDock_SelectWindow = FCFDock_SelectWindow or function() end
	FCFDock_ScrollToSelectedTab = FCFDock_ScrollToSelectedTab or function() end
	FCFDockOverflowButton_UpdatePulseState = FCFDockOverflowButton_UpdatePulseState or function() end
	if ChatFrameUtil then
		ChatFrameUtil.ActivateChat = ChatFrameUtil.ActivateChat or function() end
		ChatFrameUtil.DeactivateChat = ChatFrameUtil.DeactivateChat or function() end
		ChatFrameUtil.SetLastActiveWindow = ChatFrameUtil.SetLastActiveWindow or function() end
	end
	GetPlayerInfoByGUID = GetPlayerInfoByGUID or function() return "Shaman", "SHAMAN", "Orc", "Orc", 2, "Thrall", "" end
	ensureFrame("Frame", "TextToSpeechButtonFrame", UIParent, 24, 24):Hide()
	FCFDock_GetChatFrames = FCFDock_GetChatFrames or function(d) return d and d.DOCKED_CHAT_FRAMES or {} end
	FCFDock_GetSelectedWindow = FCFDock_GetSelectedWindow or function() return SELECTED_DOCK_FRAME or ChatFrame1 end
	FCFDock_UpdateTabs = FCFDock_UpdateTabs or function() end
	ChatEdit_UpdateHeader = ChatEdit_UpdateHeader or function() end
	ChatEdit_ActivateChat = ChatEdit_ActivateChat or function() end
	ChatEdit_DeactivateChat = ChatEdit_DeactivateChat or function() end
	ChatEdit_ChooseBoxForSend = ChatEdit_ChooseBoxForSend or function() return ChatFrame1EditBox end
	ChatEdit_GetActiveWindow = ChatEdit_GetActiveWindow or function() return nil end
	ChatEdit_GetLastActiveWindow = ChatEdit_GetLastActiveWindow or function() return ChatFrame1EditBox end
	ChatFrame_AddMessageEventFilter = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or function() end
	ChatFrame_RemoveMessageEventFilter = ChatFrame_RemoveMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.RemoveMessageEventFilter) or function() end
	ChatFrame_GetMessageEventFilters = ChatFrame_GetMessageEventFilters or (ChatFrameUtil and ChatFrameUtil.GetMessageEventFilters) or function() return {} end
	ChatFrame_MessageEventHandler = ChatFrame_MessageEventHandler or function() end
	ChatFrame_OnEvent = ChatFrame_OnEvent or function() end
	ChatFrame_OnHyperlinkShow = ChatFrame_OnHyperlinkShow or function() end
	FloatingChatFrame_OnMouseScroll = FloatingChatFrame_OnMouseScroll or function() end
	SetChatWindowShown = SetChatWindowShown or function() end
	SetChatWindowDocked = SetChatWindowDocked or function() end
	SetChatWindowLocked = SetChatWindowLocked or function() end
	SetChatWindowUninteractable = SetChatWindowUninteractable or function() end
	SetChatWindowSize = SetChatWindowSize or function() end
	SetChatWindowColor = SetChatWindowColor or function() end
	SetChatWindowAlpha = SetChatWindowAlpha or function() end
	SetChatWindowName = SetChatWindowName or function() end
	ChangeChatColor = ChangeChatColor or function() end
	AddChatWindowMessages = AddChatWindowMessages or function() end
	RemoveChatWindowMessages = RemoveChatWindowMessages or function() end
	AddChatWindowChannel = AddChatWindowChannel or function() end
	RemoveChatWindowChannel = RemoveChatWindowChannel or function() end
end

-- Unit Frames, Raid Frames & Cast Bars
local function initUnitFrame(name, unit)
	local f = ensureFrame("Button", name, UIParent, 232, 100)
	f.unit = unit
	f.portrait = f.portrait or f:CreateTexture(name .. "Portrait", "ARTWORK")
	f.name = f.name or f:CreateFontString(name .. "Name", "OVERLAY", "GameFontNormalSmall")
	f.healthbar = f.healthbar or CreateFrame("StatusBar", name .. "HealthBar", f)
	f.manabar = f.manabar or CreateFrame("StatusBar", name .. "ManaBar", f)
	f.threatIndicator = f.threatIndicator or f:CreateTexture(nil, "OVERLAY")
	f.TargetFrameContent = f.TargetFrameContent or CreateFrame("Frame", nil, f)
	f.TargetFrameContent.TargetFrameContentMain = f.TargetFrameContent.TargetFrameContentMain or CreateFrame("Frame", nil, f.TargetFrameContent)
	f.TargetFrameContent.TargetFrameContentMain.HealthBarsContainer = f.TargetFrameContent.TargetFrameContentMain.HealthBarsContainer or CreateFrame("Frame", nil, f.TargetFrameContent.TargetFrameContentMain)
	f.TargetFrameContent.TargetFrameContentMain.HealthBarsContainer.HealthBar = f.healthbar
	f.TargetFrameContent.TargetFrameContentMain.ManaBar = f.manabar
	f.TargetFrameContent.TargetFrameContentMain.Name = f.name
	f.TargetFrameContainer = f.TargetFrameContainer or CreateFrame("Frame", nil, f)
	f.TargetFrameContainer.Portrait = f.portrait
	f.spellbar = f.spellbar or CreateFrame("StatusBar", name .. "SpellBar", f)
	f.totFrame = f.totFrame or CreateFrame("Button", name .. "ToT", f)
	return f
end

do
	local pf = initUnitFrame("PlayerFrame", "player")
	pf.PlayerFrameContent = CreateFrame("Frame", nil, pf)
	pf.PlayerFrameContent.PlayerFrameContentMain = CreateFrame("Frame", nil, pf.PlayerFrameContent)
	pf.PlayerFrameContent.PlayerFrameContentMain.HealthBarsContainer = CreateFrame("Frame", nil, pf.PlayerFrameContent.PlayerFrameContentMain)
	pf.PlayerFrameContent.PlayerFrameContentMain.HealthBarsContainer.HealthBar = pf.healthbar
	pf.PlayerFrameContent.PlayerFrameContentMain.ManaBarArea = CreateFrame("Frame", nil, pf.PlayerFrameContent.PlayerFrameContentMain)
	pf.PlayerFrameContent.PlayerFrameContentMain.ManaBarArea.ManaBar = pf.manabar
	pf.PlayerFrameContent.PlayerFrameContentContextual = CreateFrame("Frame", nil, pf.PlayerFrameContent)
	pf.PlayerFrameContainer = CreateFrame("Frame", nil, pf)
	pf.PlayerFrameContainer.PlayerPortrait = pf.portrait
	PlayerName = pf.name
	PlayerPortrait = pf.portrait
	PlayerFrameHealthBar = pf.healthbar
	PlayerFrameManaBar = pf.manabar

	local tf = initUnitFrame("TargetFrame", "target")
	tf:Hide()
	local ff = initUnitFrame("FocusFrame", "focus")
	ff:Hide()
	local pet = initUnitFrame("PetFrame", "pet")
	pet:Hide()
	local pty = ensureFrame("Frame", "PartyFrame", UIParent, 140, 240)
	pty:Hide()
	pty.MemberFrame1 = initUnitFrame("PartyMemberFrame1", "party1")
	pty.MemberFrame2 = initUnitFrame("PartyMemberFrame2", "party2")
	pty.MemberFrame3 = initUnitFrame("PartyMemberFrame3", "party3")
	pty.MemberFrame4 = initUnitFrame("PartyMemberFrame4", "party4")
	pty.PartyMemberFramePool = pty.PartyMemberFramePool or (CreateFramePool and CreateFramePool("Button", pty)) or { EnumerateActive = function() return function() end end }
	for i = 1, 5 do
		local bf = initUnitFrame("Boss" .. i .. "TargetFrame", "boss" .. i)
		bf:Hide()
	end
	ensureFrame("Frame", "BossTargetFrameContainer", UIParent, 200, 400):Hide()
	ensureFrame("Frame", "CompactArenaFrame", UIParent, 200, 300):Hide()

	local crfm = ensureFrame("Frame", "CompactRaidFrameManager", UIParent, 200, 140)
	crfm.container = ensureFrame("Frame", "CompactRaidFrameContainer", UIParent, 200, 200)
	crfm.displayFrame = crfm.displayFrame or CreateFrame("Frame", "CompactRaidFrameManagerDisplayFrame", crfm)
	crfm.toggleButton = crfm.toggleButton or CreateFrame("Button", "CompactRaidFrameManagerToggleButton", crfm)
	DefaultCompactUnitFrameSetup = DefaultCompactUnitFrameSetup or function() end
	CompactUnitFrame_UpdateAll = CompactUnitFrame_UpdateAll or function() end
	CompactRaidFrameContainer_SetFlowSortFunction = CompactRaidFrameContainer_SetFlowSortFunction or function() end
	CompactRaidFrameManager_SetSetting = CompactRaidFrameManager_SetSetting or function() end
	CompactRaidFrameManager_GetSetting = CompactRaidFrameManager_GetSetting or function() return true end

	local pcb = ensureFrame("StatusBar", "PlayerCastingBarFrame", UIParent, 208, 18)
	pcb:Hide()
	pcb.Text = pcb.Text or pcb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	pcb.Icon = pcb.Icon or pcb:CreateTexture(nil, "ARTWORK")
	pcb.Spark = pcb.Spark or pcb:CreateTexture(nil, "OVERLAY")
	pcb.Flash = pcb.Flash or pcb:CreateTexture(nil, "OVERLAY")
	CastingBarFrame = CastingBarFrame or pcb
	local petcb = ensureFrame("StatusBar", "PetCastingBarFrame", UIParent, 160, 14)
	petcb:Hide()
	ensureFrame("Frame", "MirrorTimerContainer", UIParent, 206, 80)
	for i = 1, 3 do
		local mt = ensureFrame("Frame", "MirrorTimer" .. i, UIParent, 206, 26)
		mt:Hide()
		mt.StatusBar = mt.StatusBar or CreateFrame("StatusBar", "MirrorTimer" .. i .. "StatusBar", mt)
		mt.Text = mt.Text or mt:CreateFontString("MirrorTimer" .. i .. "Text", "OVERLAY", "GameFontHighlight")
	end
end

-- MinimapCluster, Buffs/Debuffs, MicroMenu, Bags, StatusBars, Tooltips
do
	local mc = ensureFrame("Frame", "MinimapCluster", UIParent, 220, 220)
	mc:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", 0, 0)
	mc.MinimapContainer = mc.MinimapContainer or CreateFrame("Frame", nil, mc)
	mc.BorderTop = mc.BorderTop or CreateFrame("Frame", nil, mc)
	mc.ZoneTextButton = mc.ZoneTextButton or CreateFrame("Button", "MinimapZoneTextButton", mc)
	mc.Minimap = Minimap
	mc.Tracking = mc.Tracking or CreateFrame("Frame", nil, mc)
	mc.Tracking.Button = mc.Tracking.Button or CreateFrame("Button", nil, mc.Tracking)
	mc.Tracking.Background = mc.Tracking.Background or mc.Tracking:CreateTexture(nil, "BACKGROUND")
	mc.IndicatorFrame = mc.IndicatorFrame or CreateFrame("Frame", nil, mc)
	mc.IndicatorFrame.MailFrame = mc.IndicatorFrame.MailFrame or CreateFrame("Frame", "MiniMapMailFrame", mc.IndicatorFrame)
	mc.IndicatorFrame.CraftingOrderFrame = mc.IndicatorFrame.CraftingOrderFrame or CreateFrame("Frame", nil, mc.IndicatorFrame)
	mc.InstanceDifficulty = mc.InstanceDifficulty or CreateFrame("Frame", nil, mc)
	mc.InstanceDifficulty.Default = mc.InstanceDifficulty.Default or CreateFrame("Frame", nil, mc.InstanceDifficulty)
	mc.InstanceDifficulty.Guild = mc.InstanceDifficulty.Guild or CreateFrame("Frame", nil, mc.InstanceDifficulty)
	mc.InstanceDifficulty.ChallengeMode = mc.InstanceDifficulty.ChallengeMode or CreateFrame("Frame", nil, mc.InstanceDifficulty)
	MinimapZoneText = MinimapZoneText or mc.ZoneTextButton:CreateFontString("MinimapZoneText", "OVERLAY", "GameFontNormalSmall")
	MinimapBackdrop = ensureFrame("Frame", "MinimapBackdrop", Minimap, 140, 140)
	MinimapCompassTexture = MinimapCompassTexture or MinimapBackdrop:CreateTexture("MinimapCompassTexture", "ARTWORK")
	GameTimeFrame = ensureFrame("Button", "GameTimeFrame", mc, 30, 30)
	TimeManagerClockButton = ensureFrame("Button", "TimeManagerClockButton", mc, 60, 24)
	TimeManagerClockTicker = TimeManagerClockTicker or TimeManagerClockButton:CreateFontString("TimeManagerClockTicker", "OVERLAY", "GameFontHighlightSmall")
	Minimap.ZoomIn = Minimap.ZoomIn or ensureFrame("Button", "MinimapZoomIn", Minimap, 24, 24)
	Minimap.ZoomOut = Minimap.ZoomOut or ensureFrame("Button", "MinimapZoomOut", Minimap, 24, 24)
	local acf = ensureFrame("Button", "AddonCompartmentFrame", mc, 20, 20)
	acf.Text = acf.Text or acf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	ExpansionLandingPageMinimapButton = ensureFrame("Button", "ExpansionLandingPageMinimapButton", mc, 36, 36)
	QueueStatusButton = ensureFrame("Button", "QueueStatusButton", UIParent, 36, 36)
	QueueStatusButton:Hide()
	QueueStatusFrame = ensureFrame("Frame", "QueueStatusFrame", UIParent, 240, 120)
	QueueStatusFrame:Hide()

	local bf = ensureFrame("Frame", "BuffFrame", UIParent, 300, 80)
	bf.AuraContainer = bf.AuraContainer or CreateFrame("AuraContainer", nil, bf)
	bf.CollapseAndExpandButton = bf.CollapseAndExpandButton or CreateFrame("CheckButton", nil, bf)
	local df = ensureFrame("Frame", "DebuffFrame", UIParent, 300, 80)
	df.AuraContainer = df.AuraContainer or CreateFrame("AuraContainer", nil, df)

	local mmc = ensureFrame("Frame", "MicroMenuContainer", UIParent, 280, 36)
	local mm = ensureFrame("Frame", "MicroMenu", mmc, 280, 36)
	MICRO_BUTTONS = MICRO_BUTTONS or {
		"CharacterMicroButton", "ProfessionMicroButton", "PlayerSpellsMicroButton",
		"AchievementMicroButton", "QuestLogMicroButton", "GuildMicroButton",
		"LFDMicroButton", "CollectionsMicroButton", "EJMicroButton",
		"StoreMicroButton", "MainMenuMicroButton",
	}
	for _, bname in ipairs(MICRO_BUTTONS) do
		local mb = ensureFrame("Button", bname, mm, 24, 32)
		mb.FlashBorder = mb.FlashBorder or mb:CreateTexture(nil, "OVERLAY")
		mb.FlashContent = mb.FlashContent or mb:CreateTexture(nil, "OVERLAY")
		mb.Background = mb.Background or mb:CreateTexture(nil, "BACKGROUND")
		mb.PushedBackground = mb.PushedBackground or mb:CreateTexture(nil, "BACKGROUND")
	end

	local bagsBar = ensureFrame("Frame", "BagsBar", UIParent, 200, 40)
	local bp = ensureFrame("CheckButton", "MainMenuBarBackpackButton", bagsBar, 36, 36)
	bp.icon = bp.icon or bp:CreateTexture(nil, "ARTWORK")
	bp.Count = bp.Count or bp:CreateFontString(nil, "OVERLAY", "NumberFont_Outline_Med")
	bp.SlotHighlightTexture = bp.SlotHighlightTexture or bp:CreateTexture(nil, "OVERLAY")
	for i = 0, 3 do
		local slot = ensureFrame("CheckButton", "CharacterBag" .. i .. "Slot", bagsBar, 30, 30)
		slot.icon = slot.icon or slot:CreateTexture(nil, "ARTWORK")
		slot.Count = slot.Count or slot:CreateFontString(nil, "OVERLAY", "NumberFont_Outline_Med")
		slot.SlotHighlightTexture = slot.SlotHighlightTexture or slot:CreateTexture(nil, "OVERLAY")
	end
	local rslot = ensureFrame("CheckButton", "CharacterReagentBag0Slot", bagsBar, 30, 30)
	rslot.icon = rslot.icon or rslot:CreateTexture(nil, "ARTWORK")
	ensureFrame("Button", "BagBarExpandToggle", bagsBar, 16, 30)

	local stbm = ensureFrame("Frame", "StatusTrackingBarManager", UIParent, 570, 20)
	stbm.bars = stbm.bars or {}
	stbm.UpdateBarsShown = stbm.UpdateBarsShown or function() end
	ensureFrame("Frame", "DurabilityFrame", UIParent, 60, 75):Hide()
	ensureFrame("Frame", "VehicleSeatIndicator", UIParent, 128, 128):Hide()
	local wt = ensureFrame("Frame", "UIWidgetTopCenterContainerFrame", UIParent, 200, 60)
	wt.widgetFrames = wt.widgetFrames or {}
	local wb = ensureFrame("Frame", "UIWidgetBelowMinimapContainerFrame", UIParent, 200, 60)
	wb.widgetFrames = wb.widgetFrames or {}
	local wp = ensureFrame("Frame", "UIWidgetPowerBarContainerFrame", UIParent, 200, 60)
	wp.widgetFrames = wp.widgetFrames or {}
	ensureFrame("Frame", "RaidWarningFrame", UIParent, 512, 48)
	ensureFrame("Frame", "RaidBossEmoteFrame", UIParent, 512, 48)
	ensureFrame("Frame", "ZoneTextFrame", UIParent, 512, 48)
	ensureFrame("Frame", "SubZoneTextFrame", UIParent, 512, 32)
	local af = ensureFrame("Frame", "AlertFrame", UIParent, 300, 100)
	af.alertFrameSubSystems = af.alertFrameSubSystems or {}
	af.AddAlertFrameSubSystem = af.AddAlertFrameSubSystem or function(self, sub) self.alertFrameSubSystems[#self.alertFrameSubSystems + 1] = sub end
	af.SetBaseAnchorFrame = af.SetBaseAnchorFrame or function(self, f) self._baseAnchor = f end
	af.ResetBaseAnchorFrame = af.ResetBaseAnchorFrame or function(self) self._baseAnchor = nil end
	af.UpdateAnchors = af.UpdateAnchors or function() end
	local csp = ensureFrame("Frame", "CharacterStatsPane", CharacterFrame or UIParent, 200, 360)
	csp.ItemLevelFrame = csp.ItemLevelFrame or CreateFrame("Frame", nil, csp)
	csp.ItemLevelFrame.Value = csp.ItemLevelFrame.Value or csp.ItemLevelFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	local ssf = ensureFrame("Frame", "StackSplitFrame", UIParent, 172, 96)
	ssf:Hide()
	ssf.OkayButton = ssf.OkayButton or CreateFrame("Button", "StackSplitOkayButton", ssf, "UIPanelButtonTemplate")
	ssf.CancelButton = ssf.CancelButton or CreateFrame("Button", "StackSplitCancelButton", ssf, "UIPanelButtonTemplate")
	ssf.LeftButton = ssf.LeftButton or CreateFrame("Button", "StackSplitLeftButton", ssf)
	ssf.RightButton = ssf.RightButton or CreateFrame("Button", "StackSplitRightButton", ssf)
	local bmd = ensureFrame("Frame", "BasicMessageDialog", UIParent, 320, 120)
	bmd:Hide()
	bmd.CloseButton = bmd.CloseButton or CreateFrame("Button", nil, bmd)
	ensureFrame("Button", "BasicMessageDialogButton", bmd, 110, 22)
	NavBar_AddButton = NavBar_AddButton or function() end
	ensureFrame("Frame", "BossBanner", UIParent, 240, 80):Hide()
	BossBanner_ConfigureLootFrame = BossBanner_ConfigureLootFrame or function() end
	UIWidgetTemplateStatusBarMixin = UIWidgetTemplateStatusBarMixin or { Setup = function() end }
	UIWidgetTemplateCaptureBarMixin = UIWidgetTemplateCaptureBarMixin or { Setup = function() end }
	ensureFrame("Frame", "BankPanel", UIParent, 500, 400):Hide()
	ensureFrame("Frame", "BankFrame", UIParent, 384, 512):Hide()
	NUM_CONTAINER_FRAMES = NUM_CONTAINER_FRAMES or 13
	for i = 1, NUM_CONTAINER_FRAMES do
		ensureFrame("Frame", "ContainerFrame" .. i, UIParent, 200, 200):Hide()
	end
	local ttkr = ensureFrame("Frame", "TimerTracker", UIParent, 200, 40)
	ttkr.timerList = ttkr.timerList or {}
	ToggleBag = ToggleBag or function() end
	ToggleBackpack = ToggleBackpack or function() end
	ToggleAllBags = ToggleAllBags or function() end
	CloseAllBags = CloseAllBags or function() end
	OpenAllBags = OpenAllBags or function() end
	ensureFrame("Frame", "TimeAlertFrame", UIParent, 300, 60):Hide()
	local tsf = ensureFrame("Frame", "TicketStatusFrame", UIParent, 200, 40)
	tsf:Hide()
	local tsfb = ensureFrame("Button", "TicketStatusFrameButton", tsf, 200, 40)
	tsfb.NineSlice = tsfb.NineSlice or CreateFrame("Frame", nil, tsfb)
	ensureFrame("Frame", "EventToastManagerFrame", UIParent, 400, 80):Hide()
	ensureFrame("Frame", "LossOfControlFrame", UIParent, 256, 58):Hide()
	local gf = ensureFrame("Button", "GhostFrame", UIParent, 130, 46)
	gf:Hide()
	GhostFrameLeft = GhostFrameLeft or gf:CreateTexture("GhostFrameLeft", "BACKGROUND")
	GhostFrameMiddle = GhostFrameMiddle or gf:CreateTexture("GhostFrameMiddle", "BACKGROUND")
	GhostFrameRight = GhostFrameRight or gf:CreateTexture("GhostFrameRight", "BACKGROUND")
	local gfc = ensureFrame("Frame", "GhostFrameContentsFrame", gf, 130, 46)
	GhostFrameContentsFrameText = GhostFrameContentsFrameText or gfc:CreateFontString("GhostFrameContentsFrameText", "OVERLAY", "GameFontNormal")
	GhostFrameContentsFrameIcon = GhostFrameContentsFrameIcon or gfc:CreateTexture("GhostFrameContentsFrameIcon", "ARTWORK")
	ensureFrame("Frame", "OpacityFrame", UIParent, 80, 180):Hide()
	local sdf = ensureFrame("Frame", "SideDressUpFrame", UIParent, 300, 400)
	sdf:Hide()
	SideDressUpFrameCloseButton = ensureFrame("Button", "SideDressUpFrameCloseButton", sdf, 24, 24)
	sdf.ResetButton = sdf.ResetButton or CreateFrame("Button", nil, sdf, "UIPanelButtonTemplate")
	sdf.BGTopLeft = sdf.BGTopLeft or sdf:CreateTexture(nil, "BACKGROUND")
	sdf.BGBottomLeft = sdf.BGBottomLeft or sdf:CreateTexture(nil, "BACKGROUND")
	sdf.ModelScene = sdf.ModelScene or CreateFrame("ModelScene", nil, sdf)
	sdf.ModelScene.ControlFrame = sdf.ModelScene.ControlFrame or CreateFrame("Frame", nil, sdf.ModelScene)
	ensureFrame("Frame", "PlayerPowerBarAlt", UIParent, 200, 40):Hide()
	local tfrm = ensureFrame("Frame", "TotemFrame", UIParent, 128, 36)
	tfrm:Hide()
	tfrm.totemPool = tfrm.totemPool or (CreateFramePool and CreateFramePool("Button", tfrm)) or { EnumerateActive = function() return function() end end }
	for i = 1, 4 do
		local tb = ensureFrame("Button", "TotemFrameTotem" .. i, tfrm, 32, 32)
		tb.Icon = tb.Icon or CreateFrame("Frame", nil, tb)
		tb.Icon.Texture = tb.Icon.Texture or tb.Icon:CreateTexture("TotemFrameTotem" .. i .. "IconTexture", "ARTWORK")
		tb.Icon.Cooldown = tb.Icon.Cooldown or CreateFrame("Cooldown", "TotemFrameTotem" .. i .. "IconCooldown", tb.Icon)
		tb.Duration = tb.Duration or tb:CreateFontString("TotemFrameTotem" .. i .. "Duration", "OVERLAY", "GameFontNormalSmall")
	end
	ensureFrame("Frame", "RuneFrame", UIParent, 130, 24):Hide()
	ensureFrame("Frame", "ComboPointPlayerFrame", UIParent, 126, 18):Hide()
	ensureFrame("Frame", "PaladinPowerBarFrame", UIParent, 136, 39):Hide()
	ensureFrame("Frame", "MageArcaneChargesFrame", UIParent, 126, 24):Hide()
	ensureFrame("Frame", "WarlockPowerFrame", UIParent, 110, 29):Hide()
	ensureFrame("Frame", "MonkHarmonyBarFrame", UIParent, 126, 24):Hide()
	ensureFrame("Frame", "MonkStaggerBar", UIParent, 110, 16):Hide()
	ensureFrame("Frame", "DruidComboPointBarFrame", UIParent, 126, 18):Hide()
	ensureFrame("Frame", "EssencePlayerFrame", UIParent, 140, 24):Hide()
	ensureFrame("Frame", "ArcheologyDigsiteProgressBar", UIParent, 200, 24):Hide()
	local lf = ensureFrame("Frame", "LootFrame", UIParent, 200, 240)
	lf:Hide()
	ensureFrame("Frame", "MasterLooterFrame", lf, 180, 120):Hide()
	ensureFrame("Frame", "GroupLootContainer", UIParent, 280, 100):Hide()
	ensureFrame("Frame", "BonusRollFrame", UIParent, 286, 76):Hide()
	local rcf = ensureFrame("Frame", "ReadyCheckFrame", UIParent, 320, 100)
	rcf:Hide()
	ReadyCheckFrameText = ReadyCheckFrameText or rcf:CreateFontString("ReadyCheckFrameText", "OVERLAY", "GameFontHighlight")
	ReadyCheckFrameYesButton = ensureFrame("Button", "ReadyCheckFrameYesButton", rcf, 110, 22)
	ReadyCheckFrameNoButton = ensureFrame("Button", "ReadyCheckFrameNoButton", rcf, 110, 22)
	ReadyCheckPortrait = ReadyCheckPortrait or rcf:CreateTexture("ReadyCheckPortrait", "ARTWORK")
	local rclf = ensureFrame("Frame", "ReadyCheckListenerFrame", rcf, 320, 100)
	rclf.TitleContainer = rclf.TitleContainer or CreateFrame("Frame", nil, rclf)
	rclf.TitleContainer.TitleText = rclf.TitleContainer.TitleText or rclf.TitleContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	rclf.CloseButton = rclf.CloseButton or CreateFrame("Button", nil, rclf)
	local rf = ensureFrame("Frame", "ReportFrame", UIParent, 340, 320)
	rf:Hide()
	rf.CloseButton = rf.CloseButton or CreateFrame("Button", nil, rf)
	rf.ReportingMajorCategoryDropdown = rf.ReportingMajorCategoryDropdown or CreateFrame("DropdownButton", nil, rf)
	rf.ReportButton = rf.ReportButton or CreateFrame("Button", nil, rf, "UIPanelButtonTemplate")
	rf.Comment = rf.Comment or CreateFrame("EditBox", nil, rf, "InputBoxTemplate")
	local gmf = ensureFrame("Frame", "GameMenuFrame", UIParent, 230, 360)
	gmf:Hide()
	gmf.Header = gmf.Header or CreateFrame("Frame", nil, gmf)
	gmf.Header.Text = gmf.Header.Text or gmf.Header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	gmf.InitButtons = gmf.InitButtons or function() end
	ensureFrame("Frame", "AutoCompleteBox", UIParent, 200, 120):Hide()
	ensureFrame("Frame", "LFGDungeonReadyPopup", UIParent, 306, 192):Hide()
	ensureFrame("Frame", "RolePollPopup", UIParent, 306, 190):Hide()
	ensureFrame("Frame", "WorldStateAlwaysUpFrame", UIParent, 200, 40)
	ensureFrame("Frame", "OrderHallCommandBar", UIParent, 1280, 26):Hide()
	local sef = ensureFrame("Frame", "ScriptErrorsFrame", UIParent, 480, 320)
	sef:Hide()
	sef.ScrollFrame = sef.ScrollFrame or CreateFrame("ScrollFrame", nil, sef, "UIPanelScrollFrameTemplate")
	sef.UpdateButtons = sef.UpdateButtons or function() end
	sef.DisplayMessageInternal = sef.DisplayMessageInternal or function() end

	-- WorldMapFrame & QuestScrollFrame structure
	local wmf = ensureFrame("Frame", "WorldMapFrame", UIParent, 992, 668)
	wmf:Hide()
	wmf.BlackoutFrame = wmf.BlackoutFrame or CreateFrame("Frame", nil, wmf)
	wmf.BlackoutFrame.Blackout = wmf.BlackoutFrame.Blackout or wmf.BlackoutFrame:CreateTexture(nil, "BACKGROUND")
	wmf.BorderFrame = wmf.BorderFrame or CreateFrame("Frame", nil, wmf)
	wmf.BorderFrame.TitleContainer = wmf.BorderFrame.TitleContainer or CreateFrame("Frame", nil, wmf.BorderFrame)
	wmf.BorderFrame.TitleContainer.TitleText = wmf.BorderFrame.TitleContainer.TitleText or wmf.BorderFrame.TitleContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	wmf.BorderFrame.MaximizeMinimizeFrame = wmf.BorderFrame.MaximizeMinimizeFrame or CreateFrame("Frame", nil, wmf.BorderFrame)
	wmf.BorderFrame.MaximizeMinimizeFrame.MaximizeButton = wmf.BorderFrame.MaximizeMinimizeFrame.MaximizeButton or CreateFrame("Button", nil, wmf.BorderFrame.MaximizeMinimizeFrame)
	wmf.BorderFrame.MaximizeMinimizeFrame.MinimizeButton = wmf.BorderFrame.MaximizeMinimizeFrame.MinimizeButton or CreateFrame("Button", nil, wmf.BorderFrame.MaximizeMinimizeFrame)
	wmf.BorderFrame.CloseButton = wmf.BorderFrame.CloseButton or CreateFrame("Button", nil, wmf.BorderFrame)
	wmf.BorderFrame.NineSlice = wmf.BorderFrame.NineSlice or CreateFrame("Frame", nil, wmf.BorderFrame)
	wmf.BorderFrame.Tutorial = wmf.BorderFrame.Tutorial or CreateFrame("Button", nil, wmf.BorderFrame)
	wmf.SidePanelToggle = wmf.SidePanelToggle or CreateFrame("Frame", nil, wmf)
	wmf.SidePanelToggle.CloseButton = wmf.SidePanelToggle.CloseButton or CreateFrame("Button", nil, wmf.SidePanelToggle)
	wmf.SidePanelToggle.OpenButton = wmf.SidePanelToggle.OpenButton or CreateFrame("Button", nil, wmf.SidePanelToggle)
	local wmfDD = CreateFrame("DropdownButton", nil, wmf)
	wmf.overlayFrames = wmf.overlayFrames or { wmfDD }
	wmf.NavBar = wmf.NavBar or CreateFrame("Frame", nil, wmf)
	wmf.NavBar.overlay = wmf.NavBar.overlay or CreateFrame("Frame", nil, wmf.NavBar)
	wmf.NavBar.home = wmf.NavBar.home or CreateFrame("Button", nil, wmf.NavBar)
	wmf.NavBar.homeButton = wmf.NavBar.homeButton or wmf.NavBar.home
	wmf.NavBar.homeButton.text = wmf.NavBar.homeButton.text or wmf.NavBar.homeButton:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	wmf.NavBar.overflowButton = wmf.NavBar.overflowButton or CreateFrame("Button", nil, wmf.NavBar)
	wmf.NavBar.navList = wmf.NavBar.navList or { wmf.NavBar.home }
	wmf.ScrollContainer = wmf.ScrollContainer or CreateFrame("ScrollFrame", nil, wmf)
	wmf.ScrollContainer.Child = wmf.ScrollContainer.Child or CreateFrame("Frame", nil, wmf.ScrollContainer)
	wmf.Maximize = wmf.Maximize or function(self) self._maximized = true end
	wmf.Minimize = wmf.Minimize or function(self) self._maximized = false end
	wmf.SynchronizeDisplayState = wmf.SynchronizeDisplayState or function() end
	wmf.UpdateMaximizedSize = wmf.UpdateMaximizedSize or function() end
	wmf.IsMaximized = wmf.IsMaximized or function(self) return self._maximized == true end
	local qmf = ensureFrame("Frame", "QuestMapFrame", wmf, 288, 520)
	qmf.VerticalSeparator = qmf.VerticalSeparator or qmf:CreateTexture(nil, "ARTWORK")
	qmf.QuestsFrame = qmf.QuestsFrame or CreateFrame("Frame", nil, qmf)
	qmf.QuestsFrame.CampaignOverview = qmf.QuestsFrame.CampaignOverview or CreateFrame("Frame", nil, qmf.QuestsFrame)
	qmf.QuestsFrame.CampaignOverview.ScrollFrame = qmf.QuestsFrame.CampaignOverview.ScrollFrame or CreateFrame("ScrollFrame", nil, qmf.QuestsFrame.CampaignOverview)
	qmf.QuestsFrame.CampaignOverview.ScrollFrame.ScrollBar = qmf.QuestsFrame.CampaignOverview.ScrollFrame.ScrollBar or CreateFrame("EventFrame", nil, qmf.QuestsFrame.CampaignOverview.ScrollFrame, "WowTrimScrollBar")
	qmf.QuestsFrame.CampaignOverview.BorderFrame = qmf.QuestsFrame.CampaignOverview.BorderFrame or CreateFrame("Frame", nil, qmf.QuestsFrame.CampaignOverview)
	qmf.DetailsFrame = qmf.DetailsFrame or CreateFrame("Frame", nil, qmf)
	qmf.DetailsFrame.Bg = qmf.DetailsFrame.Bg or qmf.DetailsFrame:CreateTexture(nil, "BACKGROUND")
	qmf.DetailsFrame.SealMaterialBG = qmf.DetailsFrame.SealMaterialBG or qmf.DetailsFrame:CreateTexture(nil, "BACKGROUND")
	qmf.DetailsFrame.RewardsFrameContainer = qmf.DetailsFrame.RewardsFrameContainer or CreateFrame("Frame", nil, qmf.DetailsFrame)
	qmf.DetailsFrame.RewardsFrameContainer.RewardsFrame = qmf.DetailsFrame.RewardsFrameContainer.RewardsFrame or CreateFrame("Frame", nil, qmf.DetailsFrame.RewardsFrameContainer)
	qmf.DetailsFrame.AbandonButton = qmf.DetailsFrame.AbandonButton or CreateFrame("Button", nil, qmf.DetailsFrame, "UIPanelButtonTemplate")
	qmf.DetailsFrame.ShareButton = qmf.DetailsFrame.ShareButton or CreateFrame("Button", nil, qmf.DetailsFrame, "UIPanelButtonTemplate")
	qmf.DetailsFrame.TrackButton = qmf.DetailsFrame.TrackButton or CreateFrame("Button", nil, qmf.DetailsFrame, "UIPanelButtonTemplate")
	qmf.DetailsFrame.BorderFrame = qmf.DetailsFrame.BorderFrame or CreateFrame("Frame", nil, qmf.DetailsFrame)
	qmf.DetailsFrame.BackFrame = qmf.DetailsFrame.BackFrame or CreateFrame("Frame", nil, qmf.DetailsFrame)
	qmf.DetailsFrame.BackFrame.BackButton = qmf.DetailsFrame.BackFrame.BackButton or CreateFrame("Button", nil, qmf.DetailsFrame.BackFrame, "UIPanelButtonTemplate")
	local qmdsf = ensureFrame("ScrollFrame", "QuestMapDetailsScrollFrame", qmf.DetailsFrame, 260, 420)
	qmdsf.ScrollBar = qmdsf.ScrollBar or CreateFrame("EventFrame", nil, qmdsf, "WowTrimScrollBar")
	local qsf = ensureFrame("ScrollFrame", "QuestScrollFrame", qmf, 260, 480)
	qsf.Contents = qsf.Contents or CreateFrame("Frame", nil, qsf)
	qsf.Contents.Separator = qsf.Contents.Separator or qsf.Contents:CreateTexture(nil, "ARTWORK")
	qsf.Contents.StoryHeader = qsf.Contents.StoryHeader or CreateFrame("Frame", nil, qsf.Contents)
	qsf.Contents.StoryHeader.Background = qsf.Contents.StoryHeader.Background or qsf.Contents.StoryHeader:CreateTexture(nil, "BACKGROUND")
	qsf.Contents.StoryHeader.Divider = qsf.Contents.StoryHeader.Divider or qsf.Contents.StoryHeader:CreateTexture(nil, "ARTWORK")
	qsf.Contents.StoryHeader.HighlightTexture = qsf.Contents.StoryHeader.HighlightTexture or qsf.Contents.StoryHeader:CreateTexture(nil, "HIGHLIGHT")
	qsf.Edge = qsf.Edge or qsf:CreateTexture(nil, "BORDER")
	qsf.BorderFrame = qsf.BorderFrame or CreateFrame("Frame", nil, qsf)
	qsf.Background = qsf.Background or qsf:CreateTexture(nil, "BACKGROUND")
	qsf.Center = qsf.Center or qsf:CreateTexture(nil, "BACKGROUND")
	qsf.SearchBox = qsf.SearchBox or CreateFrame("EditBox", nil, qsf, "SearchBoxTemplate")
	qsf.ScrollBar = qsf.ScrollBar or CreateFrame("EventFrame", nil, qsf, "WowTrimScrollBar")
	qsf.StoryTooltip = qsf.StoryTooltip or CreateFrame("GameTooltip", "QuestScrollFrameStoryTooltip", UIParent)
	qsf.StoryTooltip:Hide()
	qsf.CampaignTooltip = qsf.CampaignTooltip or CreateFrame("GameTooltip", "QuestScrollFrameCampaignTooltip", UIParent)
	qsf.CampaignTooltip:Hide()
	ensureFrame("Frame", "QuestLogCount", qmf, 100, 20)
	qmf.QuestSessionManagement = qmf.QuestSessionManagement or CreateFrame("Frame", nil, qmf)
	qmf.QuestSessionManagement.ExecuteSessionCommand = qmf.QuestSessionManagement.ExecuteSessionCommand or CreateFrame("Button", nil, qmf.QuestSessionManagement)
	qmf.QuestSessionManagement.UpdateExecuteCommandAtlases = qmf.QuestSessionManagement.UpdateExecuteCommandAtlases or function() end
	QuestSessionManager = QuestSessionManager or { NotifyDialogShow = function() end }
	QuestLogQuests_Update = QuestLogQuests_Update or function() end
	QuestInfo_Display = QuestInfo_Display or function() end
	qmf.MapLegend = qmf.MapLegend or CreateFrame("Frame", nil, qmf)
	qmf.MapLegend.TitleText = qmf.MapLegend.TitleText or qmf.MapLegend:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	qmf.MapLegend.ScrollFrame = qmf.MapLegend.ScrollFrame or CreateFrame("ScrollFrame", nil, qmf.MapLegend)
	qmf.MapLegend.ScrollFrame.ScrollBar = qmf.MapLegend.ScrollFrame.ScrollBar or CreateFrame("EventFrame", nil, qmf.MapLegend.ScrollFrame, "WowTrimScrollBar")
	qmf.MapLegend.ScrollFrame.Background = qmf.MapLegend.ScrollFrame.Background or qmf.MapLegend.ScrollFrame:CreateTexture(nil, "BACKGROUND")
	qmf.MapLegend.ScrollFrame.Center = qmf.MapLegend.ScrollFrame.Center or qmf.MapLegend.ScrollFrame:CreateTexture(nil, "BACKGROUND")
	qmf.MapLegend.BorderFrame = qmf.MapLegend.BorderFrame or CreateFrame("Frame", nil, qmf.MapLegend)
	for _, tkey in ipairs({ "QuestsTab", "EventsTab", "MapLegendTab" }) do
		local qtab = qmf[tkey] or CreateFrame("Button", nil, qmf)
		qtab.Icon = qtab.Icon or qtab:CreateTexture(nil, "ARTWORK")
		qtab.Background = qtab.Background or qtab:CreateTexture(nil, "BACKGROUND")
		qtab.TabGlow = qtab.TabGlow or qtab:CreateTexture(nil, "OVERLAY")
		qtab.SelectedTexture = qtab.SelectedTexture or qtab:CreateTexture(nil, "ARTWORK")
		qtab.HighlightTexture = qtab.HighlightTexture or qtab:CreateTexture(nil, "HIGHLIGHT")
		qmf[tkey] = qtab
	end
	qmf.EventsFrame = qmf.EventsFrame or CreateFrame("Frame", nil, qmf)
	qmf.EventsFrame.TitleText = qmf.EventsFrame.TitleText or qmf.EventsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	qmf.EventsFrame.BorderFrame = qmf.EventsFrame.BorderFrame or CreateFrame("Frame", nil, qmf.EventsFrame)
	qmf.EventsFrame.ScrollBox = ensureScrollBox(qmf.EventsFrame, qmf.EventsFrame.ScrollBox)
	qmf.EventsFrame.ScrollBox.Background = qmf.EventsFrame.ScrollBox.Background or qmf.EventsFrame.ScrollBox:CreateTexture(nil, "BACKGROUND")
	qmf.EventsFrame.ScrollBox.Center = qmf.EventsFrame.ScrollBox.Center or qmf.EventsFrame.ScrollBox:CreateTexture(nil, "BACKGROUND")
	qmf.EventsFrame.ScrollBar = qmf.EventsFrame.ScrollBar or CreateFrame("EventFrame", nil, qmf.EventsFrame, "WowTrimScrollBar")

	-- ColorPickerFrame (Modern 10.2.5+ / Forever 1.60.1 structure)
	local cpf = ensureFrame("Frame", "ColorPickerFrame", UIParent, 365, 240)
	cpf:Hide()
	cpf.Border = cpf.Border or CreateFrame("Frame", nil, cpf)
	cpf.Header = cpf.Header or CreateFrame("Frame", "ColorPickerFrameHeader", cpf)
	cpf.Header.Text = cpf.Header.Text or cpf.Header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	cpf.Content = cpf.Content or CreateFrame("Frame", nil, cpf)
	cpf.Content.ColorPicker = cpf.Content.ColorPicker or CreateFrame("ColorSelect", nil, cpf.Content)
	cpf.Content.ColorPicker.Alpha = cpf.Content.ColorPicker.Alpha or cpf.Content.ColorPicker:CreateTexture(nil, "ARTWORK")
	cpf.Content.AlphaBackground = cpf.Content.AlphaBackground or cpf.Content:CreateTexture(nil, "BACKGROUND")
	cpf.Content.ColorSwatchCurrent = cpf.Content.ColorSwatchCurrent or cpf.Content:CreateTexture(nil, "ARTWORK")
	cpf.Content.ColorSwatchOriginal = cpf.Content.ColorSwatchOriginal or cpf.Content:CreateTexture(nil, "ARTWORK")
	cpf.Content.HexBox = cpf.Content.HexBox or CreateFrame("EditBox", nil, cpf.Content, "InputBoxTemplate")
	cpf.Content.HexBox.Hash = cpf.Content.HexBox.Hash or cpf.Content.HexBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	cpf.Content.ARGBText = cpf.Content.ARGBText or cpf.Content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	cpf.Footer = cpf.Footer or CreateFrame("Frame", nil, cpf)
	cpf.Footer.OkayButton = cpf.Footer.OkayButton or CreateFrame("Button", "ColorPickerOkayButton", cpf.Footer, "UIPanelButtonTemplate")
	cpf.Footer.CancelButton = cpf.Footer.CancelButton or CreateFrame("Button", "ColorPickerCancelButton", cpf.Footer, "UIPanelButtonTemplate")
	cpf.GetColorRGB = function(self) return self.Content.ColorPicker:GetColorRGB() end
	cpf.SetColorRGB = function(self, r, g, b) return self.Content.ColorPicker:SetColorRGB(r, g, b) end
	cpf.GetColorAlpha = function(self) return self._alpha or 1 end
	cpf.SetColorAlpha = function(self, a) self._alpha = tonumber(a) or 1 end
	cpf.SetupColorPickerAndShow = cpf.SetupColorPickerAndShow or function(self) self:Show() end

	-- Friends / Social frames
	local frf = ensureFrame("Frame", "FriendsFrame", UIParent, 338, 424)
	frf:Hide()
	frf.TitleContainer = frf.TitleContainer or CreateFrame("Frame", nil, frf)
	frf.TitleContainer.TitleText = frf.TitleContainer.TitleText or frf.TitleContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	frf.CloseButton = frf.CloseButton or CreateFrame("Button", "FriendsFrameCloseButton", frf)
	FriendsFrameIcon = FriendsFrameIcon or frf:CreateTexture("FriendsFrameIcon", "ARTWORK")
	FriendsFrameStatusDropdown = ensureFrame("DropdownButton", "FriendsFrameStatusDropdown", frf, 70, 24)
	local fbn = ensureFrame("Frame", "FriendsFrameBattlenetFrame", frf, 260, 32)
	fbn.ContactsMenuButton = fbn.ContactsMenuButton or CreateFrame("Button", nil, fbn)
	fbn.UnavailableInfoFrame = fbn.UnavailableInfoFrame or CreateFrame("Frame", nil, fbn)
	fbn.UnavailableInfoFrame.Bg = fbn.UnavailableInfoFrame.Bg or fbn.UnavailableInfoFrame:CreateTexture(nil, "BACKGROUND")
	fbn.UnavailableInfoFrame:Hide()
	fbn.BroadcastFrame = fbn.BroadcastFrame or CreateFrame("Frame", nil, fbn)
	fbn.BroadcastFrame.ToggleFrame = fbn.BroadcastFrame.ToggleFrame or function(self) self:SetShown(not self:IsShown()) end
	fbn.BroadcastFrame.UpdateButton = fbn.BroadcastFrame.UpdateButton or CreateFrame("Button", nil, fbn.BroadcastFrame, "UIPanelButtonTemplate")
	fbn.BroadcastFrame.CancelButton = fbn.BroadcastFrame.CancelButton or CreateFrame("Button", nil, fbn.BroadcastFrame, "UIPanelButtonTemplate")
	fbn.BroadcastFrame.EditBox = fbn.BroadcastFrame.EditBox or CreateFrame("EditBox", nil, fbn.BroadcastFrame, "InputBoxTemplate")
	fbn.BroadcastFrame.EditBox.PromptText = fbn.BroadcastFrame.EditBox.PromptText or fbn.BroadcastFrame.EditBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	for _, bkey in ipairs({ "BottomBorder", "BottomLeftBorder", "BottomRightBorder", "LeftBorder", "MiddleBorder", "RightBorder", "TopBorder", "TopLeftBorder", "TopRightBorder" }) do
		fbn.BroadcastFrame.EditBox[bkey] = fbn.BroadcastFrame.EditBox[bkey] or fbn.BroadcastFrame.EditBox:CreateTexture(nil, "BORDER")
	end
	fbn.BroadcastFrame:Hide()
	local aff = ensureFrame("Frame", "AddFriendFrame", UIParent, 384, 240)
	aff:Hide()
	aff.CloseButton = aff.CloseButton or CreateFrame("Button", nil, aff)
	ensureFrame("EditBox", "AddFriendNameEditBox", aff, 260, 24)
	local afif = ensureFrame("Frame", "AddFriendInfoFrame", aff, 360, 120)
	afif.OkayButton = afif.OkayButton or CreateFrame("Button", nil, afif, "UIPanelButtonTemplate")
	frf.IgnoreListWindow = frf.IgnoreListWindow or CreateFrame("Frame", nil, frf)
	frf.IgnoreListWindow:Hide()
	frf.IgnoreListWindow.ScrollBar = frf.IgnoreListWindow.ScrollBar or CreateFrame("EventFrame", nil, frf.IgnoreListWindow, "WowTrimScrollBar")
	frf.IgnoreListWindow.UnignorePlayerButton = frf.IgnoreListWindow.UnignorePlayerButton or CreateFrame("Button", nil, frf.IgnoreListWindow, "UIPanelButtonTemplate")
	frf.IgnoreListWindow.CloseButton = frf.IgnoreListWindow.CloseButton or CreateFrame("Button", nil, frf.IgnoreListWindow)
	FriendsFrame_UpdateFriendButton = FriendsFrame_UpdateFriendButton or function() end
	FriendsFrame_UpdateFriendInviteButton = FriendsFrame_UpdateFriendInviteButton or function() end
	FriendsFrame_UpdateFriendInviteHeaderButton = FriendsFrame_UpdateFriendInviteHeaderButton or function() end
	for _, bname in ipairs({ "FriendsFrameAddFriendButton", "FriendsFrameSendMessageButton", "AddFriendEntryFrameAcceptButton", "AddFriendEntryFrameCancelButton", "WhoFrameWhoButton", "WhoFrameAddFriendButton", "WhoFrameGroupInviteButton", "FriendsFrameIgnorePlayerButton", "FriendsFrameUnsquelchButton" }) do
		ensureFrame("Button", bname, frf, 110, 22)
	end
	local flf = ensureFrame("Frame", "FriendsListFrame", frf, 320, 360)
	flf.ScrollBox = ensureScrollBox(flf, flf.ScrollBox)
	flf.ScrollBar = flf.ScrollBar or CreateFrame("EventFrame", nil, flf, "WowTrimScrollBar")
	local raf = ensureFrame("Frame", "RecentAlliesFrame", frf, 320, 360)
	raf.List = raf.List or CreateFrame("Frame", nil, raf)
	raf.List.ScrollBox = ensureScrollBox(raf.List, raf.List.ScrollBox)
	raf.List.ScrollBar = raf.List.ScrollBar or CreateFrame("EventFrame", nil, raf.List, "WowTrimScrollBar")
	local fff = ensureFrame("Frame", "FriendsFriendsFrame", UIParent, 314, 345)
	fff:Hide()
	fff.ScrollFrameBorder = fff.ScrollFrameBorder or CreateFrame("Frame", nil, fff)
	fff.SendRequestButton = fff.SendRequestButton or CreateFrame("Button", nil, fff, "UIPanelButtonTemplate")
	fff.CloseButton = fff.CloseButton or CreateFrame("Button", nil, fff, "UIPanelButtonTemplate")
	ensureFrame("DropdownButton", "FriendsFriendsFrameDropdown", fff, 150, 24)
	fff.ScrollBox = ensureScrollBox(fff, fff.ScrollBox)
	fff.ScrollBar = fff.ScrollBar or CreateFrame("EventFrame", nil, fff, "WowTrimScrollBar")
	local fth = ensureFrame("Frame", "FriendsTabHeader", frf, 320, 32)
	fth.TabSystem = fth.TabSystem or CreateFrame("Frame", nil, fth)
	local qjf = ensureFrame("Frame", "QuickJoinFrame", frf, 320, 360)
	qjf.ScrollBox = ensureScrollBox(qjf, qjf.ScrollBox)
	qjf.ScrollBar = qjf.ScrollBar or CreateFrame("EventFrame", nil, qjf, "WowTrimScrollBar")
	qjf.JoinQueueButton = qjf.JoinQueueButton or CreateFrame("Button", nil, qjf, "UIPanelButtonTemplate")
	local qjrs = ensureFrame("Frame", "QuickJoinRoleSelectionFrame", UIParent, 240, 160)
	qjrs:Hide()
	qjrs.AcceptButton = qjrs.AcceptButton or CreateFrame("Button", nil, qjrs, "UIPanelButtonTemplate")
	qjrs.CancelButton = qjrs.CancelButton or CreateFrame("Button", nil, qjrs, "UIPanelButtonTemplate")
	qjrs.CloseButton = qjrs.CloseButton or CreateFrame("Button", nil, qjrs)
	for _, rkey in ipairs({ "RoleButtonTank", "RoleButtonHealer", "RoleButtonDPS" }) do
		qjrs[rkey] = qjrs[rkey] or CreateFrame("Button", nil, qjrs)
		qjrs[rkey].CheckButton = qjrs[rkey].CheckButton or CreateFrame("CheckButton", nil, qjrs[rkey])
	end
	local rafrm = ensureFrame("Frame", "RecruitAFriendFrame", frf, 320, 360)
	rafrm:Hide()
	rafrm.RecruitmentButton = rafrm.RecruitmentButton or CreateFrame("Button", nil, rafrm, "UIPanelButtonTemplate")
	rafrm.ShowSplashScreen = rafrm.ShowSplashScreen or function() end
	rafrm.SplashFrame = rafrm.SplashFrame or CreateFrame("Frame", nil, rafrm)
	rafrm.SplashFrame.OKButton = rafrm.SplashFrame.OKButton or CreateFrame("Button", nil, rafrm.SplashFrame, "UIPanelButtonTemplate")
	rafrm.SplashFrame.Description = rafrm.SplashFrame.Description or rafrm.SplashFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	rafrm.SplashFrame.Background = rafrm.SplashFrame.Background or rafrm.SplashFrame:CreateTexture(nil, "BACKGROUND")
	rafrm.SplashFrame.PictureFrame = rafrm.SplashFrame.PictureFrame or rafrm.SplashFrame:CreateTexture(nil, "ARTWORK")
	rafrm.SplashFrame.Bracket_TopLeft = rafrm.SplashFrame.Bracket_TopLeft or rafrm.SplashFrame:CreateTexture(nil, "ARTWORK")
	rafrm.SplashFrame.Bracket_TopRight = rafrm.SplashFrame.Bracket_TopRight or rafrm.SplashFrame:CreateTexture(nil, "ARTWORK")
	rafrm.SplashFrame.Bracket_BottomLeft = rafrm.SplashFrame.Bracket_BottomLeft or rafrm.SplashFrame:CreateTexture(nil, "ARTWORK")
	rafrm.SplashFrame.Bracket_BottomRight = rafrm.SplashFrame.Bracket_BottomRight or rafrm.SplashFrame:CreateTexture(nil, "ARTWORK")
	rafrm.SplashFrame.PictureFrame_Bracket_TopLeft = rafrm.SplashFrame.PictureFrame_Bracket_TopLeft or rafrm.SplashFrame:CreateTexture(nil, "ARTWORK")
	rafrm.SplashFrame.PictureFrame_Bracket_TopRight = rafrm.SplashFrame.PictureFrame_Bracket_TopRight or rafrm.SplashFrame:CreateTexture(nil, "ARTWORK")
	rafrm.SplashFrame.PictureFrame_Bracket_BottomLeft = rafrm.SplashFrame.PictureFrame_Bracket_BottomLeft or rafrm.SplashFrame:CreateTexture(nil, "ARTWORK")
	rafrm.SplashFrame.PictureFrame_Bracket_BottomRight = rafrm.SplashFrame.PictureFrame_Bracket_BottomRight or rafrm.SplashFrame:CreateTexture(nil, "ARTWORK")
	rafrm.RewardClaiming = rafrm.RewardClaiming or CreateFrame("Frame", nil, rafrm)
	rafrm.RewardClaiming.Background = rafrm.RewardClaiming.Background or rafrm.RewardClaiming:CreateTexture(nil, "BACKGROUND")
	rafrm.RewardClaiming.Watermark = rafrm.RewardClaiming.Watermark or rafrm.RewardClaiming:CreateTexture(nil, "ARTWORK")
	rafrm.RewardClaiming.ClaimOrViewRewardButton = rafrm.RewardClaiming.ClaimOrViewRewardButton or CreateFrame("Button", nil, rafrm.RewardClaiming, "UIPanelButtonTemplate")
	local nr = rafrm.RewardClaiming.NextRewardButton or CreateFrame("Button", nil, rafrm.RewardClaiming)
	nr.Icon = nr.Icon or nr:CreateTexture(nil, "ARTWORK")
	nr.CircleMask = nr.CircleMask or nr:CreateMaskTexture(nil, "ARTWORK")
	nr.IconBorder = nr.IconBorder or nr:CreateTexture(nil, "OVERLAY")
	nr.IconOverlay = nr.IconOverlay or nr:CreateTexture(nil, "OVERLAY")
	rafrm.RewardClaiming.NextRewardButton = nr
	rafrm.RecruitList = rafrm.RecruitList or CreateFrame("Frame", nil, rafrm)
	rafrm.RecruitList.Header = rafrm.RecruitList.Header or CreateFrame("Frame", nil, rafrm.RecruitList)
	rafrm.RecruitList.ScrollFrameInset = rafrm.RecruitList.ScrollFrameInset or CreateFrame("Frame", nil, rafrm.RecruitList)
	rafrm.RecruitList.ScrollBar = rafrm.RecruitList.ScrollBar or CreateFrame("EventFrame", nil, rafrm.RecruitList, "WowTrimScrollBar")
	local rrec = ensureFrame("Frame", "RecruitAFriendRecruitmentFrame", UIParent, 400, 220)
	rrec:Hide()
	rrec.EditBox = rrec.EditBox or CreateFrame("EditBox", nil, rrec, "InputBoxTemplate")
	rrec.GenerateOrCopyLinkButton = rrec.GenerateOrCopyLinkButton or CreateFrame("Button", nil, rrec, "UIPanelButtonTemplate")
	rrec.CloseButton = rrec.CloseButton or CreateFrame("Button", nil, rrec)
	local rrew = ensureFrame("Frame", "RecruitAFriendRewardsFrame", UIParent, 400, 320)
	rrew:Hide()
	rrew.Background = rrew.Background or rrew:CreateTexture(nil, "BACKGROUND")
	rrew.Watermark = rrew.Watermark or rrew:CreateTexture(nil, "ARTWORK")
	rrew.CloseButton = rrew.CloseButton or CreateFrame("Button", nil, rrew)
	rrew.UpdateRewards = rrew.UpdateRewards or function() end
	rrew.rewardTabPool = rrew.rewardTabPool or (CreateFramePool and CreateFramePool("Button", rrew)) or { EnumerateActive = function() return function() end end }
	rrew.rewardPool = rrew.rewardPool or (CreateFramePool and CreateFramePool("Frame", rrew)) or { EnumerateActive = function() return function() end end }

	-- SocialUIFrame (Forever 1.60.1 / 12.x modern SocialUI)
	BNET_BACKGROUND_COLOR = BNET_BACKGROUND_COLOR or CreateColor(0.0, 0.44, 0.87, 0.35)
	local suif = ensureFrame("Frame", "SocialUIFrame", UIParent, 400, 520)
	suif:Hide()
	suif.TitleContainer = suif.TitleContainer or CreateFrame("Frame", nil, suif)
	suif.TitleContainer.TitleText = suif.TitleContainer.TitleText or suif.TitleContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	suif.CloseButton = suif.CloseButton or CreateFrame("Button", nil, suif)
	suif.RefreshTabs = suif.RefreshTabs or function() end
	suif.availableTabData = suif.availableTabData or {}
	suif.GetTabByType = suif.GetTabByType or function() return nil end
	suif.BattleNetBar = suif.BattleNetBar or CreateFrame("Frame", nil, suif)
	local sbc = suif.BattleNetBar.ControlsContainer or CreateFrame("Frame", nil, suif.BattleNetBar)
	suif.BattleNetBar.ControlsContainer = sbc
	sbc.OnlineStatusDropdown = sbc.OnlineStatusDropdown or CreateFrame("DropdownButton", nil, sbc)
	sbc.BattleNetMenuButton = sbc.BattleNetMenuButton or CreateFrame("Button", nil, sbc)
	sbc.PersonalBattleTagDisplay = sbc.PersonalBattleTagDisplay or CreateFrame("Frame", nil, sbc)
	sbc.BattleNetBackground = sbc.BattleNetBackground or sbc:CreateTexture(nil, "BACKGROUND")
	suif.BattleNetUnavailableNoticeFrame = suif.BattleNetUnavailableNoticeFrame or CreateFrame("Frame", nil, suif)
	suif.BattleNetUnavailableNoticeFrame:Hide()
	local sbb = suif.BattleNetBroadcastFrame or CreateFrame("Frame", nil, suif)
	suif.BattleNetBroadcastFrame = sbb
	sbb:Hide()
	sbb.EditBox = sbb.EditBox or CreateFrame("EditBox", nil, sbb, "InputBoxTemplate")
	for _, bkey in ipairs({ "BottomBorder", "BottomLeftBorder", "BottomRightBorder", "LeftBorder", "MiddleBorder", "RightBorder", "TopBorder", "TopLeftBorder", "TopRightBorder" }) do
		sbb.EditBox[bkey] = sbb.EditBox[bkey] or sbb.EditBox:CreateTexture(nil, "BORDER")
	end
	sbb.UpdateButton = sbb.UpdateButton or CreateFrame("Button", nil, sbb, "UIPanelButtonTemplate")
	sbb.CancelButton = sbb.CancelButton or CreateFrame("Button", nil, sbb, "UIPanelButtonTemplate")
	local sil = suif.IgnoreListFrame or CreateFrame("Frame", nil, suif)
	suif.IgnoreListFrame = sil
	sil:Hide()
	sil.ScrollBar = sil.ScrollBar or CreateFrame("EventFrame", nil, sil, "WowTrimScrollBar")
	sil.BlockButton = sil.BlockButton or CreateFrame("Button", nil, sil, "UIPanelButtonTemplate")
	sil.UnblockButton = sil.UnblockButton or CreateFrame("Button", nil, sil, "UIPanelButtonTemplate")
	for _, ckey in ipairs({ "FriendsList", "RecentAlliesList", "QuickJoinFrame", "FriendRequestsList", "RecruitAFriendFrame" }) do
		local cf = suif[ckey] or CreateFrame("Frame", nil, suif)
		suif[ckey] = cf
		cf.ActionButton = cf.ActionButton or CreateFrame("Button", nil, cf, "UIPanelButtonTemplate")
		cf.ScrollBar = cf.ScrollBar or CreateFrame("EventFrame", nil, cf, "WowTrimScrollBar")
		cf.ScrollBox = ensureScrollBox(cf, cf.ScrollBox)
		cf.FilterBar = cf.FilterBar or CreateFrame("Frame", nil, cf)
		cf.FilterBar.SearchBar = cf.FilterBar.SearchBar or CreateFrame("EditBox", nil, cf.FilterBar, "InputBoxTemplate")
		cf.FilterBar.SearchFilterDropdown = cf.FilterBar.SearchFilterDropdown or CreateFrame("Button", nil, cf.FilterBar)
		cf.FilterBar.SearchFilterDropdown.ResetButton = cf.FilterBar.SearchFilterDropdown.ResetButton or CreateFrame("Button", nil, cf.FilterBar.SearchFilterDropdown)
	end
	local srw = suif.FriendRequestsList.RealIDWarning or CreateFrame("Frame", nil, suif.FriendRequestsList)
	suif.FriendRequestsList.RealIDWarning = srw
	srw.ContinueButton = srw.ContinueButton or CreateFrame("Button", nil, srw, "UIPanelButtonTemplate")
	srw.ScrollBar = srw.ScrollBar or CreateFrame("EventFrame", nil, srw, "WowTrimScrollBar")
	local sraf = suif.RecruitAFriendFrame
	sraf.RewardClaiming = sraf.RewardClaiming or CreateFrame("Frame", nil, sraf)
	sraf.RewardClaiming.Background = sraf.RewardClaiming.Background or sraf.RewardClaiming:CreateTexture(nil, "BACKGROUND")
	sraf.RewardClaiming.Watermark = sraf.RewardClaiming.Watermark or sraf.RewardClaiming:CreateTexture(nil, "ARTWORK")
	sraf.RewardClaiming.ClaimOrViewRewardButton = sraf.RewardClaiming.ClaimOrViewRewardButton or CreateFrame("Button", nil, sraf.RewardClaiming, "UIPanelButtonTemplate")
	local snr = sraf.RewardClaiming.NextRewardButton or CreateFrame("Button", nil, sraf.RewardClaiming)
	snr.Icon = snr.Icon or snr:CreateTexture(nil, "ARTWORK")
	snr.CircleMask = snr.CircleMask or snr:CreateMaskTexture(nil, "ARTWORK")
	snr.IconBorder = snr.IconBorder or snr:CreateTexture(nil, "OVERLAY")
	snr.IconOverlay = snr.IconOverlay or snr:CreateTexture(nil, "OVERLAY")
	sraf.RewardClaiming.NextRewardButton = snr
	sraf.NoRecruitsScrollBar = sraf.NoRecruitsScrollBar or CreateFrame("EventFrame", nil, sraf, "WowTrimScrollBar")
	local srf = suif.RaidFrame or CreateFrame("Frame", nil, suif)
	suif.RaidFrame = srf
	srf.AllAssistCheckButton = srf.AllAssistCheckButton or CreateFrame("CheckButton", nil, srf)
	srf.AllAssistCheckButton.Icon = srf.AllAssistCheckButton.Icon or srf.AllAssistCheckButton:CreateTexture(nil, "ARTWORK")
	srf.RaidInfoButton = srf.RaidInfoButton or CreateFrame("Button", nil, srf, "UIPanelButtonTemplate")
	srf.ConvertToRaidButton = srf.ConvertToRaidButton or CreateFrame("Button", nil, srf, "UIPanelButtonTemplate")
	srf.UpdateContents = srf.UpdateContents or function() end
	srf.groups = srf.groups or {}
	srf.players = srf.players or {}
	local sri = suif.RaidInfoFrame or CreateFrame("Frame", nil, suif)
	suif.RaidInfoFrame = sri
	sri:Hide()
	sri.CloseButton = sri.CloseButton or CreateFrame("Button", nil, sri)
	sri.ScrollBar = sri.ScrollBar or CreateFrame("EventFrame", nil, sri, "WowTrimScrollBar")
	sri.ExtendButton = sri.ExtendButton or CreateFrame("Button", nil, sri, "UIPanelButtonTemplate")
	ensureFrame("Frame", "EditModeManagerFrame", UIParent, 460, 520):Hide()
	EditModeManagerFrame.IsEditModeActive = EditModeManagerFrame.IsEditModeActive or function() return false end
	EditModeManagerFrame.UseRaidStylePartyFrames = EditModeManagerFrame.UseRaidStylePartyFrames or function() return false end
	EditModeManagerFrame.GetActiveLayoutInfo = EditModeManagerFrame.GetActiveLayoutInfo or function() return { layoutName = "Modern", layoutType = 0 } end
	EditModeManagerFrame.RegisterSystemFrame = EditModeManagerFrame.RegisterSystemFrame or function() end
	EditModeManagerFrame.UpdateLayoutInfo = EditModeManagerFrame.UpdateLayoutInfo or function() end
	HelpTip = HelpTip or {
		framePool = (CreateFramePool and CreateFramePool("Frame", UIParent)) or { EnumerateActive = function() return function() end end },
		Show = function() return false end,
		Hide = function() end,
		HideAll = function() end,
		HideAllSystem = function() end,
		Acknowledge = function() end,
		AcknowledgeSystem = function() end,
		IsShowing = function() return false end,
		IsShowingAny = function() return false end,
		IsShowingAnyInSystem = function() return false end,
	}

	-- Tooltips & StatusBars
	for _, ttName in ipairs({ "GameTooltip", "ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2", "ItemRefShoppingTooltip1", "ItemRefShoppingTooltip2", "EmbeddedItemTooltip", "BattlePetTooltip", "FloatingBattlePetTooltip", "WorldMapTooltip", "QuickKeybindTooltip", "GameSmallHeaderTooltip" }) do
		local tt = ensureFrame("GameTooltip", ttName, UIParent, 240, 120)
		tt:Hide()
		tt.NineSlice = tt.NineSlice or CreateFrame("Frame", nil, tt)
		tt.StatusBar = tt.StatusBar or CreateFrame("StatusBar", ttName .. "StatusBar", tt)
		if ttName == "GameTooltip" then
			GameTooltipStatusBar = tt.StatusBar
			GameTooltipStatusBar.UpdateUnitHealth = GameTooltipStatusBar.UpdateUnitHealth or function() end
			tt.SetCurrencyByID = tt.SetCurrencyByID or function() end
			tt.SetToyByItemID = tt.SetToyByItemID or function() end
			tt.SetCurrencyToken = tt.SetCurrencyToken or function() end
			tt.SetBackpackToken = tt.SetBackpackToken or function() end
			GameTooltipTextLeft1 = tt:CreateFontString("GameTooltipTextLeft1", "OVERLAY", "GameTooltipHeaderText")
			GameTooltipTextRight1 = tt:CreateFontString("GameTooltipTextRight1", "OVERLAY", "GameTooltipHeaderText")
			tt.ItemTooltip = tt.ItemTooltip or CreateFrame("Frame", nil, tt)
			tt.ItemTooltip.Icon = tt.ItemTooltip.Icon or tt.ItemTooltip:CreateTexture(nil, "ARTWORK")
			tt.ItemTooltip.IconBorder = tt.ItemTooltip.IconBorder or tt.ItemTooltip:CreateTexture(nil, "OVERLAY")
			tt.ItemTooltip.Count = tt.ItemTooltip.Count or tt.ItemTooltip:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
		elseif ttName == "ItemRefTooltip" then
			tt.CloseButton = tt.CloseButton or CreateFrame("Button", "ItemRefCloseButton", tt)
		elseif ttName == "EmbeddedItemTooltip" then
			tt.ItemTooltip = tt.ItemTooltip or CreateFrame("Frame", nil, tt)
			tt.ItemTooltip.Icon = tt.ItemTooltip.Icon or tt.ItemTooltip:CreateTexture(nil, "ARTWORK")
			tt.ItemTooltip.IconBorder = tt.ItemTooltip.IconBorder or tt.ItemTooltip:CreateTexture(nil, "OVERLAY")
			tt.ItemTooltip.Count = tt.ItemTooltip.Count or tt.ItemTooltip:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
		end
	end
	GameTooltip.shoppingTooltips = GameTooltip.shoppingTooltips or { ShoppingTooltip1, ShoppingTooltip2 }
	ItemRefTooltip.shoppingTooltips = ItemRefTooltip.shoppingTooltips or { ItemRefShoppingTooltip1, ItemRefShoppingTooltip2 }
	SetItemRef = SetItemRef or function() end
	GameTooltip_SetDefaultAnchor = GameTooltip_SetDefaultAnchor or function() end
	EmbeddedItemTooltip_SetItemByID = EmbeddedItemTooltip_SetItemByID or function() end
	EmbeddedItemTooltip_SetCurrencyByID = EmbeddedItemTooltip_SetCurrencyByID or function() end
	EmbeddedItemTooltip_SetItemByQuestReward = EmbeddedItemTooltip_SetItemByQuestReward or function() end
	EmbeddedItemTooltip_SetSpellWithTextureByID = EmbeddedItemTooltip_SetSpellWithTextureByID or function() end
	EmbeddedItemTooltip_SetSpellByQuestReward = EmbeddedItemTooltip_SetSpellByQuestReward or function() end
	QuestMapLogTitleButton_OnEnter = QuestMapLogTitleButton_OnEnter or function() end
	TaskPOI_OnEnter = TaskPOI_OnEnter or function() end
	GameTooltip_ShowStatusBar = GameTooltip_ShowStatusBar or function() end
	GameTooltip_ShowProgressBar = GameTooltip_ShowProgressBar or function() end
	GameTooltip_ClearProgressBars = GameTooltip_ClearProgressBars or function() end
	GameTooltip_AddQuestRewardsToTooltip = GameTooltip_AddQuestRewardsToTooltip or function() end
	SharedTooltip_SetBackdropStyle = SharedTooltip_SetBackdropStyle or function() end
	for i = 1, 4 do
		local sp = ensureFrame("Frame", "StaticPopup" .. i, UIParent, 320, 120)
		sp:Hide()
		sp.text = sp.text or sp:CreateFontString("StaticPopup" .. i .. "Text", "OVERLAY", "GameFontHighlight")
		sp.editBox = sp.editBox or CreateFrame("EditBox", "StaticPopup" .. i .. "EditBox", sp)
		sp.button1 = sp.button1 or CreateFrame("Button", "StaticPopup" .. i .. "Button1", sp)
		sp.button2 = sp.button2 or CreateFrame("Button", "StaticPopup" .. i .. "Button2", sp)
		sp.button3 = sp.button3 or CreateFrame("Button", "StaticPopup" .. i .. "Button3", sp)
		sp.button4 = sp.button4 or CreateFrame("Button", "StaticPopup" .. i .. "Button4", sp)
		sp.extraButton = sp.extraButton or CreateFrame("Button", "StaticPopup" .. i .. "ExtraButton", sp)
	end
	StaticPopupDialogs = StaticPopupDialogs or {}
	StaticPopup_Show = StaticPopup_Show or function() return StaticPopup1 end
	StaticPopup_Hide = StaticPopup_Hide or function() end
	UIPanelWindows = UIPanelWindows or {}
	UISpecialFrames = UISpecialFrames or {}
	UIMenus = UIMenus or {}
	UpdateUIPanelPositions = UpdateUIPanelPositions or function() end
	UIParent_ManageFramePositions = UIParent_ManageFramePositions or function() end
	ToggleDropDownMenu = ToggleDropDownMenu or function() end
	CloseDropDownMenus = CloseDropDownMenus or function() end
	UIDropDownMenu_Initialize = UIDropDownMenu_Initialize or function() end
	UIDropDownMenu_CreateInfo = UIDropDownMenu_CreateInfo or function() return {} end
	UIDropDownMenu_AddButton = UIDropDownMenu_AddButton or function() end
	UIDropDownMenu_SetWidth = UIDropDownMenu_SetWidth or function() end
	UIDropDownMenu_SetText = UIDropDownMenu_SetText or function() end
	UIDropDownMenu_SetSelectedValue = UIDropDownMenu_SetSelectedValue or function() end
	UIDropDownMenu_GetSelectedValue = UIDropDownMenu_GetSelectedValue or function() return nil end
	UIDropDownMenu_SetSelectedID = UIDropDownMenu_SetSelectedID or function() end
	UIDropDownMenu_GetSelectedID = UIDropDownMenu_GetSelectedID or function() return 1 end
	UIDropDownMenu_Refresh = UIDropDownMenu_Refresh or function() end
	UIDropDownMenu_DisableDropDown = UIDropDownMenu_DisableDropDown or function() end
	UIDropDownMenu_EnableDropDown = UIDropDownMenu_EnableDropDown or function() end
	UIDROPDOWNMENU_MAXLEVELS = UIDROPDOWNMENU_MAXLEVELS or 2
	UIDROPDOWNMENU_MAXBUTTONS = UIDROPDOWNMENU_MAXBUTTONS or 32
	for lvl = 1, 2 do
		local list = ensureFrame("Button", "DropDownList" .. lvl, UIParent, 160, 200)
		list:Hide()
		list.Backdrop = list.Backdrop or CreateFrame("Frame", "DropDownList" .. lvl .. "Backdrop", list)
		list.MenuBackdrop = list.MenuBackdrop or CreateFrame("Frame", "DropDownList" .. lvl .. "MenuBackdrop", list)
	end
end

-- An anchor's frame as the XML names it: relativeKey walks from the frame ("$parent" its parent),
-- relativeTo is a global name ("$parent" its parent's name), neither is the parent.
local function relative(f, a)
	if a.key then
		local at = f
		for part in a.key:gmatch("[^%.]+") do
			if not at then return nil end
			if part == "$parent" then at = at:GetParent() else at = at[part] end
		end
		return at
	end
	if a.to then
		local name = a.to
		if name:find("$parent", 1, true) then
			local parentName = f:GetParent() and f:GetParent():GetName()
			if not parentName then return nil end
			name = name:gsub("%$parent", parentName)
		end
		return _G[name]
	end
	return f:GetParent()
end
for _, name in ipairs(made) do
	local f, anchors = _G[name], ANCHORS[name]
	if anchors and f:GetNumPoints() == 0 then
		local rel, whole = {}, true
		for i, a in ipairs(anchors) do
			rel[i] = relative(f, a)
			whole = whole and rel[i] ~= nil
		end
		-- a frame anchored to one the stand-ins lack keeps no anchor rather than a wrong one
		if whole then
			for i, a in ipairs(anchors) do
				f:SetPoint(a.point, rel[i], a.relativePoint or a.point, a.x, a.y)
			end
		end
	end
end
"""

_UI_NS = "{http://www.blizzard.com/wow/ui/}"
_ANCHORS: Optional[dict] = None


def _xml_anchors() -> dict:
    """Every named frame's own anchors in Blizzard's XML for this build (`game.UI_SOURCE`)."""
    global _ANCHORS
    if _ANCHORS is not None:
        return _ANCHORS
    import xml.etree.ElementTree as ET
    from pathlib import Path

    import game

    if not game.UI_SOURCE:
        raise RuntimeError(game.UI_SOURCE_MISSING)
    out: dict = {}
    for path in sorted((Path(game.UI_SOURCE) / "Interface").rglob("*.xml")):
        try:
            root = ET.parse(path).getroot()
        except ET.ParseError:
            continue
        for el in root.iter():
            name = el.get("name")
            if not name or "$" in name or name in out:
                continue
            anchors = el.find(_UI_NS + "Anchors")
            if anchors is None:
                continue
            spec = []
            for a in anchors.findall(_UI_NS + "Anchor"):
                x, y = float(a.get("x", 0)), float(a.get("y", 0))
                offset = a.find(_UI_NS + "Offset")
                if offset is not None:
                    dim = offset.find(_UI_NS + "AbsDimension")
                    at = dim if dim is not None else offset
                    x, y = float(at.get("x", x)), float(at.get("y", y))
                spec.append({"point": a.get("point"), "to": a.get("relativeTo"), "key": a.get("relativeKey"),
                             "relativePoint": a.get("relativePoint"), "x": x, "y": y})
            out[name] = spec
    _ANCHORS = out
    return out


_BLIZZARD_UI_BC: Optional[bytes] = None


def boot_blizzard_ui(lua: Any) -> None:
    """Install the opt-in Forever 1.60.1 Blizzard UI frame/panel hierarchy into `lua`."""
    global _BLIZZARD_UI_BC
    if _BLIZZARD_UI_BC is None:
        _BLIZZARD_UI_BC = luagame.bytecode(_BLIZZARD_UI_LUA, "@sim_blizzard_ui.lua")
    lua.execute(_BLIZZARD_UI_BC, lua.table_from({k: lua.table_from([lua.table_from({f: v for f, v in a.items() if v is not None}) for a in spec]) for k, spec in _xml_anchors().items()}))
