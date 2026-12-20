-- One state per runtime. Dispatch always uses the current script followed by its hooks.
FRAMES, SHOWN, LEAKS = {}, {}, {}
SECRET_MADE = false
local rawget = rawget
local focus, elapsed, timers = nil, 0, {}
function TRIGGER(f, key, ...)
	local fn = f.scripts[key]
	if fn then SIM_INSECURE(fn, f, ...) end
	for _, hook in ipairs(f.hooks[key] or {}) do hook(f, ...) end
end
-- Blizzard's SecureTemplates.lua (101-117, 450-464, 723-826): button suffix,
-- ActionButtonUseKeyDown resolution, and SecureActionButton_OnClick macro dispatch.
function SecureButton_GetButtonSuffix(button)
	if button == "LeftButton" then return "1"
	elseif button == "RightButton" then return "2"
	elseif button == "MiddleButton" then return "3"
	elseif button and button ~= "" then
		local n = button:match("^Button(%d+)$")
		return n or ("-" .. tostring(button))
	end
	return ""
end
function SecureActionButton_ShouldUseOnKeyDown(self)
	local u = self:GetAttribute("useOnKeyDown")
	if u == nil then
		local get = rawget(_G, "GetCVarBool")
		u = get and get("ActionButtonUseKeyDown") or false
	end
	return not not u
end
local function secureAttr(self, name, suffix)
	local v = self:GetAttribute(name .. suffix)
	if v ~= nil then return v end
	return self:GetAttribute(name)
end
local function runMacroText(text, button)
	if text and text ~= "" then LAST_MACRO_RAN = text end
	for line in tostring(text or ""):gmatch("[^\r\n]+") do
		line = line:match("^%s*(.-)%s*$")
		if line ~= "" then
			local code = line:match("^/run%s+(.+)$") or line:match("^/script%s+(.+)$")
			if code then
				assert(loadstring(code))()
			else
				local targetName, btn, edge = line:match("^/click%s+(%S+)%s*(%S*)%s*(%S*)$")
				if targetName then
					local target = _G[targetName]
					if target and target.Click then
						local clickBtn = btn ~= "" and btn or "LeftButton"
						local suffix = SecureButton_GetButtonSuffix(clickBtn)
						-- A macro's /click of a macro button runs nothing (docs/game-code-rules.md:52-55).
						if secureAttr(target, "type", suffix) ~= "macro" then
							target:Click(clickBtn, edge == "true" or edge == "1")
						end
					end
				else
					local cm = rawget(_G, "C_Macro")
					if cm and cm.RunMacroText then cm.RunMacroText(line, button) end
				end
			end
		end
	end
end
function RunMacro(macro, button)
	local info = rawget(_G, "GetMacroInfo")
	if info then
		local _, _, body = info(macro)
		runMacroText(body, button)
	end
end
function SecureActionButton_OnClick(self, inputButton, down, isKeyPress, isSecureAction)
	local isSecureMousePress = not isKeyPress and isSecureAction
	local pressAndHoldAction = self:GetAttribute("pressAndHoldAction")
	local useOnKeyDown = not isSecureMousePress and (SecureActionButton_ShouldUseOnKeyDown(self) or pressAndHoldAction)
	local clickAction = (down and useOnKeyDown) or (not down and not useOnKeyDown)
	if not clickAction then return false end
	local button = inputButton or "LeftButton"
	local suffix = SecureButton_GetButtonSuffix(button)
	local actionType = secureAttr(self, "type", suffix)
	if not actionType or actionType == "" then return false end
	if actionType == "macro" then
		if not SIM_PRESS(self, actionType) then return false end
		local macro = secureAttr(self, "macro", suffix)
		if macro then
			RunMacro(macro, button)
		else
			runMacroText(secureAttr(self, "macrotext", suffix), button)
		end
	elseif actionType == "click" then
		local target = secureAttr(self, "clickbutton", suffix)
		if target and target.Click then target:Click(button, false) end
	end
	return true
end
-- RegisterForClicks filters physical input. A script calling Button:Click chooses its own edge.
-- The player's own press: a hardware event while it runs.
function BUTTON_EVENT(b, button, down, isKeyPress)
	local edge = down and "Down" or "Up"
	for _, registered in ipairs(b.clicks or { "LeftButtonUp" }) do
		if registered == button .. edge or registered == "Any" .. edge then
			local was = SIM_IN_HARDWARE_EVENT
			SIM_IN_HARDWARE_EVENT = true
			local ok, result = pcall(b.Click, b, button, down, isKeyPress, true)
			SIM_IN_HARDWARE_EVENT = was
			if not ok then error(result, 0) end
			return result
		end
	end
end
function MOUSE_EVENT(marker, event, button)
	local surface = marker.surface
	local b = surface and surface:IsVisible() and surface or marker
	button = button or "LeftButton"
	if event == "OnClick" then
		BUTTON_EVENT(b, button, false, false)
	elseif event == "OnMouseDown" then
		TRIGGER(b, event, button)
		BUTTON_EVENT(b, button, true, false)
	elseif event == "OnMouseUp" then
		TRIGGER(b, event, button, true)
	else
		TRIGGER(b, event)
	end
end
function FIRE(event, ...)
	for i = 1, #FRAMES do
		local f = FRAMES[i]
		if f.events[event] then TRIGGER(f, "OnEvent", event, ...) end
	end
