-- dev-load: never (the heartbeat, the channel's bells, never changed in the live game: CLAUDE.md, The channel)
-- Is the companion on the PC up? Shown the way addons show themselves: a button
-- on the minimap's rim, and an entry in the minimap's addon drawer (the one a
-- controller can reach). Either is the Companion button's tap (Core's Tap.lua): the
-- Companion window, whose Settings tab has the settings (with the agents off, the
-- settings window). The button is in
-- full colour while the companion is up, yellow while it runs
-- without a microphone (gone: unplugged, or the headset taken by a phone), and
-- greyed with a red edge when it is not running, so nobody talks into a
-- companion that cannot hear them.
--
-- How it knows: the companion keeps one of two silent bells present while it can
-- hear the player and swaps which one every 4 seconds (src/heartbeat.rs). A swap
-- seen recently means up. No swap for 12 seconds, or neither bell, means down: a
-- crashed companion stops swapping, and a closed one removes both.
--
-- Our own frames only. Parented to the minimap, as every minimap button is, but
-- nothing of Blizzard's is shown, hidden, moved or set; no secure code.

local SIGNALS = "Interface\\AddOns\\WowCompanion_Link\\Signals\\"
local BELLS = { SIGNALS .. "pulse-a.wav", SIGNALS .. "pulse-b.wav" }
local STALE = 12
local ICON = "Interface\\Icons\\UI_Chat"

local up = false

