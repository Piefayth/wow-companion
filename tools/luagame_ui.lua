-- One state per runtime. Dispatch always uses the current script followed by its hooks.
FRAMES, SHOWN, LEAKS = {}, {}, {}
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
local function checkProtected(f, op)
	if LOCKDOWN and not SECURE_EXEC and f and f.isProtected then
		error("Protected call " .. op .. " on " .. tostring(f.name or f.kind) .. " during combat lockdown", 2)
	end
end

local function visibility(f, was)
	if was == f:IsVisible() then return end
	if OnVisibility then OnVisibility(f, not was) end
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
local methods = {
	GetObjectType = function(s) return s.kind end,
	IsObjectType = function(s, k) return s.kind == k end,
	IsProtected = function(s) return s.isProtected == true end,
	IsForbidden = function(s) return s.forbidden == true end,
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
	GetFont = function(s) return "font", 12 end,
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
		if TEXTED then TEXTED(s, t) end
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
		local f = HOVER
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
		local a1, a2 = ...
		if s.isProtected and type(a2) == "table" and a2.kind == "Texture" then
			error("Protected frame " .. tostring(s.name or s.kind) .. " cannot anchor to a Texture!", 2)
		end
		s.points[#s.points + 1] = { ... }
		s.point = s.points[#s.points]
		local point, rel, _, x, y = ...
		-- every point's offset, however it is given ((point, x, y) or (point, frame, point, x, y))
		local px, py = x, y
		if type(rel) == "number" then px, py = rel, _ end
		s.pts = s.pts or {}
		s.pts[point] = { px or 0, py or 0 }
		if type(rel) == "table" then s.anchor = rel end
		if point == "TOPRIGHT" and type(rel) == "number" then s.rx, s.ry = rel, _ end
		if point == "CENTER" and type(x) == "number" then s.cx, s.cy = x, y end
		if point == "TOPLEFT" and type(x) == "number" then s.ox, s.oy = x, y end
	end,
	ClearAllPoints = function(s)
		checkProtected(s, "ClearAllPoints")
		s.pts, s.point, s.points, s.allPoints = nil, nil, {}, nil
	end,
	SetAllPoints = function(s, to) checkProtected(s, "SetAllPoints") s.allPoints = to or true end,
	GetNumPoints = function(s) return #s.points end, GetPoint = function(s, i) return unpack(s.points[i] or {}) end,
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
	SetNormalTexture = function(s, t) s.normal = t end,
	SetEnabled = function(s, on) s.enabled = on and true or false end, IsEnabled = function(s) return s.enabled end,
	Enable = function(s) s.enabled = true end, Disable = function(s) s.enabled = false end,
	EnableMouse = function(s, on) s.mouse = on end, EnableMouseWheel = function() end,
	IsHighlightLocked = function(s) return s.highlightLocked == true end,
	LockHighlight = function(s) s.highlightLocked = true end,
	UnlockHighlight = function(s) s.highlightLocked = false end,
	SetScrollChild = function(s, c) s.child = c end, GetScrollChild = function(s) return s.child end, UpdateScrollChildRect = function() end,
	SetStatusBarTexture = function() end, SetStatusBarColor = function() end,
	GetStatusBarTexture = function(s) s._sbTex = s._sbTex or region(s, "Texture") return s._sbTex end,
	SetMinMaxValues = function() end, SetValue = function() end,
	SetAttribute = function(s, k, v) s.attrs[k] = v end, GetAttribute = function(s, k) return s.attrs[k] end,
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
	CreateTexture = function(s)
		local t = region(s, "Texture")
		s.textures = s.textures or {}
		table.insert(s.textures, t)
		if TEXTURES then table.insert(TEXTURES, t) end
		return t
	end,
	SetTexCoord = function(s, ...) s.coords = {...} end,
	SetGradient = function(s, ...) s.gradient = {...} end,
	SetBlendMode = function(s, mode) s.blend = mode end,
	SetRotation = function(s, angle) s.rotation = angle end,
	GetAtlas = function(s) return s.atlas end,
	IsEventRegistered = function(s, ev) return s.events[ev] == true end,
	GetFrameRef = function(s, k) return s.attrs["ref-" .. k] end,
	RegisterForClicks = function(s, ...) s.clicks = {...} end,
	CreateAnimationGroup = function(s) return region(s, "AnimationGroup") end,
	CreateAnimation = function(s) return region(s, "Animation") end,
	SetTarget = function(s, t) s.parent.target = t end,
	SetToAlpha = function(s, v) s.parent.to = v end,
	Play = function(s) if s.target then s.target.alpha = s.to end end,
	AddLine = function(_, t) if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end end,
	CreateFontString = function(s, n, layer, font)
		if n ~= nil and type(n) ~= "string" then error("bad argument #1 to 'CreateFontString' (string expected, got " .. type(n) .. ")", 2) end
		if layer ~= nil and type(layer) ~= "string" then error("bad argument #2 to 'CreateFontString' (string expected, got " .. type(layer) .. ")", 2) end
		if font ~= nil and type(font) ~= "string" then error("bad argument #3 to 'CreateFontString' (string expected, got " .. type(font) .. ")", 2) end
		local f = region(s, "FontString", n)
		if CHAT then table.insert(CHAT, f) end
		f.font, f.fontString, f.w = font, true, 0
		return f
	end,
	CreateLine = function(s) local l = region(s, "Line") l.line = true return l end,
	GetNormalTexture = function(s) return part(s, "normal") end, GetPushedTexture = function(s) return part(s, "pushed") end,
	GetHighlightTexture = function(s) return part(s, "highlight") end, GetDisabledTexture = function(s) return part(s, "disabled") end,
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
	SetVertexOffset SetDesaturation SetFont SetSpacing SetIndentedWordWrap SetShadowColor SetShadowOffset CopyFontObject SetNormalFontObject
	SetHighlightFontObject SetDisabledFontObject SetOrientation SetObeyStepOnDrag SetValueStep SetThumbTexture
	SetPushedTexture SetDisabledTexture SetHighlightTexture SetNormalAtlas SetPushedAtlas SetHighlightAtlas
	SetDisabledAtlas SetHorizTile SetVertTile SetJustifyH SetJustifyV SetNonSpaceWrap SetTextScale
	SetThickness SetStartPoint SetEndPoint SetBackdrop SetBackdropColor SetBackdropBorderColor SetOwner
	SetHyperlink SetMouseMotionEnabled SetMouseClickEnabled SetMotionScriptsWhileDisabled RegisterForDrag
	SetHitRectInsets SetAutoFocus SetHistoryLines SetMultiLine SetMaxLetters HighlightText SetCursorPosition
	AddHistoryLine SetLooping SetToFinalAlpha SetFromAlpha SetDuration SetOrder Stop SetBagItem
	SetInventoryItem SetUnitAura SetSpellByID SetItemKey SetDrawLayer SetResizeBounds SetUserPlaced
	SetToplevel SetMouseWheelEnabled SetMaxBytes SetTextInsets SetNumeric SetColorRGB
]]
for k in inert:gmatch("%S+") do
	if Known(k) then methods[k] = function(_, ...) leak(k, ...) end end
end
Region.__index = methods
REGION_METHODS, REGION_META = methods, Region
function CreateFrame(kind, name, parent, template)
	validParent(false, parent)
	assert(not (parent and (BUILT or DRAWING)), "parented frame while drawing")
	if DRAWING and type(MADE) == "number" then MADE = MADE + 1 end
	if BeforeFrame then BeforeFrame(kind, name, parent, template) end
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

	if FrameCreated then FrameCreated(f, template) end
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
