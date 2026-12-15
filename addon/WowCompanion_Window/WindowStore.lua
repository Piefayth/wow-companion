-- WowCompanion_Window: sole owner of SavedVariables (WowCompanionWindowDB) and
-- session-wide window shell handles kept across dev-load (WC.Kept("Window/Store")).
-- Loaded first so every sibling file depends strictly downward with zero raw DB or frame reads.

WC.Saved("WowCompanion_Window", "WowCompanionWindowDB")

local K = WC.Kept("Window/Store")

local S = {}

function S.Ready()
	return type(WowCompanionWindowDB) == "table"
end

function S.Get(key)
	if type(WowCompanionWindowDB) ~= "table" then return nil end
	return WowCompanionWindowDB[key]
end

function S.Set(key, value)
	if type(WowCompanionWindowDB) ~= "table" then return end
	WowCompanionWindowDB[key] = value
end

function S.Built()
	return K.logWindow
end

function S.SetBuilt(frame)
	K.logWindow = frame
end

function S.SetWindowBuilder(fn)
	K.windowBuilder = fn
end

function S.Window()
	if K.windowBuilder then return K.windowBuilder() end
	return K.logWindow
end

function S.MatchScale(child)
	local w = K.logWindow
	if w then child:SetScale(w:GetEffectiveScale() / UIParent:GetEffectiveScale()) end
end

function S.MatchLayer(child, offset, minLevel)
	local w = K.logWindow
	if not w then return end
	S.MatchScale(child)
	child:SetFrameStrata(w:GetFrameStrata())
	child:SetFrameLevel(math.max(w:GetFrameLevel(), minLevel or 0) + (offset or 0))
end

-- Optional secondary focus root (e.g. WowCompanion_Agent's side panel).
-- provider: { frame = fn() -> frame, isOpen = fn() -> bool, page = fn() -> anchor, pad, header, cancelHold = fn() }
function S.RegisterPanel(provider)
	K.panel = provider
end

function S.PanelProvider()
	return K.panel
end

function S.Panel()
	return K.panel and K.panel.frame and K.panel.frame() or nil
end

-- Optional Settings header right-hand status text provider (e.g. companion link heartbeat).
function S.SetSettingsStatus(fn)
	K.settingsStatus = fn
end

function S.SettingsStatus()
	if K.settingsStatus then return K.settingsStatus() end
	return nil
end

WC.WindowStore = S