end
function geterrorhandler() return error end
function GetCurrentKeyBoardFocus() return focus end
function GetTime() return elapsed end
C_Timer = {}
function C_Timer.After(delay, fn)
	timers[#timers + 1] = { due = elapsed + delay, fire = fn }
end
function C_Timer.NewTicker(delay, fn)
	local ticker = {}
	function ticker:Cancel() self.cancelled=true end
	function ticker:fire() if not self.cancelled then fn(self) end end
	function ticker.tick()
		ticker:fire()
		if not ticker.cancelled then C_Timer.After(delay, ticker.tick) end
	end
	C_Timer.After(delay, ticker.tick)
	return ticker
end
function RUN_TIMERS(untilTime)
	local pending = timers
	timers = {}
	for _, timer in ipairs(pending) do
		if not untilTime or timer.due <= untilTime then timer.fire()
		else timers[#timers + 1] = timer end
	end
end
function TICK(dt, shown)
	elapsed = elapsed + dt
	UPDATE(dt, shown)
	RUN_TIMERS(elapsed)
end
-- Keep update order stable when a frame installs its first script or hook late.
local UPDATERS, ORDER = {}, {}
local function watch(f, key, fn)
	if key ~= "OnUpdate" or not fn or UPDATERS[f] then return end
	UPDATERS[f] = true
	local n, at = ORDER[f], #UPDATERS + 1
	while at > 1 and ORDER[UPDATERS[at - 1]] > n do at = at - 1 end
	table.insert(UPDATERS, at, f)
end
-- the engine's fight (LOCKDOWN) and the player's own press (SIM_IN_HARDWARE_EVENT), read by the
-- combat model (crates/wowsim-core/src/security.lua)
function InCombatLockdown() return LOCKDOWN == true end
function IsHardwareEvent() return SIM_IN_HARDWARE_EVENT == true end
local Region = {}
local explicit = {}
local function protect(f) explicit[f] = true end
local function region(parent, kind, name, template)
	local r = setmetatable({
		parent = parent, _parent = parent, kind = kind, name = name, template = template,
		w = 400, h = 300, left = 0, top = 300, text = "", shown = true, alpha = 1,
		enabled = true, strata = "MEDIUM",
		scripts = {}, hooks = {}, events = {}, attrs = {}, points = {}, children = {},
	}, Region)
	if template and SIM_PROTECTED_TEMPLATE(template) then protect(r) end
	if parent and parent.children then table.insert(parent.children, r) end
	if name then _G[name] = r end
	FRAMES[#FRAMES + 1] = r
	ORDER[r] = #FRAMES
	return r
end
-- where a frame was made among FRAMES
function MADEAT(f) return ORDER[f] end
function UPDATE(dt, shown)
	local i, last = 1, 0
	while UPDATERS[i] do
		local f = UPDATERS[i]
		if ORDER[f] > last then
			last = ORDER[f]
			if not shown or f:IsVisible() then TRIGGER(f, "OnUpdate", dt) end
		end
		i = i + 1
	end
end
local PARTS = {}
local function part(s, name)
	local p = PARTS[s]
	if not p then p = {} PARTS[s] = p end
	local r = p[name]
	if not r then r = region(s, "Texture") p[name] = r end
	return r
end
local function setPartTexture(s, key, t)
	if type(t) == "table" then
		local p = PARTS[s]
		if not p then p = {} PARTS[s] = p end
		p[key] = t
	else
		local p = PARTS[s]
		if p and p[key] and t ~= nil then p[key]:SetTexture(t) end
	end
	s[key] = t
end
local function getPartTexture(s, key)
	local cur = s[key]
	if type(cur) == "table" then return cur end
	local tex = part(s, key)
	if cur ~= nil and tex.texture == nil then tex:SetTexture(cur) end
	return tex
end

local function visibility(f, was)
	if was == f:IsVisible() then return end
	local onVis = rawget(_G, "OnVisibility")
	if type(onVis) == "function" then onVis(f, not was) end
	TRIGGER(f, was and "OnHide" or "OnShow")
	for _, child in ipairs(f.children) do
		if child.shown then visibility(child, was) end
	end
end
local function validParent(f, p)
	while p do
		assert(p ~= f and not p.forbidden, "forbidden parent")
		p = p.parent
	end
end
local OBJECT_PARENTS = {
	Frame = "ScriptRegion",
	Button = "Frame",
	CheckButton = "Button",
	EditBox = "Frame",
	ScrollFrame = "Frame",
	Slider = "Frame",
	StatusBar = "Frame",
	Cooldown = "Frame",
	GameTooltip = "Frame",
	Model = "Frame",
	PlayerModel = "Model",
	DressUpModel = "PlayerModel",
	CinematicModel = "PlayerModel",
	TabardModel = "PlayerModel",
	ModelScene = "Frame",
	MessageFrame = "Frame",
	ScrollingMessageFrame = "Frame",
	SimpleHTML = "Frame",
	ColorSelect = "Frame",
	AuraContainer = "Frame",
	Minimap = "Frame",
	MovieFrame = "Frame",
	Browser = "Frame",
	OffScreenFrame = "Frame",
	Texture = "Region",
	Line = "Texture",
	MaskTexture = "Texture",
	FontString = "Region",
	ScriptRegion = "Region",
	Region = "FrameScriptObject",
	AnimationGroup = "FrameScriptObject",
	Animation = "FrameScriptObject",
	Alpha = "Animation",
	Translation = "Animation",
	Scale = "Animation",
	Rotation = "Animation",
	FrameScriptObject = "Object",
	Font = "Object",
}
local KNOWN_SCRIPTS = {}
for _, sn in ipairs({
	"OnShow", "OnHide", "OnUpdate", "OnEvent", "OnClick", "PreClick", "PostClick",
	"OnMouseDown", "OnMouseUp", "OnMouseWheel", "OnEnter", "OnLeave",
	"OnDragStart", "OnDragStop", "OnReceiveDrag", "OnSizeChanged", "OnLoad",
	"OnAttributeChanged", "OnKeyDown", "OnKeyUp", "OnGamePadButtonDown",
	"OnGamePadButtonUp", "OnGamePadStick", "OnChar", "OnTextChanged",
	"OnEnterPressed", "OnEscapePressed", "OnTabPressed", "OnSpacePressed",
	"OnEditFocusGained", "OnEditFocusLost", "OnVerticalScroll", "OnHorizontalScroll",
	"OnScrollRangeChanged", "OnValueChanged", "OnMinMaxChanged", "OnEnable", "OnDisable",
	"OnTooltipSetItem", "OnTooltipSetSpell", "OnTooltipSetUnit", "OnTooltipCleared",
	"OnPlay", "OnFinished", "OnStop", "OnLoop", "OnPause", "OnCooldownDone",
	"OnHyperlinkClick", "OnHyperlinkEnter", "OnHyperlinkLeave", "OnDoubleClick",
	"OnCursorChanged", "OnInputLanguageChanged", "OnArrowPressed",
}) do KNOWN_SCRIPTS[sn] = true end

local methods = {
	GetObjectType = function(s) return s.kind end,
	IsObjectType = function(s, k)
		local cur = s.kind
		while cur do
			if cur == k then return true end
			cur = OBJECT_PARENTS[cur]
		end
		return false
	end,
	IsForbidden = function(s) return s.forbidden == true end,
	SetForbidden = function(s) s.forbidden = true end,
	GetName = function(s) return s.name end,
	GetDebugName = function(s) return s.name or (s.parentKey and ((s.parent and s.parent.GetDebugName and s.parent:GetDebugName() or "") .. "." .. s.parentKey)) or tostring(s) end,
	GetParentKey = function(s) return s.parentKey end,
	SetParentKey = function(s, k)
		if s.parent and s.parentKey and s.parent[s.parentKey] == s then s.parent[s.parentKey] = nil end
		s.parentKey = k
		if s.parent and k then s.parent[k] = s end
	end,
	ClearParentKey = function(s)
		if s.parent and s.parentKey and s.parent[s.parentKey] == s then s.parent[s.parentKey] = nil end
		s.parentKey = nil
	end,
	IsObjectLoaded = function() return true end,
	SetToDefaults = function(s) s.alpha, s.scale, s.shown = 1, 1, true end,
	GetObjectTable = function(s) return s end,
	HasSecretValues = function() return false end,
	IsPreventingSecretValues = function() return false end,
	AddAccessRestrictions = function(s, r) s._accessRestrictions = r end,
	GetAccessRestrictions = function(s) return s._accessRestrictions or 0 end,
	HasAnyAccessRestrictions = function(s) return (s._accessRestrictions or 0) ~= 0 end,
	HasAccessConstraints = function(s) return (s._accessRestrictions or 0) ~= 0 end,
	CanBeAccessedInContext = function() return true end,
	AddForbiddenAspects = function(s, a) s._forbiddenAspects = a end,
	GetForbiddenAspects = function(s) return s._forbiddenAspects or 0 end,
	GetInheritableForbiddenAspects = function(s) return s._forbiddenAspects or 0 end,
	HasAnyForbiddenAspects = function(s) return (s._forbiddenAspects or 0) ~= 0 end,
	AddSecretAspect = function(s, a) s._secretAspects = s._secretAspects or {}; s._secretAspects[a] = true end,
	HasSecretAspect = function(s, a) return s._secretAspects ~= nil and s._secretAspects[a] == true end,
	HasAnySecretAspect = function(s) return s._secretAspects ~= nil and next(s._secretAspects) ~= nil end,
	GetParent = function(s) return s._parent ~= nil and s._parent or s.parent end,
	GetChildren = function(s) return unpack(s.children or {}) end,
	GetNumChildren = function(s) return #(s.children or {}) end,
	GetRegions = function(s) return unpack(s.regions or {}) end,
	GetNumRegions = function(s) return #(s.regions or {}) end,
	SetParent = function(s, p)
		if type(p) == "string" then p = _G[p] end
		validParent(s, p)
		local oldP = s._parent ~= nil and s._parent or s.parent
		if oldP == p then return end
		local was = s:IsVisible()
		if oldP and oldP.children then
			for i = #oldP.children, 1, -1 do
				if oldP.children[i] == s then table.remove(oldP.children, i) end
			end
		end
		s._parent = p
		if s.parent == oldP then s.parent = p end
		if p and p.children then p.children[#p.children + 1] = s end
		visibility(s, was)
	end,
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	GetSize = function(s) return s:GetWidth(), s:GetHeight() end,
	SetWidth = function(s, w) s.w, s._ew = w, w end,
	SetHeight = function(s, h) s.h, s._eh = h, h end,
	SetSize = function(s, w, h) s.w, s.h, s._ew, s._eh = w, h, w, h end,
	GetLeft = function(s) return s.left end, GetTop = function(s) return s.top end,
	GetRight = function(s) return s.left + s.w end, GetBottom = function(s) return s.top - s.h end,
	GetCenter = function(s) return s.left + s.w / 2, s.top - s.h / 2 end,
	GetRect = function(s) return s.left, s.top - s.h, s.w, s.h end,
	GetScaledRect = function(s)
		local sc = s:GetEffectiveScale()
		return s.left * sc, (s.top - s.h) * sc, s.w * sc, s.h * sc
	end,
	GetBoundsRect = function(s) return s:GetRect() end,
	ResizeToBoundsRect = function(s) return s:GetRect() end,
	IsRectValid = function(s) return (s.w or 0) > 0 and (s.h or 0) > 0 end,
	Intersects = function(s, o)
		if type(o) ~= "table" then return false end
		local l1, b1, w1, h1 = s:GetRect()
		local l2, b2, w2, h2 = o:GetRect()
		return l1 < l2 + w2 and l1 + w1 > l2 and b1 < b2 + h2 and b1 + h1 > b2
	end,
	GetScale = function(s) return s.scale or 1 end, SetScale = function(s, v) s.scale = v end,
	SetIgnoreParentScale = function(s, on) s.ignoreParentScale = not not on end,
	IsIgnoringParentScale = function(s) return s.ignoreParentScale == true end,
	GetEffectiveScale = function(s)
		local sc = s.scale or 1
		if s.ignoreParentScale then return sc end
		local p = s.parent
		while p do
			sc = sc * (p.scale or 1)
			if p.ignoreParentScale then break end
			p = p.parent
		end
		return sc
	end,
	GetFrameLevel = function(s) return s.level or (type(s.parent) == "table" and s.parent.GetFrameLevel and s.parent:GetFrameLevel() + 1) or 1 end,
	SetFrameLevel = function(s,level) s.level=level end,
	GetRaisedFrameLevel = function(s) return s:GetFrameLevel() + 1 end,
	GetHighestFrameLevel = function(s)
		local hi = s:GetFrameLevel()
		for _, c in ipairs(s.children or {}) do hi = math.max(hi, c:GetFrameLevel()) end
		return hi
	end,
	SetUsingParentLevel = function(s, on) s.usingParentLevel = not not on end,
	IsUsingParentLevel = function(s) return s.usingParentLevel == true end,
	GetFrameStrata = function(s) return s.strata end, SetFrameStrata = function(s, st) s.strata = st end,
	HasFixedFrameStrata = function(s) return s.fixedStrata == true end,
	HasFixedFrameLevel = function(s) return s.fixedLevel == true end,
	GetAlpha = function(s) return s.alpha end, SetAlpha = function(s, a) s.alpha = a end,
	SetAlphaFromBoolean = function(s, cond, tAlpha, fAlpha)
		s.alpha = cond and (tAlpha ~= nil and tAlpha or 1) or (fAlpha ~= nil and fAlpha or 0)
	end,
	GetEffectiveAlpha = function(s)
		local a = s.alpha ~= nil and s.alpha or 1
		if s.ignoreParentAlpha then return a end
		local p = s.parent
		while p do
			a = a * (p.alpha ~= nil and p.alpha or 1)
			if p.ignoreParentAlpha then break end
			p = p.parent
		end
		return a
	end,
	SetIgnoreParentAlpha = function(s, on) s.ignoreParentAlpha = on and true or false end,
	GetVerticalScroll = function(s) return s.vs or 0 end,
	GetVerticalScrollRange = function(s) return s.range or 0 end,
	SetVerticalScroll = function(s, v)
		if s.vs ~= v then s.vs = v TRIGGER(s, "OnVerticalScroll", v) end
	end,
	GetHorizontalScroll = function(s) return s.hs or 0 end,
	SetHorizontalScroll = function(s, v)
		if s.hs ~= v then s.hs = v TRIGGER(s, "OnHorizontalScroll", v) end
	end,
	GetHorizontalScrollRange = function(s) return s.hrange or 0 end,
	-- a font string's height: 12 a line, its words wrapped at its width when it wraps (none when it
	-- has no words); other regions 12
	GetStringHeight = function(s)
		if s.kind ~= "FontString" then return 12 end
		local u = s:GetUnboundedStringWidth()
		if u == 0 then return 0 end
		local lines = (s.wraps ~= false and (s.w or 0) > 0) and math.ceil(u / s.w) or 1
		if (s.maxLines or 0) > 0 then lines = math.min(lines, s.maxLines) end
		return lines * 12
	end,
	GetLineHeight = function(s) return s.fontHeight or 12 end,
	GetNumLines = function(s) local h = s:GetStringHeight() return h > 0 and math.max(1, math.floor(h / 12 + 0.5)) or 0 end,
	GetWrappedWidth = function(s) return s:GetStringWidth() end,
	IsTruncated = function(s) return (s.w or 0) > 0 and s:GetUnboundedStringWidth() > s.w end,
	GetFieldSize = function(s) return s:GetStringWidth() end,
	SetMaxLines = function(s, n) s.maxLines = n end,
	GetMaxLines = function(s) return s.maxLines or 0 end,
	CanWordWrap = function(s) return s.wraps ~= false end,
	SetNonSpaceWrap = function(s, on) s.nonSpaceWrap = not not on end,
	CanNonSpaceWrap = function(s) return s.nonSpaceWrap == true end,
	SetIndentedWordWrap = function(s, on) s.indentedWordWrap = not not on end,
	GetIndentedWordWrap = function(s) return s.indentedWordWrap == true end,
	SetTextScale = function(s, sc) s.textScale = tonumber(sc) or 1 end,
	GetTextScale = function(s) return s.textScale or 1 end,
	SetFontHeight = function(s, h) s.fontHeight = tonumber(h) or 12 end,
	GetFontHeight = function(s) local _, h = s:GetFont() return h or 12 end,
	SetTextHeight = function(s, h) s.fontHeight = tonumber(h) or 12 end,
	SetTextToFit = function(s, t) s:SetText(t) end,
	ClearText = function(s) s:SetText("") end,
	SetFormattedText = function(s, fmt, ...) s:SetText(string.format(fmt, ...)) end,
	SetFixedColor = function(s, on) s.fixedColor = not not on end,
	SetSmoothScaling = function(s, on) s.smoothScaling = not not on end,
	GetSmoothScaling = function(s) return s.smoothScaling == true end,
	SetScaleAnimationMode = function(s, m) s.scaleAnimMode = m end,
	GetScaleAnimationMode = function(s) return s.scaleAnimMode or 0 end,
	SetDesaturateEmbeddedTextures = function(s, on) s.desatEmbedded = not not on end,
	OnColorsUpdated = function(s) end,
	SetAlphaGradient = function(s, start, len) s.alphaGradient = { start or 0, len or 0 } return true end,
	ClearAlphaGradient = function(s) s.alphaGradient = nil end,
	GetAlphaGradient = function(s) local g = s.alphaGradient return g and g[1] or 0, g and g[2] or 0 end,
	HasAlphaGradient = function(s) return s.alphaGradient ~= nil end,
	GetFontObject = function(s) return type(s.font) == "string" and _G[s.font] or s.font end,
	GetFont = function(s)
		if s.fontFile then return s.fontFile, s.fontHeight or 12, s.fontFlags or "" end
		if type(s.font) == "table" and s.font.GetFont then return s.font:GetFont() end
		if type(s.font) == "string" and _G[s.font] and _G[s.font].GetFont then return _G[s.font]:GetFont() end
		return "font", 12, ""
	end,
	SetFont = function(s, file, height, flags)
		s.fontFile = file
		s.fontHeight = tonumber(height) or 12
		s.fontFlags = flags or ""
		return true
	end,
	CopyFontObject = function(s, other)
		if type(other) == "string" then other = _G[other] end
		if type(other) ~= "table" then return end
		if other.fontFile then
			s.fontFile, s.fontHeight, s.fontFlags = other.fontFile, other.fontHeight, other.fontFlags
		end
		if other.textColor then
			s.textColor = { other.textColor[1], other.textColor[2], other.textColor[3], other.textColor[4] }
		end
		if other.shadowOffset then s.shadowOffset = { other.shadowOffset[1], other.shadowOffset[2] } end
		if other.shadowColor then s.shadowColor = { other.shadowColor[1], other.shadowColor[2], other.shadowColor[3], other.shadowColor[4] } end
		if other.justifyH then s.justifyH = other.justifyH end
		if other.justifyV then s.justifyV = other.justifyV end
		if other.spacing then s.spacing = other.spacing end
	end,
	SetJustifyH = function(s, j) s.justifyH = j end,
	GetJustifyH = function(s) return s.justifyH or "CENTER" end,
	SetJustifyV = function(s, j) s.justifyV = j end,
	GetJustifyV = function(s) return s.justifyV or "MIDDLE" end,
	SetSpacing = function(s, sp) s.spacing = tonumber(sp) or 0 end,
	GetSpacing = function(s) return s.spacing or 0 end,
	SetShadowOffset = function(s, x, y) s.shadowOffset = { tonumber(x) or 0, tonumber(y) or 0 } end,
	GetShadowOffset = function(s) local o = s.shadowOffset return o and o[1] or 0, o and o[2] or 0 end,
	SetShadowColor = function(s, r, g, b, a) s.shadowColor = { r or 0, g or 0, b or 0, a or 1 } end,
	GetShadowColor = function(s) local c = s.shadowColor return c and c[1] or 0, c and c[2] or 0, c and c[3] or 0, c and c[4] or 1 end,
	SetBackdrop = function(s, bd) s.backdrop = bd end,
	GetBackdrop = function(s) return s.backdrop end,
	SetBackdropColor = function(s, r, g, b, a) s.backdropColor = { r or 1, g or 1, b or 1, a or 1 } end,
	GetBackdropColor = function(s) local c = s.backdropColor return c and c[1] or 1, c and c[2] or 1, c and c[3] or 1, c and c[4] or 1 end,
	SetBackdropBorderColor = function(s, r, g, b, a) s.backdropBorderColor = { r or 1, g or 1, b or 1, a or 1 } end,
	GetBackdropBorderColor = function(s) local c = s.backdropBorderColor return c and c[1] or 1, c and c[2] or 1, c and c[3] or 1, c and c[4] or 1 end,
	-- a font string's drawn width: its words' own, cut at the width it was given (none: never cut);
	-- other regions 50
	GetStringWidth = function(s)
		if s.kind ~= "FontString" then return 50 end
		local u = s:GetUnboundedStringWidth()
		return (s.w or 0) > 0 and math.min(u, s.w) or u
	end,
	GetUnboundedStringWidth = function(s) return s:GetUnboundedStringWidthForText(s.text) end,
	-- a line's own width, 6 a letter (colour codes and a letter's UTF-8 tail bytes none; a texture in
	-- the text, |Tpath:height:width:x|t, its own width and offset, as the game draws it: a coin)
	GetUnboundedStringWidthForText = function(_, text)
		local textures = 0
		local words = tostring(text or ""):gsub("|T[^|]*|t", function(t)
			local h, w, x = t:match("^|T[^:]*:(%d*):?(%d*):?(%-?%d*)")
			h, w, x = tonumber(h) or 0, tonumber(w) or 0, tonumber(x) or 0
			textures = textures + (w > 0 and w or h) + x
			return ""
		end)
		return #(words:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[\128-\191]", "")) * 6 + textures
	end,
	GetText = function(s) return s.text end,
	SetText = function(s, t)
		s.text = t
		local fs = s.fontString
		if fs ~= true then
			if type(fs) == "table" and fs ~= s then
				if #(fs.points or {}) == 0 and not fs.allPoints and fs.SetPoint then
					fs:SetPoint("CENTER", s, "CENTER", 0, 0)
				end
				if fs.SetText then fs:SetText(t) end
			elseif s.normalFont ~= nil and t ~= nil and t ~= "" and (s.kind == "Button" or s.kind == "CheckButton" or s.kind == "DropdownButton" or s.kind == "ItemButton") then
				fs = s:CreateFontString(nil, "OVERLAY", type(s.normalFont) == "string" and s.normalFont or nil)
				if type(s.normalFont) == "table" and fs.SetFontObject then fs:SetFontObject(s.normalFont) end
				fs:SetPoint("CENTER", s, "CENTER", 0, 0)
				s.fontString = fs
				fs:SetText(t)
			end
		end
		if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end
		-- optional test hook for observing words set without walking every frame
		local texted = rawget(_G, "TEXTED")
		if type(texted) == "function" then texted(s, t) end
	end,
	IsIgnoringParentAlpha = function(s) return s.ignoreParentAlpha == true end,
	SetWordWrap = function(s, on) s.wraps = on end,
	SetFontObject = function(s, font) s.font = font end,
	GetVertexColor = function(s) return unpack(s.vertexColor or {1,1,1,1}) end,
	SetVertexColor = function(s, r,g,b,a)
		local color = s.vertexColor or {}
		color[1], color[2], color[3], color[4] = r,g,b,a or 1
		s.vertexColor, s.colour = color, color
	end,
	SetVertexColorFromBoolean = function(s, cond, tCol, fCol)
		local c = cond and tCol or fCol
		if type(c) == "table" then s:SetVertexColor(c.r or c[1] or 1, c.g or c[2] or 1, c.b or c[3] or 1, c.a or c[4] or 1) end
	end,
	SetVertexOffset = function(s, idx, x, y) s.vertexOffsets = s.vertexOffsets or {}; s.vertexOffsets[idx] = { x or 0, y or 0 } end,
	GetVertexOffset = function(s, idx) local o = s.vertexOffsets and s.vertexOffsets[idx] return o and o[1] or 0, o and o[2] or 0 end,
	ClearVertexOffsets = function(s) s.vertexOffsets = nil end,
	SetTextColor = function(s, r, g, b, a)
		local c = s.textColor
		if not c then c = {} s.textColor = c end
		c[1], c[2], c[3], c[4] = r, g, b, a or 1
	end,
	GetTextColor = function(s) local c = s.textColor if not c then return 1, 1, 1, 1 end return c[1], c[2], c[3], c[4] end,
	-- the pointer is over a frame and every frame it stands in
	IsMouseOver = function(s)
		if s.over then return true end
		local hover = rawget(_G, "HOVER")
		local f = type(hover) == "table" and hover or nil
		while f do
			if f == s then return true end
			f = f.parent
		end
		return false
	end,
	IsMouseMotionFocus = function(s) return s:IsMouseOver() end,
	SetDesaturated = function(s, on) s.desat = on and true or false end,
	IsDesaturated = function(s) return s.desat == true end,
	SetDesaturation = function(s, v) s.desaturation = tonumber(v) or 0; s.desat = s.desaturation > 0 end,
	GetDesaturation = function(s) return s.desaturation or (s.desat and 1 or 0) end,
	SetHorizTile = function(s, on) s.horizTile = not not on end,
	GetHorizTile = function(s) return s.horizTile == true end,
	SetVertTile = function(s, on) s.vertTile = not not on end,
	GetVertTile = function(s) return s.vertTile == true end,
	SetAtlas = function(s, name) s.atlas = name end,
	SetColorTexture = function(s, r, g, b, a) s.atlas, s.texture, s.colour = nil, nil, { r, g, b, a or 1 } end,
	SetTexture = function(s, file) s.atlas, s.texture = nil, file end,
	GetTexture = function(s) return s.texture end,
	GetTextureFilePath = function(s) return type(s.texture) == "string" and s.texture or nil end,
	SetSpriteSheetCell = function(s, row, col, numRows, numCols) s.spriteCell = { row, col, numRows, numCols } end,
	ClearTextureSlice = function(s) s.sliceMode, s.sliceMargins = nil, nil end,
	SetMask = function(s, path) s.maskPath = path end,
	AddMaskTexture = function(s, mask) s.masks = s.masks or {}; s.masks[#s.masks + 1] = mask end,
	RemoveMaskTexture = function(s, mask)
		if not s.masks then return end
		for i = #s.masks, 1, -1 do if s.masks[i] == mask then table.remove(s.masks, i) end end
	end,
	GetMaskTexture = function(s, i) return s.masks and s.masks[i] or nil end,
	GetNumMaskTextures = function(s) return #(s.masks or {}) end,
	SetPoint = function(s, ...)
		local n = select("#", ...)
		local a1, a2, a3, a4, a5 = ...
		local point = a1 or "CENTER"
		local rel, relPoint, x, y
		if n <= 1 then
			rel, relPoint, x, y = s.parent, point, 0, 0
		elseif type(a2) == "number" then
			rel, relPoint, x, y = s.parent, point, a2, a3 or 0
		elseif n == 2 then
			rel, relPoint, x, y = a2, point, 0, 0
		elseif type(a3) == "number" then
			rel, relPoint, x, y = a2, point, a3, a4 or 0
		else
			rel, relPoint, x, y = a2, a3 or point, a4 or 0, a5 or 0
		end
		if type(rel) == "string" then rel = _G[rel] end
		SIM_SECURITY.anchor(s, rel)
		s.allPoints = nil
		for i = #s.points, 1, -1 do
			if s.points[i][1] == point then table.remove(s.points, i) end
		end
		local rec = { point, rel, relPoint, x, y }
		s.points[#s.points + 1] = rec
		s.point = rec
		s.pts = s.pts or {}
		s.pts[point] = { x or 0, y or 0 }
		if type(rel) == "table" then s.anchor = rel end
		if point == "TOPRIGHT" then s.rx, s.ry = x, y end
		if point == "CENTER" then s.cx, s.cy = x, y end
		if point == "TOPLEFT" then s.ox, s.oy = x, y end
	end,
	ClearAllPoints = function(s)
		s.pts, s.point, s.points, s.allPoints = nil, nil, {}, nil
	end,
	SetAllPoints = function(s, to)
		local target = (type(to) == "table" and to) or (type(to) == "string" and _G[to]) or s.parent
		SIM_SECURITY.anchor(s, target)
		s.allPoints = to or true
		s.points = {
			{ "TOPLEFT", target, "TOPLEFT", 0, 0 },
			{ "BOTTOMRIGHT", target, "BOTTOMRIGHT", 0, 0 },
		}
		s.point = s.points[2]
	end,
	GetNumPoints = function(s) return #s.points end,
	GetPoint = function(s, i)
		local p = s.points[i or 1]
		if not p then return nil end
		return p[1], p[2], p[3], p[4], p[5]
	end,
	GetPointByName = function(s, name)
		for _, p in ipairs(s.points) do
			if p[1] == name then return p[1], p[2], p[3], p[4], p[5] end
		end
	end,
	ClearPoint = function(s, name)
		for i = #s.points, 1, -1 do
			if s.points[i][1] == name then table.remove(s.points, i) end
		end
	end,
	AdjustPointsOffset = function(s, dx, dy)
		for _, p in ipairs(s.points) do p[4], p[5] = (p[4] or 0) + (dx or 0), (p[5] or 0) + (dy or 0) end
	end,
	SetPointsOffset = function(s, x, y)
		for _, p in ipairs(s.points) do p[4], p[5] = x or 0, y or 0 end
	end,
	ClearPointsOffset = function(s)
		for _, p in ipairs(s.points) do p[4], p[5] = 0, 0 end
	end,
	SetClampedToScreen = function(s, c) s.clamped = not not c end,
	IsClampedToScreen = function(s) return s.clamped == true end,
	SetClampRectInsets = function(s, l, r, t, b) s.clampInsets = { l or 0, r or 0, t or 0, b or 0 } end,
	GetClampRectInsets = function(s) local c = s.clampInsets return c and c[1] or 0, c and c[2] or 0, c and c[3] or 0, c and c[4] or 0 end,
	SetClipsChildren = function(s, on) s.clips = not not on end,
	DoesClipChildren = function(s) return s.clips == true end,
	SetMovable = function(s, on) s.movable = not not on end,
	IsMovable = function(s) return s.movable == true end,
	SetResizable = function(s, on) s.resizable = not not on end,
	IsResizable = function(s) return s.resizable == true end,
	SetResizeBounds = function(s, minW, minH, maxW, maxH) s.resizeBounds = { minW or 0, minH or 0, maxW or 0, maxH or 0 } end,
	GetResizeBounds = function(s) local r = s.resizeBounds return r and r[1] or 0, r and r[2] or 0, r and r[3] or 0, r and r[4] or 0 end,
	SetToplevel = function(s, on) s.toplevel = not not on end,
	IsToplevel = function(s) return s.toplevel == true end,
	SetUserPlaced = function(s, on) s.userPlaced = not not on end,
	IsUserPlaced = function(s) return s.userPlaced == true end,
	SetDontSavePosition = function(s, on) s.dontSavePos = not not on end,
	GetDontSavePosition = function(s) return s.dontSavePos == true end,
	SetHitRectInsets = function(s, l, r, t, b) s.hitInsets = { l or 0, r or 0, t or 0, b or 0 } end,
	GetHitRectInsets = function(s) local h = s.hitInsets return h and h[1] or 0, h and h[2] or 0, h and h[3] or 0, h and h[4] or 0 end,
	SetIgnoringChildrenForBounds = function(s, on) s.ignoreChildBounds = not not on end,
	IsIgnoringChildrenForBounds = function(s) return s.ignoreChildBounds == true end,
	SetFlattensRenderLayers = function(s, on) s.flattenLayers = not not on end,
	GetFlattensRenderLayers = function(s) return s.flattenLayers == true end,
	GetEffectivelyFlattensRenderLayers = function(s) return s.flattenLayers == true end,
	SetIsFrameBuffer = function(s, on) s.frameBuffer = not not on end,
	IsFrameBuffer = function(s) return s.frameBuffer == true end,
	SetDrawLayer = function(s, layer, sub) s.drawLayer, s.drawSubLevel = layer, sub or 0 end,
	GetDrawLayer = function(s) return s.drawLayer or "ARTWORK", s.drawSubLevel or 0 end,
	EnableDrawLayer = function(s, layer) s._disabledLayers = s._disabledLayers or {}; s._disabledLayers[layer] = false end,
	DisableDrawLayer = function(s, layer) s._disabledLayers = s._disabledLayers or {}; s._disabledLayers[layer] = true end,
	SetDrawLayerEnabled = function(s, layer, on) s._disabledLayers = s._disabledLayers or {}; s._disabledLayers[layer] = not on end,
	IsDrawLayerEnabled = function(s, layer) return not (s._disabledLayers and s._disabledLayers[layer]) end,
	SetHyperlinksEnabled = function(s, on) s.hyperlinks = not not on end,
	GetHyperlinksEnabled = function(s) return s.hyperlinks == true end,
	SetHyperlinkPropagateToParent = function(s, on) s.propHyperlinks = not not on end,
	DoesHyperlinkPropagateToParent = function(s) return s.propHyperlinks == true end,
	SetCollapsesLayout = function(s, on) s.collapsesLayout = not not on end,
	CollapsesLayout = function(s) return s.collapsesLayout == true end,
	IsCollapsed = function(s) return s.collapsesLayout == true and not s.shown end,
	SetRoundLayoutToNearestPixel = function(s, on) s.roundLayout = not not on end,
	GetRoundLayoutToNearestPixel = function(s) return s.roundLayout == true end,
	IsAnchoringRestricted = function() return false end,
	IsAnchoringSecret = function() return false end,
	GetSourceLocation = function() return "" end,
	FocusEnter = function(s) TRIGGER(s, "OnEnter") end,
	FocusExit = function(s) TRIGGER(s, "OnLeave") end,
	SetOnUpdateMode = function(s, m) s.onUpdateMode = m end,
	GetOnUpdateMode = function(s) return s.onUpdateMode or 0 end,
	SetWindow = function(s, w) s._window = w end,
	GetWindow = function(s) return s._window end,
	DesaturateHierarchy = function(s, v) s.desaturation = tonumber(v) or 0 end,
	RotateTextures = function(s, rad) s.rotation = rad end,
	IsDragging = function(s) return s.dragging == true end,
	AbortDrag = function(s) s.dragging = false end,
	InterceptStartDrag = function() return false end,
	RegisterForDrag = function(s, ...) s.dragButtons = { ... } end,
	RegisterForMouse = function(s, ...) s.mouseButtons = { ... } end,
	SetMotionScriptsWhileDisabled = function(s, on) s.motionWhileDisabled = not not on end,
	GetMotionScriptsWhileDisabled = function(s) return s.motionWhileDisabled == true end,
	GetTextWidth = function(s) local fs = s.fontString return fs and fs:GetStringWidth() or (#tostring(s.text or "") * 6) end,
	GetTextHeight = function(s) local fs = s.fontString return fs and fs:GetStringHeight() or 12 end,
	StartMoving = function(s) s.moving = true end,
	StartSizing = function(s) s.sizing = true end,
	StopMovingOrSizing = function(s)
		s.moving, s.sizing = false, false
	end,
	SetID = function(s, id) s.id = id end, GetID = function(s) return s.id or 0 end,
	SetButtonState = function(s, state) s.buttonState = state end, GetButtonState = function(s) return s.buttonState or "NORMAL" end,
	SetNormalTexture = function(s, t) setPartTexture(s, "normal", t) end,
	SetCheckedTexture = function(s, t) setPartTexture(s, "checked", t) end,
	GetCheckedTexture = function(s) return getPartTexture(s, "checked") end,
	SetDisabledCheckedTexture = function(s, t) setPartTexture(s, "disabledChecked", t) end,
	GetDisabledCheckedTexture = function(s) return getPartTexture(s, "disabledChecked") end,
	Raise = function(s) end,
	Lower = function(s) end,
	SetAltArrowKeyMode = function(s, on) s.altArrowKeyMode = not not on end,
	GetAltArrowKeyMode = function(s) return s.altArrowKeyMode == true end,
	SetTextureSliceMode = function(s, mode) s.sliceMode = mode end,
	GetTextureSliceMode = function(s) return s.sliceMode or 0 end,
	SetTextureSliceMargins = function(s, l, t, r, b) s.sliceMargins = { l or 0, t or 0, r or 0, b or 0 } end,
	GetTextureSliceMargins = function(s) local m = s.sliceMargins or { 0, 0, 0, 0 } return m[1], m[2], m[3], m[4] end,
	SetEnabled = function(s, on) s.enabled = on and true or false end, IsEnabled = function(s) return s.enabled end,

	GetChecked = function(s) return s.checked == true end,
	SetChecked = function(s, on) s.checked = not not on end,
	SetPromptInputIconKey = function(s, idx, key) s.promptInputIconKey = key or idx end,
	SetPromptText = function(s, text) s.promptText = text end,
	SetPromptTextColor = function(s, r, g, b, a) s.promptTextColor = { r, g, b, a or 1 } end,
	RefreshInputPromptSize = function(s) end,
	UpdateExtended = function(s) end,
	IsExtended = function(s) return false end,
	UpdateNewItem = function(s) end,
	UpdateJunkItem = function(s) end,
	UpdateQuestItem = function(s) end,
	UpdateCooldown = function(s) end,
	SetSwipeTexture = function(s, tex) s.swipeTexture = tex end,
	SetSwipeColor = function(s, r, g, b, a) s.swipeColor = { r, g, b, a or 1 } end,
	SetCooldown = function(s, start, dur) s.cooldownStart, s.cooldownDuration = start or 0, dur or 0 end,
	SetCooldownDuration = function(s, dur) s.cooldownStart, s.cooldownDuration = GetTime(), dur or 0 end,
	SetCooldownUNIX = function(s, start, dur) s.cooldownStart, s.cooldownDuration = start or 0, dur or 0 end,
	SetCooldownFromExpirationTime = function(s, exp, dur) s.cooldownStart, s.cooldownDuration = (exp or 0) - (dur or 0), dur or 0 end,
	SetCooldownFromDurationObject = function(s, obj)
		if type(obj) == "table" and obj.GetTotalDuration then s.cooldownStart, s.cooldownDuration = GetTime(), obj:GetTotalDuration() or 0 end
	end,
	GetCooldownTimes = function(s) return (s.cooldownStart or 0) * 1000, (s.cooldownDuration or 0) * 1000 end,
	GetCooldownDuration = function(s) return (s.cooldownDuration or 0) * 1000 end,
	GetCooldownDisplayDuration = function(s) return (s.cooldownDuration or 0) * 1000 end,
	SetDrawSwipe = function(s, on) s.drawSwipe = not not on end,
	GetDrawSwipe = function(s) return s.drawSwipe ~= false end,
	SetDrawEdge = function(s, on) s.drawEdge = on and true or false end,
	GetDrawEdge = function(s) return s.drawEdge == true end,
	SetDrawBling = function(s, on) s.drawBling = on and true or false end,
	GetDrawBling = function(s) return s.drawBling ~= false end,
	SetEdgeTexture = function(s, tex) s.edgeTexture = tex end,
	SetEdgeColor = function(s, r, g, b, a) s.edgeColor = { r, g, b, a or 1 } end,
	SetEdgeScale = function(s, sc) s.edgeScale = tonumber(sc) or 1 end,
	GetEdgeScale = function(s) return s.edgeScale or 1 end,
	SetBlingTexture = function(s, tex) s.blingTexture = tex end,
	SetUseCircularEdge = function(s, on) s.circularEdge = not not on end,
	SetUseAuraDisplayTime = function(s, on) s.useAuraDisplayTime = not not on end,
	GetUseAuraDisplayTime = function(s) return s.useAuraDisplayTime == true end,
	SetReverse = function(s, on) s.cdReverse = not not on end,
	GetReverse = function(s) return s.cdReverse == true end,
	SetHideCountdownNumbers = function(s, on) s.hideCountdown = on and true or false end,
	GetHideCountdownNumbers = function(s) return s.hideCountdown == true end,
	SetCountdownFont = function(s, f) s.countdownFont = f end,
	GetCountdownFontString = function(s) return part(s, "countdownText") end,
	SetCountdownAbbrevThreshold = function(s, t) s.cdAbbrev = tonumber(t) or 0 end,
	GetCountdownAbbrevThreshold = function(s) return s.cdAbbrev or 0 end,
	SetMinimumCountdownDuration = function(s, d) s.cdMinDur = tonumber(d) or 0 end,
	GetMinimumCountdownDuration = function(s) return s.cdMinDur or 0 end,
	SetTexCoordRange = function(s, lo, hi) s.cdTexRange = { lo, hi } end,
	Resume = function(s) s._paused = false end,
	SetPaused = function(s, on) s._paused = not not on end,
	SetReverseFill = function(s, on) s.reverseFill = on and true or false end,
	GetReverseFill = function(s) return s.reverseFill == true end,
	-- StatusBar & Slider stateful methods
	SetMinMaxValues = function(s, lo, hi) s.minVal, s.maxVal = tonumber(lo) or 0, tonumber(hi) or 1; TRIGGER(s, "OnMinMaxChanged", s.minVal, s.maxVal) end,
	GetMinMaxValues = function(s) return s.minVal or 0, s.maxVal or 1 end,
	SetValue = function(s, v)
		local nv = tonumber(v) or 0
		if s.minVal and nv < s.minVal then nv = s.minVal end
		if s.maxVal and nv > s.maxVal then nv = s.maxVal end
		if nv == (s._sbVal or 0) then s._sbVal = nv; return end
		s._sbVal = nv
		TRIGGER(s, "OnValueChanged", s._sbVal, false)
	end,
	GetValue = function(s) return s._sbVal or (type(s.value) == "number" and s.value) or 0 end,
	SetOrientation = function(s, o) s.orientation = o end,
	GetOrientation = function(s) return s.orientation or "HORIZONTAL" end,
	SetObeyStepOnDrag = function(s, on) s.obeyStep = not not on end,
	GetObeyStepOnDrag = function(s) return s.obeyStep == true end,
	SetStepsPerPage = function(s, n) s.stepsPerPage = tonumber(n) or 1 end,
	GetStepsPerPage = function(s) return s.stepsPerPage or 1 end,
	IsDraggingThumb = function(s) return s.draggingThumb == true end,
	SetStatusBarTexture = function(s, t)
		s.statusBarTexture = t
		if type(t) == "string" or type(t) == "number" then
			s._sbTex = s._sbTex or region(s, "Texture")
			s._sbTex:SetTexture(t)
		elseif type(t) == "table" then
			s._sbTex = t
		end
	end,
	SetStatusBarColor = function(s, r, g, b, a)
		if not s._sbTex then return end
		s.statusBarColor = { r or 1, g or 1, b or 1, a or 1 }
		s._sbTex:SetVertexColor(r or 1, g or 1, b or 1, a or 1)
	end,
	GetStatusBarColor = function(s)
		if not s._sbTex then return 1, 1, 1, 1 end
		local c = s.statusBarColor
		return c and c[1] or 1, c and c[2] or 1, c and c[3] or 1, c and c[4] or 1
	end,
	SetFillStyle = function(s, fs) s.fillStyle = fs end,
	GetFillStyle = function(s) return s.fillStyle or "STANDARD" end,
	SetRotatesTexture = function(s, on) s.rotatesTexture = not not on end,
	GetRotatesTexture = function(s) return s.rotatesTexture == true end,
	SetStatusBarDesaturated = function(s, on) s.sbDesat = not not on end,
	IsStatusBarDesaturated = function(s) return s.sbDesat == true end,
	SetStatusBarDesaturation = function(s, v) s.sbDesatVal = tonumber(v) or 0; s.sbDesat = s.sbDesatVal > 0 end,
	GetStatusBarDesaturation = function(s) return s.sbDesatVal or (s.sbDesat and 1 or 0) end,
	SetColorFill = function(s, r, g, b, a) s.statusBarColor = { r or 1, g or 1, b or 1, a or 1 } end,
	SetRenderMode = function(s, m) s.renderMode = m end,
	GetRenderMode = function(s) return s.renderMode or 0 end,
	GetInterpolatedValue = function(s) return s.value or 0 end,
	IsInterpolating = function() return false end,
	SetToTargetValue = function() end,
	SetTimerDuration = function(s, d) s.timerDuration = d end,
	GetTimerDuration = function(s) return s.timerDuration end,
	-- EditBox stateful methods
	GetNumber = function(s) return tonumber(s.text) or 0 end,
	SetNumber = function(s, n) s:SetText(tostring(tonumber(n) or 0)) end,
	Insert = function(s, t) s:SetText(tostring(s.text or "") .. tostring(t or "")) end,
	HasText = function(s) return type(s.text) == "string" and #s.text > 0 end,
	GetNumLetters = function(s) return #tostring(s.text or "") end,
	GetDisplayText = function(s) return tostring(s.text or "") end,
	SetCursorPosition = function(s, pos) s.cursorPos = tonumber(pos) or 0 end,
	GetCursorPosition = function(s) return s.cursorPos or #tostring(s.text or "") end,
	GetUTF8CursorPosition = function(s) return s:GetCursorPosition() end,
	HighlightText = function(s, a, b) s.highlightRange = { a or 0, b or #tostring(s.text or "") } end,
	ClearHighlightText = function(s) s.highlightRange = nil end,
	SetHighlightColor = function(s, r, g, b, a) s.highlightColor = { r or 1, g or 1, b or 1, a or 1 } end,
	GetHighlightColor = function(s) local c = s.highlightColor return c and c[1] or 1, c and c[2] or 1, c and c[3] or 1, c and c[4] or 1 end,
	SetAutoFocus = function(s, on) s.autoFocus = not not on end,
	IsAutoFocus = function(s) return s.autoFocus ~= false end,
	SetMultiLine = function(s, on) s.multiLine = not not on end,
	IsMultiLine = function(s) return s.multiLine == true end,
	SetNumeric = function(s, on) s.numeric = not not on end,
	IsNumeric = function(s) return s.numeric == true end,
	SetNumericFullRange = function(s, on) s.numericFullRange = not not on end,
	IsNumericFullRange = function(s) return s.numericFullRange == true end,
	SetPassword = function(s, on) s.password = not not on end,
	IsPassword = function(s) return s.password == true end,
	SetMaxLetters = function(s, n) s.maxLetters = tonumber(n) or 0 end,
	GetMaxLetters = function(s) return s.maxLetters or 0 end,
	SetMaxBytes = function(s, n) s.maxBytes = tonumber(n) or 0 end,
	GetMaxBytes = function(s) return s.maxBytes or 0 end,
	SetHistoryLines = function(s, n) s.historyMax = tonumber(n) or 0 end,
	GetHistoryLines = function(s) return s.historyMax or 0 end,
	AddHistoryLine = function(s, line) s._history = s._history or {}; s._history[#s._history + 1] = tostring(line or "") end,
	ClearHistory = function(s) s._history = {} end,
	SetTextInsets = function(s, l, r, t, b) s.textInsets = { l or 0, r or 0, t or 0, b or 0 } end,
	GetTextInsets = function(s) local i = s.textInsets return i and i[1] or 0, i and i[2] or 0, i and i[3] or 0, i and i[4] or 0 end,
	SetBlinkSpeed = function(s, sp) s.blinkSpeed = tonumber(sp) or 0.5 end,
	GetBlinkSpeed = function(s) return s.blinkSpeed or 0.5 end,
	SetAlphabeticOnly = function(s, on) s.alphaOnly = not not on end,
	IsAlphabeticOnly = function(s) return s.alphaOnly == true end,
	SetCountInvisibleLetters = function(s, on) s.countInvis = not not on end,
	IsCountInvisibleLetters = function(s) return s.countInvis == true end,
	SetSecureText = function(s, on) s.secureText = not not on end,
	IsSecureText = function(s) return s.secureText == true end,
	GetInputLanguage = function(s) return s.inputLang or "ROMAN" end,
	ToggleInputLanguage = function(s) s.inputLang = (s.inputLang == "NATIVE") and "ROMAN" or "NATIVE" end,
	IsInIMECompositionMode = function() return false end,
	ResetInputMode = function() end,
	SetVisibleTextByteLimit = function(s, n) s.visByteLimit = tonumber(n) or 0 end,
	GetVisibleTextByteLimit = function(s) return s.visByteLimit or 0 end,
	SetSecurityDisablePaste = function(s, on) s.secDisablePaste = not not on end,
	SetSecurityDisableSetText = function(s, on) s.secDisableSetText = not not on end,
	-- Line stateful methods
	SetThickness = function(s, th) s.thickness = tonumber(th) or 1 end,
	GetThickness = function(s) return s.thickness or 1 end,
	SetStartPoint = function(s, pt, rel, x, y) s.startPoint = { pt or "CENTER", rel or s.parent, x or 0, y or 0 } end,
	GetStartPoint = function(s) local p = s.startPoint if p then return p[1], p[2], p[3], p[4] end return "CENTER", s.parent, 0, 0 end,
	SetEndPoint = function(s, pt, rel, x, y) s.endPoint = { pt or "CENTER", rel or s.parent, x or 0, y or 0 } end,
	GetEndPoint = function(s) local p = s.endPoint if p then return p[1], p[2], p[3], p[4] end return "CENTER", s.parent, 0, 0 end,
	SetHitRectThickness = function(s, th) s.hitRectThickness = tonumber(th) or 0 end,
	GetHitRectThickness = function(s) return s.hitRectThickness or 0 end,
	-- ColorSelect & SimpleHTML methods
	SetColorRGB = function(s, r, g, b) s._rgb = { r or 1, g or 1, b or 1 } TRIGGER(s, "OnColorSelect", r, g, b) end,
	GetColorRGB = function(s) local c = s._rgb return c and c[1] or 1, c and c[2] or 1, c and c[3] or 1 end,
	SetColorHSV = function(s, h, sat, v) s._hsv = { h or 0, sat or 0, v or 1 } end,
	GetColorHSV = function(s) local c = s._hsv return c and c[1] or 0, c and c[2] or 0, c and c[3] or 1 end,
	SetColorAlpha = function(s, a) s._colorAlpha = tonumber(a) or 1 end,
	GetColorAlpha = function(s) return s._colorAlpha ~= nil and s._colorAlpha or 1 end,
	SetColorWheelTexture = function(s, t) setPartTexture(s, "colorWheel", t) end,
	GetColorWheelTexture = function(s) return getPartTexture(s, "colorWheel") end,
	ClearColorWheelTexture = function(s) s.colorWheel = nil end,
	SetColorWheelThumbTexture = function(s, t) setPartTexture(s, "colorWheelThumb", t) end,
	GetColorWheelThumbTexture = function(s) return getPartTexture(s, "colorWheelThumb") end,
	SetColorValueTexture = function(s, t) setPartTexture(s, "colorValue", t) end,
	GetColorValueTexture = function(s) return getPartTexture(s, "colorValue") end,
	SetColorValueThumbTexture = function(s, t) setPartTexture(s, "colorValueThumb", t) end,
	GetColorValueThumbTexture = function(s) return getPartTexture(s, "colorValueThumb") end,
	SetColorAlphaTexture = function(s, t) setPartTexture(s, "colorAlpha", t) end,
	GetColorAlphaTexture = function(s) return getPartTexture(s, "colorAlpha") end,
	SetColorAlphaThumbTexture = function(s, t) setPartTexture(s, "colorAlphaThumb", t) end,
	GetColorAlphaThumbTexture = function(s) return getPartTexture(s, "colorAlphaThumb") end,
	GetContentHeight = function(s) return s.h or 12 end,
	SetHyperlinkFormat = function(s, fmt) s.hyperlinkFormat = fmt end,
	GetHyperlinkFormat = function(s) return s.hyperlinkFormat or "%s" end,
	GetTextData = function(s) return { { text = tostring(s.text or "") } } end,
	SetStartDelay = function(s, d) s.startDelay = tonumber(d) or 0 end,
	GetStartDelay = function(s) return s.startDelay or 0 end,
	SetEndDelay = function(s, d) s.endDelay = tonumber(d) or 0 end,
	GetEndDelay = function(s) return s.endDelay or 0 end,
	SetDuration = function(s, d) s.duration = tonumber(d) or 0 end,
	GetDuration = function(s) return s.duration or 0 end,
	SetOrder = function(s, o) s.order = tonumber(o) or 1 end,
	GetOrder = function(s) return s.order or 1 end,
	SetSmoothing = function(s, sm) s.smoothing = sm end,
	GetSmoothing = function(s) return s.smoothing or "NONE" end,
	SetFromAlpha = function(s, v) s.fromAlpha = tonumber(v) or 0 end,
	GetFromAlpha = function(s) return s.fromAlpha or 0 end,
	SetScaleFrom = function(s, x, y) s.scaleFrom = { x or 1, y or 1 } end,
	GetScaleFrom = function(s) local sf = s.scaleFrom return sf and sf[1] or 1, sf and sf[2] or 1 end,
	SetScaleTo = function(s, x, y) s.scaleTo = { x or 1, y or 1 } end,
	GetScaleTo = function(s) local st = s.scaleTo return st and st[1] or 1, st and st[2] or 1 end,
	SetOffset = function(s, x, y) s.animOffset = { x or 0, y or 0 } end,
	GetOffset = function(s) local o = s.animOffset return o and o[1] or 0, o and o[2] or 0 end,
	SetDegrees = function(s, deg) s.degrees = tonumber(deg) or 0 end,
	GetDegrees = function(s) return s.degrees or 0 end,
	SetRadians = function(s, rad) s.degrees = math.deg(tonumber(rad) or 0) end,
	GetRadians = function(s) return math.rad(s.degrees or 0) end,
	SetOrigin = function(s, point, x, y) s.animOrigin = { point, x or 0, y or 0 } end,
	GetOrigin = function(s) local o = s.animOrigin return o and o[1] or "CENTER", o and o[2] or 0, o and o[3] or 0 end,
	SetChildKey = function(s, k) s.childKey = k end,
	GetChildKey = function(s) return s.childKey end,
	SetTargetKey = function(s, k) s.targetKey = k end,
	GetTargetKey = function(s) return s.targetKey end,
	SetValueStep = function(s, v) s.valueStep = tonumber(v) or 0 end,
	GetValueStep = function(s) return s.valueStep or 0 end,
	HasScript = function(_, k) return KNOWN_SCRIPTS[k] == true end,
	EnableMouse = function(s, on) s.mouse = not not on; s.mouseClick = s.mouse; s.mouseMotion = s.mouse end,
	IsMouseEnabled = function(s) return s.mouse == true end,
	EnableMouseMotion = function(s, on) s.mouseMotion = not not on end,
	SetMouseMotionEnabled = function(s, on) s.mouseMotion = not not on end,
	IsMouseMotionEnabled = function(s) return s.mouseMotion == true end,
	SetMouseClickEnabled = function(s, on) s.mouseClick = not not on end,
	IsMouseClickEnabled = function(s) return s.mouseClick == true end,
	EnableMouseWheel = function(s, on) s.mouseWheel = not not on end,
	SetMouseWheelEnabled = function(s, on) s.mouseWheel = not not on end,
	IsMouseWheelEnabled = function(s) return s.mouseWheel == true end,
	IsHighlightLocked = function(s) return s.highlightLocked == true end,
	SetHighlightLocked = function(s, on) s.highlightLocked = not not on end,
	LockHighlight = function(s) s.highlightLocked = true end,
	UnlockHighlight = function(s) s.highlightLocked = false end,
	SetScrollChild = function(s, c) s.child = c; s:UpdateScrollChildRect() end,
	GetScrollChild = function(s) return s.child end,
	UpdateScrollChildRect = function(s)
		local c = s.child
		if not c then return end
		local x = math.max(0, (c.w or 0) - (s.w or 0))
		local y = math.max(0, (c.h or 0) - (s.h or 0))
		if x ~= (s.hrange or 0) or y ~= (s.range or 0) then
			s.hrange, s.range = x, y
			TRIGGER(s, "OnScrollRangeChanged", x, y)
		end
	end,
	GetStatusBarTexture = function(s) s._sbTex = s._sbTex or region(s, "Texture") return s._sbTex end,
	SetAttribute = function(s, k, v)
		s.attrs[k] = v
		TRIGGER(s, "OnAttributeChanged", k, v)
	end,
	GetAttribute = function(s, k) return s.attrs[k] end,
	SetAttributeNoHandler = function(s, k, v) s.attrs[k] = v end,
	ClearAttribute = function(s, k) s.attrs[k] = nil end,
	ClearAttributes = function(s) s.attrs = {} end,
	ExecuteAttribute = function(s, name, ...)
		local fn = s.attrs[name]
		if type(fn) == "function" then return fn(s, ...) end
	end,
	SetPassThroughButtons = function(s, ...) s._passThroughButtons = { ... } end,
	ShouldButtonPassThrough = function(s, btn)
		for _, b in ipairs(s._passThroughButtons or {}) do if b == btn then return true end end
		return false
	end,
	SetPropagateMouseMotion = function(s, on) s._propagateMouseMotion = not not on end,
	CanPropagateMouseMotion = function(s) return s._propagateMouseMotion == true end,
	SetPropagateMouseClicks = function(s, on) s._propagateMouseClicks = not not on end,
	CanPropagateMouseClicks = function(s) return s._propagateMouseClicks == true end,
	-- ScrollingMessageFrame / MessageFrame full stateful API
	AddMessage = function(s, text, r, g, b, id, accessID, extraData)
		s._messages = s._messages or {}
		local maxL = s.maxLines or 120
		if maxL > 0 and #s._messages >= maxL then table.remove(s._messages, 1) end
		s._messages[#s._messages + 1] = { tostring(text or ""), r or 1, g or 1, b or 1, id, accessID, extraData, GetTime() }
	end,
	BackFillMessage = function(s, text, r, g, b, id, accessID, extraData)
		s._messages = s._messages or {}
		table.insert(s._messages, 1, { tostring(text or ""), r or 1, g or 1, b or 1, id, accessID, extraData, GetTime() })
	end,
	Clear = function(s) s._messages = {}; s._scrollOffset = 0; s.cooldownStart, s.cooldownDuration = 0, 0 end,
	GetNumMessages = function(s) return #(s._messages or {}) end,
	GetMessageInfo = function(s, i)
		local m = s._messages and s._messages[i]
		if m then return m[1], m[2], m[3], m[4], m[5], m[6], m[7] end
	end,
	ForEachMessage = function(s, fn)
		for i, m in ipairs(s._messages or {}) do fn(m[1], m[2], m[3], m[4], m[5], m[6], m[7], i) end
	end,
	RemoveMessagesByPredicate = function(s, pred)
		if not s._messages then return end
		for i = #s._messages, 1, -1 do
			local m = s._messages[i]
			if pred(m[1], m[2], m[3], m[4], m[5]) then table.remove(s._messages, i) end
		end
	end,
	AdjustMessageColors = function(s, fn)
		for _, m in ipairs(s._messages or {}) do
			local chg, r, g, b = fn(m[1], m[2], m[3], m[4], m[5])
			if chg then m[2], m[3], m[4] = r, g, b end
		end
	end,
	SetScrollAllowed = function(s, on) s._scrollAllowed = not not on end,
	IsScrollAllowed = function(s) return s._scrollAllowed ~= false end,
	GetMaxScrollRange = function(s) return math.max(0, #(s._messages or {}) - 1) end,
	GetScrollOffset = function(s) return s._scrollOffset or 0 end,
	SetScrollOffset = function(s, off)
		local maxR = s:GetMaxScrollRange()
		s._scrollOffset = math.max(0, math.min(maxR, tonumber(off) or 0))
		if s._onScrollChanged then s._onScrollChanged(s, s._scrollOffset) end
	end,
	-- PlayerModel / DressUpModel stateful methods
	SetUnit = function(s, unit, blend, useNativeForm) s._modelUnit = unit end,
	SetDisplayInfo = function(s, id) s._displayID = id end,
	GetDisplayInfo = function(s) return s._displayID or 0 end,
	SetCreature = function(s, id) s._creatureID = id end,
	SetModel = function(s, path) s._modelPath = path end,
	GetModelFileID = function(s) return s._modelFileID or 0 end,
	ClearModel = function(s) s._modelUnit, s._modelPath, s._displayID = nil, nil, nil end,
	RefreshUnit = function() end,
	RefreshCamera = function() end,
	SetCamDistanceScale = function(s, sc) s._camDistScale = tonumber(sc) or 1 end,
	SetPortraitZoom = function(s, z) s._portraitZoom = tonumber(z) or 0 end,
	SetRotation = function(s, r) s._facing = tonumber(r) or 0 end,
	SetFacing = function(s, r) s._facing = tonumber(r) or 0 end,
	GetFacing = function(s) return s._facing or 0 end,
	SetAnimation = function(s, anim, var) s._anim = anim end,
	FreezeAnimation = function(s, anim, var, frame) s._anim = anim end,
	SetModelScale = function(s, sc) s._modelScale = tonumber(sc) or 1 end,
	GetModelScale = function(s) return s._modelScale or 1 end,
	SetPosition = function(s, x, y, z) s._mpos = { x or 0, y or 0, z or 0 } end,
	GetPosition = function(s) local p = s._mpos or { 0, 0, 0 }; return p[1], p[2], p[3] end,
	SetKeepModelOnHide = function(s, on) s._keepModel = not not on end,
	GetKeepModelOnHide = function(s) return s._keepModel == true end,
	SetCustomCamera = function(s, c) s._customCam = c end,
	SetCamera = function(s, c) s._cam = c end,
	SetModelAlpha = function(s, a) s._modelAlpha = tonumber(a) or 1 end,
	GetModelAlpha = function(s) return s._modelAlpha or 1 end,
	SetTransform = function() end,
	ClearTransform = function() end,
	-- ScrollUp/Down/PageUp/PageDown/ScrollToTop/Bottom live on ScrollingMsgMT so Slider never leaks ScrollUp functions
	ScrollByAmount = function(s, delta) s:SetScrollOffset((s._scrollOffset or 0) + (tonumber(delta) or 0)) end,
	AtTop = function(s) return (s._scrollOffset or 0) >= s:GetMaxScrollRange() end,
	AtBottom = function(s) return (s._scrollOffset or 0) == 0 end,
	GetNumVisibleLines = function(s) return math.max(1, math.floor((s.h or 120) / 14)) end,
	SetFading = function(s, on) s._fading = not not on end,
	GetFading = function(s) return s._fading ~= false end,
	SetTimeVisible = function(s, sec) s._timeVisible = tonumber(sec) or 120 end,
	GetTimeVisible = function(s) return s._timeVisible or 120 end,
	SetFadeDuration = function(s, sec) s._fadeDuration = tonumber(sec) or 3 end,
	GetFadeDuration = function(s) return s._fadeDuration or 3 end,
	SetFadePower = function(s, p) s._fadePower = tonumber(p) or 1 end,
	GetFadePower = function(s) return s._fadePower or 1 end,
	SetInsertMode = function(s, mode) s._insertMode = mode end,
	GetInsertMode = function(s) return s._insertMode or "BOTTOM" end,
	SetTextCopyable = function(s, on) s._copyable = not not on end,
	IsTextCopyable = function(s) return s._copyable == true end,
	IsSelectingText = function() return false end,
	ResetAllFadeTimes = function(s) end,
	HasMessageByID = function(s, id)
		for _, m in ipairs(s._messages or {}) do if m[5] == id then return true end end
		return false
	end,
	ResetMessageFadeByID = function(s, id) end,
	GetFontStringByID = function(s, id) return part(s, "msg_" .. tostring(id)) end,
	SetOnScrollChangedCallback = function(s, cb) s._onScrollChanged = cb end,
	GetOnScrollChangedCallback = function(s) return s._onScrollChanged end,
	AddOnDisplayRefreshedCallback = function(s, cb) s._onDisplayRefreshed = cb end,
	-- MinimapFrame full API
	SetMaskTexture = function(s, tex) s._maskTexture = tex end,
	SetBlipTexture = function(s, tex) s._blipTexture = tex end,
	SetIconTexture = function(s, tex) s._iconTexture = tex end,
	SetPlayerTexture = function(s, tex) s._playerTexture = tex end,
	SetIconScale = function(s, sc) s._iconScale = tonumber(sc) or 1 end,
	GetZoom = function(s) return s._zoom or 0 end,
	SetZoom = function(s, z) s._zoom = math.max(0, math.min(5, tonumber(z) or 0)) end,
	GetZoomLevels = function(s) return 6 end,
	PingLocation = function(s, x, y) s._ping = { tonumber(x) or 0, tonumber(y) or 0 } end,
	GetPingPosition = function(s) local p = s._ping return p and p[1] or 0, p and p[2] or 0 end,
	UpdateBlips = function() end,
	UpdateMouseoverAtPoint = function() end,
	SetUsingSoftCursor = function(s, on) s._softCursor = not not on end,
	SetArchBlobInsideTexture = function(s, t) s._archInTex = t end,
	SetArchBlobOutsideTexture = function(s, t) s._archOutTex = t end,
	SetArchBlobRingTexture = function(s, t) s._archRingTex = t end,
	SetArchBlobInsideAlpha = function(s, a) s._archInAlpha = a end,
	SetArchBlobOutsideAlpha = function(s, a) s._archOutAlpha = a end,
	SetArchBlobRingAlpha = function(s, a) s._archRingAlpha = a end,
	SetArchBlobRingScalar = function(s, v) s._archRingScalar = v end,
	SetQuestBlobInsideTexture = function(s, t) s._questInTex = t end,
	SetQuestBlobOutsideTexture = function(s, t) s._questOutTex = t end,
	SetQuestBlobRingTexture = function(s, t) s._questRingTex = t end,
	SetQuestBlobInsideAlpha = function(s, a) s._questInAlpha = a end,
	SetQuestBlobOutsideAlpha = function(s, a) s._questOutAlpha = a end,
	SetQuestBlobRingAlpha = function(s, a) s._questRingAlpha = a end,
	SetQuestBlobRingScalar = function(s, v) s._questRingScalar = v end,
	SetTaskBlobInsideTexture = function(s, t) s._taskInTex = t end,
	SetTaskBlobOutsideTexture = function(s, t) s._taskOutTex = t end,
	SetTaskBlobRingTexture = function(s, t) s._taskRingTex = t end,
	SetTaskBlobInsideAlpha = function(s, a) s._taskInAlpha = a end,
	SetTaskBlobOutsideAlpha = function(s, a) s._taskOutAlpha = a end,
	SetTaskBlobRingAlpha = function(s, a) s._taskRingAlpha = a end,
	SetTaskBlobRingScalar = function(s, v) s._taskRingScalar = v end,
	SetBlockingLoadsRequested = function(s, on) s._blockingLoads = not not on end,
	IsBlockingLoadRequested = function(s) return s._blockingLoads == true end,
	GetTitleText = function(s) return part(s, "titleText") end,
	-- AuraContainer / CustomAuraContainer full Forever 1.60.1 API
	AddAuraGroup = function(s, key, filter, opts)
		s._auraGroups = s._auraGroups or {}
		local rec = { key = key, filter = filter, opts = opts or {}, enabled = true, maxFrameCount = (opts and opts.maxFrameCount) or 32, frames = {} }
		s._auraGroups[key] = rec
		return rec
	end,
	HasAuraGroup = function(s, key) return s._auraGroups ~= nil and s._auraGroups[key] ~= nil end,
	GetAuraGroupFrame = function(s, key, idx)
		local g = s._auraGroups and s._auraGroups[key]
		if not g then return nil end
		idx = idx or 1
		if not g.frames[idx] then
			local f = CreateFrame("Button", nil, s)
			f:Hide()
			if g.opts and type(g.opts.initializeFrame) == "function" then pcall(g.opts.initializeFrame, f) end
			g.frames[idx] = f
		end
		return g.frames[idx]
	end,
	GetAuraGroupFrameCount = function(s, key)
		local g = s._auraGroups and s._auraGroups[key]
		return g and #g.frames or 0
	end,
	IsAuraGroupEnabled = function(s, key) local g = s._auraGroups and s._auraGroups[key]; return g ~= nil and g.enabled ~= false end,
	SetAuraGroupEnabled = function(s, key, on)
		s._auraGroups = s._auraGroups or {}
		local g = s._auraGroups[key]
		if g then g.enabled = not not on end
	end,
	SetAuraGroupFilterString = function(s, key, filter)
		local g = s._auraGroups and s._auraGroups[key]
		if g then g.filter = filter end
	end,
	SetAuraGroupMaxFrameCount = function(s, key, cap)
		s._auraGroups = s._auraGroups or {}
		local g = s._auraGroups[key]
		if g then g.maxFrameCount = tonumber(cap) or 0 end
	end,
	SetAuraGroupCandidateFilters = function(s, key, filters)
		s._auraGroups = s._auraGroups or {}
		if s._auraGroups[key] then s._auraGroups[key].candidateFilters = filters end
	end,
	SetAuraGroupSortMethod = function(s, key, method, dir)
		local g = s._auraGroups and s._auraGroups[key]
		if g then g.sortMethod, g.sortDirection = method, dir end
	end,
	SetAuraGroupLayout = function(s, key, layout)
		s._auraGroups = s._auraGroups or {}
		local g = s._auraGroups[key]
		if g then g.layout = layout end
	end,
	ClearAuraGroups = function(s) s._auraGroups = {} end,
	ClearDispelTypeTextures = function(s) s._dispelTextures = {} end,
	AddDispelTypeTexture = function(s, tex, cfg)
		s._dispelTextures = s._dispelTextures or {}
		s._dispelTextures[#s._dispelTextures + 1] = { tex = tex, cfg = cfg }
	end,
	AddAuraSlot = function(s, key, filter, opts)
		s._auraSlots = s._auraSlots or {}
		local f = CreateFrame("Button", nil, s)
		f:Hide()
		local o = type(opts) == "table" and opts or (type(filter) == "table" and filter or {})
		if type(o.initializeFrame) == "function" then pcall(o.initializeFrame, f) end
		s._auraSlots[key] = { key = key, filter = filter, opts = o, enabled = true, frame = f }
		return f
	end,
	GetAuraSlotFrame = function(s, key) local sl = s._auraSlots and s._auraSlots[key]; return sl and sl.frame or nil end,
	IsAuraSlotEnabled = function(s, key) local sl = s._auraSlots and s._auraSlots[key]; return sl ~= nil and sl.enabled ~= false end,
	SetAuraSlotEnabled = function(s, key, on) local sl = s._auraSlots and s._auraSlots[key]; if sl then sl.enabled = not not on end end,
	SetAuraSlotFilterString = function(s, key, filter) local sl = s._auraSlots and s._auraSlots[key]; if sl then sl.filter = filter end end,
	SetAuraSlotCandidateFilters = function(s, key, f) local sl = s._auraSlots and s._auraSlots[key]; if sl then sl.candidateFilters = f end end,
	SetAuraSlotSortMethod = function(s, key, m, d) local sl = s._auraSlots and s._auraSlots[key]; if sl then sl.sortMethod, sl.sortDirection = m, d end end,
	AddItemEnchantment = function(s, key, slot, opts)
		s._itemEnchants = s._itemEnchants or {}
		local f = CreateFrame("Button", nil, s)
		f:Hide()
		if type(opts) == "table" and type(opts.initializeFrame) == "function" then pcall(opts.initializeFrame, f) end
		s._itemEnchants[key] = { key = key, slot = slot, opts = opts, enabled = true, frame = f }
		return f
	end,
	GetItemEnchantmentFrame = function(s, key) local e = s._itemEnchants and s._itemEnchants[key]; return e and e.frame or nil end,
	IsItemEnchantmentEnabled = function(s, key) local e = s._itemEnchants and s._itemEnchants[key]; return e ~= nil and e.enabled ~= false end,
	SetItemEnchantmentEnabled = function(s, key, on) local e = s._itemEnchants and s._itemEnchants[key]; if e then e.enabled = not not on end end,
	SetItemEnchantmentSortMethod = function(s, key, m, d) local e = s._itemEnchants and s._itemEnchants[key]; if e then e.sortMethod, e.sortDirection = m, d end end,
	SetItemEnchantmentLayout = function(s, key, layout) local e = s._itemEnchants and s._itemEnchants[key]; if e then e.layout = layout end end,
	ResetItemEnchantmentLayout = function(s, key) local e = s._itemEnchants and s._itemEnchants[key]; if e then e.layout = nil end end,
	ClearItemEnchantments = function(s) s._itemEnchants = {} end,
	GetAuraProcessingPolicy = function(s) return s._auraPolicy or 0 end,
	SetAuraProcessingPolicy = function(s, p) s._auraPolicy = p end,
	SetFlowLayoutAxis = function(s, v) s._flowAxis = v end,
	GetFlowLayoutAxis = function(s) return s._flowAxis or 0 end,
	SetFlowLayoutAnchorPoint = function(s, v) s._flowAnchor = v end,
	GetFlowLayoutAnchorPoint = function(s) return s._flowAnchor or "TOPLEFT" end,
	SetFlowLayoutGrowthDirection = function(s, v) s._flowGrowth = v end,
	GetFlowLayoutGrowthDirection = function(s) return s._flowGrowth or 0 end,
	SetFlowLayoutPadding = function(s, x, y) s._flowPadX, s._flowPadY = x or 0, y or 0 end,
	GetFlowLayoutPadding = function(s) return s._flowPadX or 0, s._flowPadY or 0 end,
	SetFlowLayoutMaximumLineSize = function(s, n) s._flowMaxLine = n end,
	GetFlowLayoutMaximumLineSize = function(s) return s._flowMaxLine or 0 end,
	ResetFlowLayoutOptions = function(s) s._flowAxis, s._flowAnchor, s._flowGrowth, s._flowPadX, s._flowPadY, s._flowMaxLine = nil, nil, nil, nil, nil, nil end,
	IsEditModePreviewEnabled = function(s) return s._editModePreview == true end,
	SetEditModePreviewEnabled = function(s, on) s._editModePreview = not not on end,
	UpdateAllAuras = function(s) end,
	-- ModelScene & ModelSceneActor stateful methods
	CreateActor = function(s, name, template)
		s._actors = s._actors or {}
		local a = region(s, "ModelSceneActor", name, template)
		a.SetModelByFileID = function(self, id) self._modelFileID = id return true end
		a.SetModelByPath = function(self, path) self._modelPath = path return true end
		a.SetModelByUnit = function(self, u) self._modelUnit = u return true end
		a.SetModelByCreatureDisplayID = function(self, id) self._displayID = id return true end
		a.ClearModel = function(self) self._modelFileID, self._modelPath, self._modelUnit = nil, nil, nil end
		a.GetModelFileID = function(self) return self._modelFileID end
		a.GetModelPath = function(self) return self._modelPath end
		a.SetPosition = function(self, x, y, z) self._pos = { x or 0, y or 0, z or 0 } end
		a.GetPosition = function(self) local p = self._pos return p and p[1] or 0, p and p[2] or 0, p and p[3] or 0 end
		a.SetYaw = function(self, v) self._yaw = v or 0 end
		a.GetYaw = function(self) return self._yaw or 0 end
		a.SetPitch = function(self, v) self._pitch = v or 0 end
		a.GetPitch = function(self) return self._pitch or 0 end
		a.SetRoll = function(self, v) self._roll = v or 0 end
		a.GetRoll = function(self) return self._roll or 0 end
		a.SetAnimation = function(self, anim, var, speed, off) self._anim = anim end
		a.GetAnimation = function(self) return self._anim or 0 end
		a.IsLoaded = function() return true end
		a.SetSheathed = function(self, on) self._sheathed = not not on end
		a.GetSheathed = function(self) return self._sheathed == true end
		a.Dress = function() end
		a.Undress = function() end
		a.TryOn = function() return 0 end
		s._actors[#s._actors + 1] = a
		return a
	end,
	GetNumActors = function(s) return #(s._actors or {}) end,
	GetActorAtIndex = function(s, i) return s._actors and s._actors[i] or nil end,
	TakeActor = function(s) return s._actors and s._actors[1] or s:CreateActor() end,
	SetCameraPosition = function(s, x, y, z) s._camPos = { x or 0, y or 0, z or 0 } end,
	GetCameraPosition = function(s) local p = s._camPos return p and p[1] or 0, p and p[2] or 0, p and p[3] or 0 end,
	SetCameraOrientationByYawPitchRoll = function(s, y, p, r) s._camYPR = { y or 0, p or 0, r or 0 } end,
	SetCameraOrientationByAxisVectors = function(s, ...) s._camAxes = { ... } end,
	SetCameraFieldOfView = function(s, fov) s._camFov = tonumber(fov) or 0.785 end,
	GetCameraFieldOfView = function(s) return s._camFov or 0.785 end,
	SetCameraNearClip = function(s, v) s._camNear = tonumber(v) or 0.1 end,
	GetCameraNearClip = function(s) return s._camNear or 0.1 end,
	SetCameraFarClip = function(s, v) s._camFar = tonumber(v) or 100 end,
	GetCameraFarClip = function(s) return s._camFar or 100 end,
	SetLightType = function(s, t) s._lightType = t end,
	GetLightType = function(s) return s._lightType or 0 end,
	SetLightPosition = function(s, x, y, z) s._lightPos = { x or 0, y or 0, z or 0 } end,
	GetLightPosition = function(s) local p = s._lightPos return p and p[1] or 0, p and p[2] or 0, p and p[3] or 0 end,
	SetLightDirection = function(s, x, y, z) s._lightDir = { x or 0, y or 0, z or -1 } end,
	GetLightDirection = function(s) local p = s._lightDir return p and p[1] or 0, p and p[2] or 0, p and p[3] or -1 end,
	SetLightAmbientColor = function(s, r, g, b) s._lightAmb = { r or 1, g or 1, b or 1 } end,
	GetLightAmbientColor = function(s) local c = s._lightAmb return c and c[1] or 1, c and c[2] or 1, c and c[3] or 1 end,
	SetLightDiffuseColor = function(s, r, g, b) s._lightDiff = { r or 1, g or 1, b or 1 } end,
	GetLightDiffuseColor = function(s) local c = s._lightDiff return c and c[1] or 1, c and c[2] or 1, c and c[3] or 1 end,
	SetLightVisible = function(s, on) s._lightVis = not not on end,
	IsLightVisible = function(s) return s._lightVis ~= false end,
	SetFogColor = function(s, r, g, b) s._fogCol = { r or 0, g or 0, b or 0 } end,
	GetFogColor = function(s) local c = s._fogCol return c and c[1] or 0, c and c[2] or 0, c and c[3] or 0 end,
	SetFogNear = function(s, v) s._fogNear = tonumber(v) or 0 end,
	GetFogNear = function(s) return s._fogNear or 0 end,
	SetFogFar = function(s, v) s._fogFar = tonumber(v) or 100 end,
	GetFogFar = function(s) return s._fogFar or 100 end,
	ClearFog = function(s) s._fogCol, s._fogNear, s._fogFar = nil, nil, nil end,
	SetViewInsets = function(s, l, r, t, b) s._viewInsets = { l or 0, r or 0, t or 0, b or 0 } end,
	GetViewInsets = function(s) local v = s._viewInsets return v and v[1] or 0, v and v[2] or 0, v and v[3] or 0, v and v[4] or 0 end,
	SetViewTranslation = function(s, x, y) s._viewTrans = { x or 0, y or 0 } end,
	GetViewTranslation = function(s) local v = s._viewTrans return v and v[1] or 0, v and v[2] or 0 end,
	Project3DPointTo2D = function() return 0, 0, 0 end,
	GetFontObjectForAlphabet = function(s, alpha) return s end,
	SetUnit = function(s, u) s._unit = u end,
	GetUnit = function(s) return s._unit end,
	Refresh = function(s) end,
	SetupMenu = function() end, OverrideText = function() end, GenerateMenu = function() end,
	SetDefaultText = function() end, UpdateText = function() end, SetSelectionText = function() end,
	RegisterCallback = function() end, SetSteppersShown = function() end, Init = function() end,
	OnStepperClicked = function() end, SignalUpdate = function() end, MouseDown = function() end, MouseUp = function() end,
	IsShown = function(s) return s.shown == true end,
	IsVisible = function(s)
		local f = s
		while f do
			if not f.shown then return false end
			f = f.parent
		end
		return true
	end,

	EnableGamePadButton = function(s, on) s.pad = not not on end,
	IsGamePadButtonEnabled = function(s) return s.pad == true end,
	EnableGamePadStick = function(s, on) s.padStick = not not on end,
	IsGamePadStickEnabled = function(s) return s.padStick == true end,
	EnableKeyboard = function(s, on) s.kbd = not not on end,
	IsKeyboardEnabled = function(s) return s.kbd == true end,
	SetPropagateKeyboardInput = function(s, on)
		assert(not (InCombatLockdown and InCombatLockdown()), "SetPropagateKeyboardInput called in combat")
		s.prop = not not on
	end,
	GetPropagateKeyboardInput = function(s) return s.prop == true end,
	SetFocus = function(s)
		if focus == s then return end
		if focus then focus:ClearFocus() end
		focus = s
		TRIGGER(s, "OnEditFocusGained")
	end,
	ClearFocus = function(s)
		if focus ~= s then return end
		focus = nil
		TRIGGER(s, "OnEditFocusLost")
	end,
	HasFocus = function(s) return focus == s end,
	SetShown = function(s, on)
		if s.shown == not not on then return end
		local was = s:IsVisible()
		s.shown = not not on
		visibility(s, was)
	end,
	Show = function(s) s:SetShown(true) end,
	Hide = function(s) s:SetShown(false) end,
	CreateTexture = function(s, n, layer, template, subLevel)
		local t = region(s, "Texture", n, template)
		t.drawLayer = layer or "ARTWORK"
		t.drawSubLevel = tonumber(subLevel) or 0
		s.textures = s.textures or {}
		table.insert(s.textures, t)
		s.regions = s.regions or {}
		table.insert(s.regions, t)
		local textures = rawget(_G, "TEXTURES")
		if type(textures) == "table" then table.insert(textures, t) end
		local fc = template and rawget(_G, "FrameCreated")
		if type(fc) == "function" then fc(t, template) end
		return t
	end,
	CreateMaskTexture = function(s, n, layer, template, subLevel)
		local t = s:CreateTexture(n, layer, template, subLevel)
		t.kind = "MaskTexture"
		return t
	end,
	SetTexCoord = function(s, ...) s.coords = {...} end,
	ResetTexCoord = function(s) s.coords = nil end,
	GetTexCoord = function(s)
		local c = s.coords
		if not c then return 0, 0, 0, 1, 1, 0, 1, 1 end
		if #c == 8 then return c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8] end
		local l, r, t, b = c[1] or 0, c[2] or 1, c[3] or 0, c[4] or 1
		return l, t, l, b, r, t, r, b
	end,
	SetGradient = function(s, ...) s.gradient = {...} end,
	SetBlendMode = function(s, mode) s.blend = mode end,
	GetBlendMode = function(s) return s.blend or "BLEND" end,
	SetRotation = function(s, angle) s.rotation = tonumber(angle) or 0 end,
	GetRotation = function(s) return s.rotation or 0 end,
	GetAtlas = function(s) return s.atlas end,
	IsEventRegistered = function(s, ev) return s.events[ev] == true end,
	GetFrameRef = function(s, k) return s.attrs["ref-" .. k] end,
	SetFrameRef = function(s, k, f) s.attrs["ref-" .. k] = f end,
	Execute = function(s, body) s._lastExec = body end,
	WrapScript = function(s, f, script, pre, post) end,
	UnwrapScript = function(s, f, script) end,
	GetOwner = function(s) return s.owner end,
	RegisterForClicks = function(s, ...) s.clicks = {...} end,
	GetTextureFileID = function(s) return type(s.texture) == "number" and s.texture or nil end,
	SetFixedFrameStrata = function(s, on) s.fixedStrata = on and true or false end,
	SetFixedFrameLevel = function(s, on) s.fixedLevel = on and true or false end,
	CreateAnimationGroup = function(s, name, template)
		local g = region(s, "AnimationGroup", name, template)
		g._anims = {}
		s._animGroups = s._animGroups or {}
		s._animGroups[#s._animGroups + 1] = g
		local fc = template and rawget(_G, "FrameCreated")
		if type(fc) == "function" then fc(g, template) end
		return g
	end,
	GetAnimationGroups = function(s) return unpack(s._animGroups or {}) end,
	StopAnimating = function(s)
		for _, g in ipairs(s._animGroups or {}) do g:Stop() end
	end,
	CreateAnimation = function(s, kind, name, template)
		local a = region(s, kind or "Animation", name, template)
		s._anims = s._anims or {}
		s._anims[#s._anims + 1] = a
		local fc = template and rawget(_G, "FrameCreated")
		if type(fc) == "function" then fc(a, template) end
		return a
	end,
	GetAnimations = function(s) return unpack(s._anims or {}) end,
	RemoveAnimations = function(s) s._anims = {} end,
	SetTarget = function(s, t) s.target = t if s.parent then s.parent.target = t end end,
	GetTarget = function(s) return s.target or (s.parent and s.parent.target) end,
	SetToAlpha = function(s, v) s.toAlpha = tonumber(v) or 0 if s.parent then s.parent.to = s.toAlpha end end,
	GetToAlpha = function(s) return s.toAlpha or 0 end,
	Play = function(s, reverse) s._playing, s._paused, s._reverse, s._pendingFinish = true, false, not not reverse, false if s.target then s.target.alpha = s.to end TRIGGER(s, "OnPlay") end,
	Restart = function(s, reverse) s:Stop(); s:Play(reverse) end,
	Stop = function(s) s._playing, s._paused, s._pendingFinish = false, false, false TRIGGER(s, "OnStop") end,
	Finish = function(s) s._playing, s._paused, s._pendingFinish = false, false, false TRIGGER(s, "OnFinished") end,
	Pause = function(s) s._paused = true TRIGGER(s, "OnPause") end,
	SetPlaying = function(s, on) if on then s:Play() else s:Stop() end end,
	IsPlaying = function(s) return s._playing == true end,
	IsPaused = function(s) return s._paused == true end,
	IsDone = function(s) return s._playing ~= true end,
	IsPendingFinish = function(s) return s._pendingFinish == true end,
	IsReverse = function(s) return s._reverse == true end,
	GetElapsed = function(s) return s._playing and 0.016 or 0 end,
	GetLoopState = function(s) return s._playing and (s._looping or "NONE") or "NONE" end,
	SetAnimationSpeedMultiplier = function(s, m) s._speedMult = tonumber(m) or 1 end,
	GetAnimationSpeedMultiplier = function(s) return s._speedMult or 1 end,
	SetToFinalAlpha = function(s, on) s._toFinalAlpha = not not on end,
	IsSetToFinalAlpha = function(s) return s._toFinalAlpha == true end,
	GetProgress = function(s) return s._playing and 0.5 or 0 end,
	SetLooping = function(s, mode) s._looping = mode end,
	GetLooping = function(s) return s._looping or "NONE" end,
	AddLine = function(_, t) if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end end,
	CreateFontString = function(s, n, layer, font)
		if n ~= nil and type(n) ~= "string" then error("bad argument #1 to 'CreateFontString' (string expected, got " .. type(n) .. ")", 2) end
		if layer ~= nil and type(layer) ~= "string" then error("bad argument #2 to 'CreateFontString' (string expected, got " .. type(layer) .. ")", 2) end
		if font ~= nil and type(font) ~= "string" then error("bad argument #3 to 'CreateFontString' (string expected, got " .. type(font) .. ")", 2) end
		local f = region(s, "FontString", n, font)
		local chat = rawget(_G, "CHAT")
		if type(chat) == "table" then table.insert(chat, f) end
		f.drawLayer = layer or "OVERLAY"
		f.drawSubLevel = 0
		f.font, f.fontString, f.w = font, true, 0
		s.regions = s.regions or {}
		table.insert(s.regions, f)
		local fc = font and rawget(_G, "FrameCreated")
		if type(fc) == "function" then fc(f, font) end
		return f
	end,
	CreateLine = function(s, n, layer, template, subLevel)
		local l = region(s, "Line", n, template)
		l.drawLayer = layer or "ARTWORK"
		l.drawSubLevel = tonumber(subLevel) or 0
		l.line = true
		s.regions = s.regions or {}
		table.insert(s.regions, l)
		local fc = template and rawget(_G, "FrameCreated")
		if type(fc) == "function" then fc(l, template) end
		return l
	end,
	SetNormalFontObject = function(s, f)
		s.normalFont = f
		if type(s.fontString) == "table" and s.fontString ~= s and s.fontString.SetFontObject then
			s.fontString:SetFontObject(f)
		end
	end,
	GetNormalFontObject = function(s) return type(s.normalFont) == "string" and _G[s.normalFont] or s.normalFont end,
	SetHighlightFontObject = function(s, f) s.highlightFont = f end,
	GetHighlightFontObject = function(s) return type(s.highlightFont) == "string" and _G[s.highlightFont] or s.highlightFont end,
	SetDisabledFontObject = function(s, f) s.disabledFont = f end,
	GetDisabledFontObject = function(s) return type(s.disabledFont) == "string" and _G[s.disabledFont] or s.disabledFont end,
	SetPushedTexture = function(s, t) setPartTexture(s, "pushed", t) end,
	SetDisabledTexture = function(s, t) setPartTexture(s, "disabled", t) end,
	SetHighlightTexture = function(s, t) setPartTexture(s, "highlight", t) end,
	SetThumbTexture = function(s, t) setPartTexture(s, "thumb", t) end,
	GetThumbTexture = function(s) return getPartTexture(s, "thumb") end,
	SetPushedTextOffset = function(s, x, y) s.pushedTextOffset = { tonumber(x) or 0, tonumber(y) or 0 } end,
	GetPushedTextOffset = function(s) local o = s.pushedTextOffset return o and o[1] or 0, o and o[2] or 0 end,
	GetNormalTexture = function(s) return getPartTexture(s, "normal") end,
	GetPushedTexture = function(s) return getPartTexture(s, "pushed") end,
	GetHighlightTexture = function(s) return getPartTexture(s, "highlight") end,
	GetDisabledTexture = function(s) return getPartTexture(s, "disabled") end,
	ClearNormalTexture = function(s) s.normal = nil if PARTS[s] then PARTS[s].normal = nil end end,
	ClearPushedTexture = function(s) s.pushed = nil if PARTS[s] then PARTS[s].pushed = nil end end,
	ClearHighlightTexture = function(s) s.highlight = nil if PARTS[s] then PARTS[s].highlight = nil end end,
	ClearDisabledTexture = function(s) s.disabled = nil if PARTS[s] then PARTS[s].disabled = nil end end,
	SetFontString = function(s, f)
		s.fontString = f
		if type(f) == "table" then
			if s.normalFont ~= nil and f.font == nil and f.fontFile == nil and f.SetFontObject then
				f:SetFontObject(s.normalFont)
			end
			if #(f.points or {}) == 0 and not f.allPoints and f.SetPoint then
				f:SetPoint("CENTER", s, "CENTER", 0, 0)
			end
			if type(s.text) == "string" and s.text ~= "" and (f.text == nil or f.text == "") and f.SetText then
				f:SetText(s.text)
			end
		end
	end,
	GetFontString = function(s) return s.fontString or part(s, "text") end,
	SetSnapToPixelGrid = function(s, on) s.snapped = not not on end,
	IsSnappingToPixelGrid = function(s) return s.snapped == true end,
	SetTexelSnappingBias = function(s, b) s.bias = tonumber(b) or 0 end,
	GetTexelSnappingBias = function(s) return s.bias or 0 end,
	SetScript = function(s, k, fn) s.scripts[k] = fn watch(s, k, fn) end,
	GetScript = function(s, k) return s.scripts[k] end,
	ClearScripts = function(s) s.scripts = {}; s.hooks = {} end,
	HookScript = function(s, k, fn)
		s.hooks[k] = s.hooks[k] or {}
		table.insert(s.hooks[k], fn)
		watch(s, k, fn)
	end,
	RegisterEvent = function(s, ev) s.events[ev] = true end,
	RegisterUnitEvent = function(s, ev) s.events[ev] = true end,
	RegisterAllEvents = function(s) s._allEvents = true end,
	RegisterEventCallback = function(s, ev, fn) s.events[ev] = true s._eventCallbacks = s._eventCallbacks or {}; s._eventCallbacks[ev] = fn end,
	RegisterUnitEventCallback = function(s, ev, fn) s:RegisterEventCallback(ev, fn) end,
	UnregisterEvent = function(s, ev) s.events[ev] = nil end,
	UnregisterAllEvents = function(s) s.events = {}; s._allEvents = nil end,
	Click = function(s, button, down, isKeyPress, isSecureAction)
		if not s:IsEnabled() then return end
		button = button or "LeftButton"
		if down == nil then down = false end
		TRIGGER(s, "PreClick", button, down)
		TRIGGER(s, "OnClick", button, down, isKeyPress, isSecureAction)
		TRIGGER(s, "PostClick", button, down)
	end,
}
-- a secret value handed to a frame (text, texture, rotation...) is one the addon never turned
-- into unknown (Game.lua's job): kept, and failed by the test (LEAKS)
local rawtype, getmetatable, select = type, getmetatable, select
local function leak(k, a, b, ...)
	-- (none to leak until SECRETS has made one: a world that hides nothing makes none)
	if not SECRET_MADE then return end
	if rawtype(a) == "table" and getmetatable(a) == SECRET_MT then LEAKS[#LEAKS + 1] = k end
	if rawtype(b) == "table" and getmetatable(b) == SECRET_MT then LEAKS[#LEAKS + 1] = k end
	for i = 1, select("#", ...) do
		local v = (select(i, ...))
		if rawtype(v) == "table" and getmetatable(v) == SECRET_MT then LEAKS[#LEAKS + 1] = k end
	end
end
for k, fn in pairs(methods) do
	if k:match("^Set") or k == "AddLine" then
		methods[k] = function(s, ...)
			leak(k, ...)
			return fn(s, ...)
		end
	end
end

local inert = [[
	SetVertexOffset SetDesaturation SetIndentedWordWrap SetOrientation SetObeyStepOnDrag
	SetNormalAtlas SetPushedAtlas SetHighlightAtlas SetDisabledAtlas SetHorizTile SetVertTile
	SetNonSpaceWrap SetTextScale SetThickness SetStartPoint SetEndPoint SetOwner SetHyperlink
	SetMouseMotionEnabled SetMouseClickEnabled SetMotionScriptsWhileDisabled RegisterForDrag
	SetHitRectInsets SetAutoFocus SetHistoryLines SetMultiLine SetMaxLetters HighlightText
	SetCursorPosition AddHistoryLine SetBagItem SetInventoryItem SetUnitAura SetSpellByID
	SetItemKey SetDrawLayer SetResizeBounds SetUserPlaced SetToplevel SetMouseWheelEnabled
	SetMaxBytes SetTextInsets SetNumeric
]]
for k in inert:gmatch("%S+") do
	if not methods[k] and Known(k) then methods[k] = function(_, ...) leak(k, ...) end end
end
-- Enable and Disable go through the methods table's SetEnabled (guarded by the combat model),
-- never a SetEnabled field an addon set on its frame
function methods.Enable(s) methods.SetEnabled(s, true) end
function methods.Disable(s) methods.SetEnabled(s, false) end
Region.__index = methods
REGION_METHODS, REGION_META = methods, Region
local SCROLLING_MSG_METHODS = setmetatable({
	ScrollUp = function(s) s:ScrollByAmount(1) end,
	ScrollDown = function(s) s:ScrollByAmount(-1) end,
	PageUp = function(s) s:ScrollByAmount(math.max(1, s:GetNumVisibleLines())) end,
	PageDown = function(s) s:ScrollByAmount(-math.max(1, s:GetNumVisibleLines())) end,
	ScrollToTop = function(s) s:SetScrollOffset(s:GetMaxScrollRange()) end,
	ScrollToBottom = function(s) s:SetScrollOffset(0) end,
}, { __index = methods })
local ScrollingMsgMT = { __index = SCROLLING_MSG_METHODS }
local CANONICAL_KINDS = {}
for k in pairs(OBJECT_PARENTS) do CANONICAL_KINDS[k:lower()] = k end
function CreateFrame(kind, name, parent, template)
	if type(kind) == "string" then kind = CANONICAL_KINDS[kind:lower()] or kind end
	if type(parent) == "string" then parent = _G[parent] end
	validParent(false, parent)
	assert(not (parent and (BUILT or DRAWING)), "parented frame while drawing")
	if DRAWING and type(MADE) == "number" then MADE = MADE + 1 end
	local bf = rawget(_G, "BeforeFrame")
	if type(bf) == "function" then bf(kind, name, parent, template) end
	local f = region(parent, kind, name, template)
	if kind == "ScrollingMessageFrame" or kind == "MessageFrame" then
		setmetatable(f, ScrollingMsgMT)
	end
	if template and parent == nil then
		for part in template:gmatch("[^,%s]+") do
			if part == "PanelTopTabButtonTemplate" or part == "PanelTabButtonTemplate" then
				error(part .. " cannot be created parentless (PanelTabButtonMixin:OnShow indexes self:GetParent())", 2)
			end
		end
	end
	if template and template:find("ButtonFrameTemplate", 1, true) then
		f.NineSlice = region(f, "Frame")
		-- its border's pieces, each a texture (dressed in our frame art)
		for _, piece in ipairs({ "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
			"TopEdge", "BottomEdge", "LeftEdge", "RightEdge" }) do f.NineSlice[piece] = f.NineSlice:CreateTexture() end
		f.TitleContainer = region(f, "Frame")
		f.CloseButton = region(f, "Button")
		f.Bg = region(f, "Texture")
	end
	-- SecureTemplates.xml:4-18: SecureActionButtonTemplate / InsecureActionButtonTemplate OnClick dispatch.
	if template then
		for part in template:gmatch("[^,%s]+") do
			if part == "SecureActionButtonTemplate" then
				f:SetScript("OnClick", SecureActionButton_OnClick)
			elseif part == "InsecureActionButtonTemplate" then
				f:SetScript("OnClick", function(self, button, down, isKeyPress, isSecureAction)
					local ic = rawget(_G, "InCombatLockdown")
					if not (ic and ic()) then
						SecureActionButton_OnClick(self, button, down, isKeyPress, isSecureAction)
					end
				end)
			end
		end
	end
	-- Blizzard's slider with steppers keeps the value (SettingsPage's slider sets it)
	if template == "MinimalSliderWithSteppersTemplate" then
		function f:Init(v, lo, hi, steps) self.value, self.lo, self.hi, self.steps = v, lo, hi, steps end
		function f:SetValue(v) self.value = v SLID = v end
		function f:RegisterCallback() end
	end

	local fc = rawget(_G, "FrameCreated")
	if type(fc) == "function" then fc(f, template) end
	return f
end
function CreateFont(name) return region(nil, "Font", name) end
for _, font in ipairs({ "GameFontHighlight", "GameFontHighlightSmall", "GameFontNormal", "GameFontNormalSmall",
	"GameFontNormalLarge", "ChatFontNormal", "GameFontDisableSmall", "GameFontHighlightMed2", "GameFontHighlightLarge",
	"NumberFontNormal" }) do
	_G[font] = region(nil, "Font", font)
end

UIParent = region(nil, "Frame", "UIParent")
GameTooltip = region(UIParent, "GameTooltip", "GameTooltip")
GameTooltip.shown = false
function GameTooltip:SetItemByID(id) self.item = id end
function GameTooltip:SetOwner(owner) self.owner, self.link, self.points = owner, nil, {} end
function GameTooltip:IsOwned(f) return self.owner == f end
function GameTooltip:SetHyperlink(link) self.link, self.sets = link, (self.sets or 0) + 1 end

-- Walk the table client's live links, as Tree::is_protected does for native frames.
function methods:IsProtected()
	if explicit[self] then return true, true end
	local seen, work = {}, {}
	for f in pairs(explicit) do work[#work + 1] = f end
	while #work > 0 do
		local f = table.remove(work)
		if f == self then return true, false end
		if not seen[f] then
			seen[f] = true
			work[#work + 1] = f:GetParent()
			for _, point in ipairs(f.points) do work[#work + 1] = point[2] end
		end
	end
	return false, false
end
SIM_SECURITY = SIM_INSTALL_SECURITY(methods, protect)
