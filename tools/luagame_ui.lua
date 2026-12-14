-- One state per runtime. Dispatch always uses the current script followed by its hooks.
FRAMES, SHOWN, LEAKS = {}, {}, {}
SECRET_MADE = false
local rawget = rawget
local focus, elapsed, timers = nil, 0, {}
function TRIGGER(f, key, ...)
	local fn = f.scripts[key]
	if fn then fn(f, ...) end
	for _, hook in ipairs(f.hooks[key] or {}) do hook(f, ...) end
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
local Region = {}
local function region(parent, kind, name, template)
	local r = setmetatable({
		parent = parent, kind = kind, name = name, template = template,
		isProtected = template and template:find("Secure") ~= nil or false,
		w = 400, h = 300, left = 0, top = 300, text = "", shown = true, alpha = 1,
		enabled = true, strata = "MEDIUM",
		scripts = {}, hooks = {}, events = {}, attrs = {}, points = {}, children = {},
	}, Region)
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
local function checkProtected(f, op)
	if LOCKDOWN and not SECURE_EXEC and f and f.isProtected then
		error("Protected call " .. op .. " on " .. tostring(f.name or f.kind) .. " during combat lockdown", 2)
	end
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
	MessageFrame = "Frame",
	ScrollingMessageFrame = "Frame",
	SimpleHTML = "Frame",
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
	IsProtected = function(s) return s.isProtected == true end,
	CanChangeProtectedState = function(s) return not (LOCKDOWN and not SECURE_EXEC and s.isProtected) end,
	IsForbidden = function(s) return s.forbidden == true end,
	SetForbidden = function(s) s.forbidden = true end,
	GetName = function(s) return s.name end,
	GetParent = function(s) return s.parent end,
	GetChildren = function(s) return unpack(s.children or {}) end,
	GetRegions = function() end,
	SetParent = function(s, p)
		validParent(s, p)
		if s.parent == p then return end
		local was = s:IsVisible()
		checkProtected(s, "SetParent")
		if s.parent and s.parent.children then
			for i = #s.parent.children, 1, -1 do
				if s.parent.children[i] == s then table.remove(s.parent.children, i) end
			end
		end
		s.parent = p
		if p and p.children then p.children[#p.children + 1] = s end
		visibility(s, was)
	end,
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) checkProtected(s, "SetWidth") s.w = w end,
	SetHeight = function(s, h) checkProtected(s, "SetHeight") s.h = h end,
	SetSize = function(s, w, h) checkProtected(s, "SetSize") s.w, s.h = w, h end,
	GetLeft = function(s) return s.left end, GetTop = function(s) return s.top end,
	GetRight = function(s) return s.left + s.w end, GetBottom = function(s) return s.top - s.h end,
	GetCenter = function(s) return s.left + s.w / 2, s.top - s.h / 2 end,
	GetRect = function(s) return s.left, s.top - s.h, s.w, s.h end,
	GetScale = function(s) return s.scale or 1 end, SetScale = function(s, v) checkProtected(s, "SetScale") s.scale = v end,
	GetEffectiveScale = function(s) return s.scale or 1 end,
	GetFrameLevel = function(s) return s.level or (s.parent and s.parent:GetFrameLevel()+1) or 1 end,
	SetFrameLevel = function(s,level) s.level=level end,
	GetFrameStrata = function(s) return s.strata end, SetFrameStrata = function(s, st) s.strata = st end,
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
	SetMaxLines = function(s, n) s.maxLines = n end,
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
		if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end
		-- (a test's watch of the words set: book_replay's waits, without walking every frame a frame)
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
	SetDesaturated = function(s, on) s.desat = on and true or false end,
	SetAtlas = function(s, name) s.atlas = name end,
	SetColorTexture = function(s, r, g, b, a) s.atlas, s.texture, s.colour = nil, nil, { r, g, b, a } end,
	SetTexture = function(s, file) s.atlas, s.texture = nil, file end,
	SetPoint = function(s, ...)
		checkProtected(s, "SetPoint")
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
		if s.isProtected and type(rel) == "table" and rel.kind == "Texture" then
			error("Protected frame " .. tostring(s.name or s.kind) .. " cannot anchor to a Texture!", 2)
		end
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
		checkProtected(s, "ClearAllPoints")
		s.pts, s.point, s.points, s.allPoints = nil, nil, {}, nil
	end,
	SetAllPoints = function(s, to)
		checkProtected(s, "SetAllPoints")
		local target = (type(to) == "table" and to) or (type(to) == "string" and _G[to]) or s.parent
		s.allPoints = to or true
		s.points = {
			{ "TOPLEFT", target, "TOPLEFT", 0, 0 },
			{ "BOTTOMRIGHT", target, "BOTTOMRIGHT", 0, 0 },
		}
		s.point = s.points[2]
	end,
	GetNumPoints = function(s) return #s.points end,
	GetPoint = function(s, i)
		local p = s.points[i]
		if not p then return nil end
		return p[1], p[2], p[3], p[4], p[5]
	end,
	SetClampedToScreen = function(s, c) s.clamped = c end, IsClampedToScreen = function(s) return s.clamped end,
	SetClampRectInsets = function() end, SetClipsChildren = function(s, on) s.clips = on end,
	SetMovable = function() end, SetResizable = function() end, SetResizeBounds = function() end,
	StartMoving = function(s) checkProtected(s, "StartMoving") s.moving = true end,
	StartSizing = function(s) checkProtected(s, "StartSizing") s.sizing = true end,
	StopMovingOrSizing = function(s)
		STOP_MOVING_CALLS = (STOP_MOVING_CALLS or 0) + 1
		if LOCKDOWN and not SECURE_EXEC then STOP_MOVING_IN_COMBAT = (STOP_MOVING_IN_COMBAT or 0) + 1 end
		checkProtected(s, "StopMovingOrSizing")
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
	Enable = function(s) s.enabled = true end, Disable = function(s) s.enabled = false end,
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
	SetDrawEdge = function(s, on) s.drawEdge = on and true or false end,
	SetDrawBling = function(s, on) s.drawBling = on and true or false end,
	SetHideCountdownNumbers = function(s, on) s.hideCountdown = on and true or false end,
	SetReverseFill = function(s, on) s.reverseFill = on and true or false end,
	GetReverseFill = function(s) return s.reverseFill == true end,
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
	EnableMouse = function(s, on) s.mouse = on end, EnableMouseWheel = function() end,
	IsHighlightLocked = function(s) return s.highlightLocked == true end,
	LockHighlight = function(s) s.highlightLocked = true end,
	UnlockHighlight = function(s) s.highlightLocked = false end,
	SetScrollChild = function(s, c) s.child = c end, GetScrollChild = function(s) return s.child end, UpdateScrollChildRect = function() end,
	SetStatusBarTexture = function() end, SetStatusBarColor = function() end,
	GetStatusBarTexture = function(s) s._sbTex = s._sbTex or region(s, "Texture") return s._sbTex end,
	SetMinMaxValues = function() end, SetValue = function() end,
	SetAttribute = function(s, k, v)
		s.attrs[k] = v
		TRIGGER(s, "OnAttributeChanged", k, v)
	end,
	GetAttribute = function(s, k) return s.attrs[k] end,
	SetAttributeNoHandler = function(s, k, v) s.attrs[k] = v end,
	SetPassThroughButtons = function(s, ...) s._passThroughButtons = { ... } end,
	SetPropagateMouseMotion = function(s, on) s._propagateMouseMotion = not not on end,
	SetScrollAllowed = function(s, on) s._scrollAllowed = not not on end,
	IsScrollAllowed = function(s) return s._scrollAllowed ~= false end,
	SetOnScrollChangedCallback = function(s, cb) s._onScrollChanged = cb end,
	AddOnDisplayRefreshedCallback = function(s, cb) s._onDisplayRefreshed = cb end,
	SetMaskTexture = function(s, tex) s._maskTexture = tex end,
	SetBlockingLoadsRequested = function(s, on) s._blockingLoads = not not on end,
	GetTitleText = function(s) return part(s, "titleText") end,
	AddAuraGroup = function(s, key, filter, opts)
		s._auraGroups = s._auraGroups or {}
		s._auraGroups[key] = { filter = filter, opts = opts }
	end,
	AddAuraSlot = function(s, key, opts)
		s._auraSlots = s._auraSlots or {}
		s._auraSlots[key] = opts
	end,
	ClearAuraGroups = function(s) s._auraGroups = {} end,
	SetAuraGroupCandidateFilters = function(s, key, filters)
		s._auraGroups = s._auraGroups or {}
		if s._auraGroups[key] then s._auraGroups[key].candidateFilters = filters end
	end,
	UpdateAllAuras = function(s) end,
	GetZoom = function(s) return s._zoom or 0 end,
	SetZoom = function(s, z) s._zoom = tonumber(z) or 0 end,
	GetZoomLevels = function(s) return 6 end,
	GetNumMessages = function(s) return #(s._messages or {}) end,
	GetMessageInfo = function(s, i) local m = s._messages and s._messages[i] if m then return m[1], m[2], m[3], m[4] end end,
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

	EnableGamePadButton = function(s, on) s.pad = on end,
	EnableKeyboard = function(s, on) s.kbd = on end,
	SetPropagateKeyboardInput = function(s, on)
		assert(not (InCombatLockdown and InCombatLockdown()), "SetPropagateKeyboardInput called in combat")
		s.prop = on
	end,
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
		checkProtected(s, on and "Show" or "Hide")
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
		local textures = rawget(_G, "TEXTURES")
		if type(textures) == "table" then table.insert(textures, t) end
		local fc = template and rawget(_G, "FrameCreated")
		if type(fc) == "function" then fc(t, template) end
		return t
	end,
	SetTexCoord = function(s, ...) s.coords = {...} end,
	GetTexCoord = function(s)
		local c = s.coords
		if not c then return 0, 0, 0, 1, 1, 0, 1, 1 end
		if #c == 8 then return c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8] end
		local l, r, t, b = c[1] or 0, c[2] or 1, c[3] or 0, c[4] or 1
		return l, t, l, b, r, t, r, b
	end,
	SetGradient = function(s, ...) s.gradient = {...} end,
	SetBlendMode = function(s, mode) s.blend = mode end,
	SetRotation = function(s, angle) s.rotation = angle end,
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
		local fc = template and rawget(_G, "FrameCreated")
		if type(fc) == "function" then fc(g, template) end
		return g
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
	SetTarget = function(s, t) s.target = t if s.parent then s.parent.target = t end end,
	GetTarget = function(s) return s.target or (s.parent and s.parent.target) end,
	SetToAlpha = function(s, v) s.toAlpha = tonumber(v) or 0 if s.parent then s.parent.to = s.toAlpha end end,
	GetToAlpha = function(s) return s.toAlpha or 0 end,
	Play = function(s) s._playing, s._paused = true, false if s.target then s.target.alpha = s.to end end,
	Stop = function(s) s._playing, s._paused = false, false end,
	Pause = function(s) s._paused = true end,
	IsPlaying = function(s) return s._playing == true end,
	IsPaused = function(s) return s._paused == true end,
	IsDone = function(s) return s._playing ~= true end,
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
		local fc = font and rawget(_G, "FrameCreated")
		if type(fc) == "function" then fc(f, font) end
		return f
	end,
	CreateLine = function(s, n, layer, template, subLevel)
		local l = region(s, "Line", n, template)
		l.drawLayer = layer or "ARTWORK"
		l.drawSubLevel = tonumber(subLevel) or 0
		l.line = true
		local fc = template and rawget(_G, "FrameCreated")
		if type(fc) == "function" then fc(l, template) end
		return l
	end,
	SetNormalFontObject = function(s, f) s.normalFont = f end,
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
	SetFontString = function(s, f) s.fontString = f end,
	GetFontString = function(s) return s.fontString or part(s, "text") end,
	SetSnapToPixelGrid = function(s, on) s.snapped = on end, SetTexelSnappingBias = function(s, b) s.bias = b end,
	SetScript = function(s, k, fn) s.scripts[k] = fn watch(s, k, fn) end,
	GetScript = function(s, k) return s.scripts[k] end,
	HookScript = function(s, k, fn)
		s.hooks[k] = s.hooks[k] or {}
		table.insert(s.hooks[k], fn)
		watch(s, k, fn)
	end,
	RegisterEvent = function(s, ev) s.events[ev] = true end,
	UnregisterEvent = function(s, ev) s.events[ev] = nil end,
	UnregisterAllEvents = function(s) s.events = {} end,
	Click = function(s, button, down)
		TRIGGER(s, "PreClick", button, down)
		TRIGGER(s, "OnClick", button, down)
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
	SetMaxBytes SetTextInsets SetNumeric SetColorRGB
]]
for k in inert:gmatch("%S+") do
	if not methods[k] and Known(k) then methods[k] = function(_, ...) leak(k, ...) end end
end
Region.__index = methods
REGION_METHODS, REGION_META = methods, Region
local CANONICAL_KINDS = {}
for k in pairs(OBJECT_PARENTS) do CANONICAL_KINDS[k:lower()] = k end
function CreateFrame(kind, name, parent, template)
	if type(kind) == "string" then kind = CANONICAL_KINDS[kind:lower()] or kind end
	validParent(false, parent)
	assert(not (parent and (BUILT or DRAWING)), "parented frame while drawing")
	if DRAWING and type(MADE) == "number" then MADE = MADE + 1 end
	local bf = rawget(_G, "BeforeFrame")
	if type(bf) == "function" then bf(kind, name, parent, template) end
	local f = region(parent, kind, name, template)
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