-- the conversations with news not yet looked at, as the Agent reports them
-- (WC.Link.SetUnread); none without the Agent
local unread = {}
function WC.Link.SetUnread(set) unread = set or {} end
local function unreadNames()
	local names = {}
	for slot, on in pairs(unread) do
		if on then names[#names + 1] = WC.Conversations.Label(slot) end
	end
	table.sort(names)
	return names
end

local function describe(tooltip)
	tooltip:AddLine("WoW Companion")
	if up and not WC.Link.Mic() then
		tooltip:AddLine("Companion running, no microphone: connect it and it is picked up.", 1, 0.82, 0)
	elseif up and (WC.Link.Settings() or {}).speech == "none" then
		tooltip:AddLine("Companion running, speech off: type your requests in the Companion window.", 0.4, 0.9, 0.4)
	elseif up then
		local key = WC.Link.TalkKey()
		local talk = key and WowCompanion_Glyph(key) or "the talk button"
		tooltip:AddLine(("Listening: hold %s to talk."):format(talk), 0.4, 0.9, 0.4)
	else
		tooltip:AddLine("Off: the companion on your PC is not running, or is restarting.", 1, 0.4, 0.4)
	end
	local news = unreadNames()
	if #news > 0 then
		tooltip:AddLine("New replies: " .. table.concat(news, ", "), 0.25, 1, 0.25)
	end
	-- the build this UI session loaded, as install stamped it (Build.lua)
	if WowCompanion_Build then tooltip:AddLine("Build " .. WowCompanion_Build, 0.5, 0.5, 0.5) end
end

-- the addon drawer (## AddonCompartmentFunc in the .toc): reachable by controller
-- the Companion button's tap; in a fight the window is the talk button's alone (secure code), so a
-- click then opens it as the fight ends
local function tap() WC.AfterCombat(WC.Tap.Fire) end
function WowCompanion_OnCompartmentClick() tap() end

function WowCompanion_OnCompartmentEnter(_, button)
	GameTooltip:SetOwner(button, "ANCHOR_LEFT")
	describe(GameTooltip)
	GameTooltip:Show()
end

function WowCompanion_OnCompartmentLeave()
	GameTooltip:Hide()
end

-- the minimap button
local button = CreateFrame("Button", "WowCompanionMinimapButton", Minimap)
button:SetSize(31, 31)
button:SetFrameStrata("MEDIUM")
button:SetFrameLevel(8)
button:RegisterForClicks("LeftButtonUp")
button:RegisterForDrag("LeftButton")
button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

local background = button:CreateTexture(nil, "BACKGROUND")
background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
background:SetSize(20, 20)
background:SetPoint("TOPLEFT", 7, -5)

local icon = button:CreateTexture(nil, "ARTWORK")
icon:SetTexture(ICON)
icon:SetSize(20, 20)
icon:SetPoint("TOPLEFT", 7, -5)

local border = button:CreateTexture(nil, "OVERLAY")
border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
border:SetSize(53, 53)
border:SetPoint("TOPLEFT")

-- news waiting, so a reply is seen without opening the window: Blizzard's own
-- notification dot, as on the Communities button
local badge = button:CreateTexture(nil, "OVERLAY", nil, 7)
badge:SetAtlas("communities-icon-notification")
badge:SetSize(14, 14)
badge:SetPoint("TOPRIGHT", -2, -2)
badge:Hide()


local function place()
	-- bottom-right by default
	local angle = math.rad((WowCompanionLinkDB and WowCompanionLinkDB.minimapAngle) or -45)
	local radius = (Minimap:GetWidth() / 2) + 5
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

button:SetScript("OnDragStart", function(self)
	self:SetScript("OnUpdate", function()
		local x, y = GetCursorPosition()
		local scale = Minimap:GetEffectiveScale()
		local cx, cy = Minimap:GetCenter()
		local angle = math.deg(math.atan2(y / scale - cy, x / scale - cx))
		if WowCompanionLinkDB then
			WowCompanionLinkDB.minimapAngle = angle
		end
		place()
	end)
end)
button:SetScript("OnDragStop", function(self)
	self:SetScript("OnUpdate", nil)
end)
button:SetScript("OnClick", tap)
button:SetScript("OnEnter", function(self)
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	describe(GameTooltip)
	GameTooltip:Show()
end)
button:SetScript("OnLeave", function()
	GameTooltip:Hide()
end)

-- The one rule for everything the companion keeps or reads: nil while it is heard, else the
-- words saying it is not. A job's live state and progress are shown live only while it is
-- heard (the Agent's JobsModel.lua), a command is drawn on the strip only then (Strip.lua),
-- and every control that draws one is greyed with these words meanwhile (the settings
-- page's companion rows, the window's menu, its typed line).
WC.Link.UNHEARD = "companion not heard from"
function WC.Link.Unheard() return not up and WC.Link.UNHEARD or nil end

local function show(isUp)
	-- the channel slows down while the game may be holding sound files (Link.lua)
	-- and what follows WC.Link.Unheard is drawn again
	if (up and not isUp) or (up == false and isUp) then
		WC.Link.Heartbeat(isUp)
		WC.Send("COMPANION_HEARD", isUp)
	end
	up = isUp
	icon:SetDesaturated(not isUp)
	if isUp and not WC.Link.Mic() then
		border:SetVertexColor(1, 0.82, 0)
		icon:SetVertexColor(1, 0.85, 0.3)
	elseif isUp then
		border:SetVertexColor(1, 1, 1)
		icon:SetVertexColor(1, 1, 1)
	else
		border:SetVertexColor(1, 0.25, 0.25)
		icon:SetVertexColor(0.8, 0.5, 0.5)
	end
end

-- the heartbeat
local present = { false, false }
local lastKey = nil -- which bells were present at the last check, as "a", "b", "ab" or ""
local changedAt = nil -- GetTime() of the last change seen

-- Any change in which bells exist is a beat. Judging by "which one" alone read
-- both-present (a slow delete) as no swap, and the mark flapped on and off.
local function decide()
	local key = (present[1] and "a" or "") .. (present[2] and "b" or "")
	if lastKey and key ~= lastKey then
		changedAt = GetTime()
	end
	lastKey = key
	show(key ~= "" and changedAt ~= nil and GetTime() - changedAt < STALE)
end

local function check(index)
	local ok, _, handle = pcall(PlaySoundFile, BELLS[index], "Master")
	if not ok then
		present[index] = false
		return
	end
	C_Timer.After(0.15, function()
		local playing = handle ~= nil and C_Sound.IsPlaying(handle)
		if handle then
			StopSound(handle)
		end
		present[index] = playing and true or false
	end)
end

-- OnUpdate on a frame of our own, not a ticker: it keeps running whatever an
-- earlier frame did
local watcher = CreateFrame("Frame")
local since = 0
watcher:SetScript("OnUpdate", function(_, elapsed)
	since = since + elapsed
	if since < 1 then
		return
	end
	since = 0
	WC.Safely("heartbeat", check, 1)
	WC.Safely("heartbeat", check, 2)
	WC.Safely("heartbeat", decide)
	badge:SetShown(#unreadNames() > 0)
end)

-- the saved angle is only known once SavedVariables load
watcher:RegisterEvent("PLAYER_LOGIN")
watcher:SetScript("OnEvent", function()
	WC.Safely("minimap place", place)
end)

place()
show(false)
