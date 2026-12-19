LOG = {}
local function log(s) LOG[#LOG + 1] = s end
function TAKE() local s = table.concat(LOG, " | ") LOG = {} return s end
FIGHT, OPEN, FRAMES, EVENTS, LOADS = false, nil, 0, nil, {}
-- an addon loaded: every load watch still registered hears it
function LOADED() for _, l in ipairs(LOADS) do if l.f.load then l.fn(l.f, "ADDON_LOADED") end end end
InCombatLockdown = function() return FIGHT end
TIMERS = {}
C_Timer = { After = function(_, fn) TIMERS[#TIMERS + 1] = fn end }
function FLUSH()
	while #TIMERS > 0 do
		local run = TIMERS
		TIMERS = {}
		for _, fn in ipairs(run) do fn() end
	end
end
ERRORS = {}
geterrorhandler = function() return function(e) ERRORS[#ERRORS + 1] = tostring(e) end end
C_AuctionHouse = { CloseAuctionHouse = function() log("CloseAuctionHouse") end }
C_Item = { UnlockItem = function(loc) log("unlock " .. loc.name) end, GetItemLink = function(loc) return loc.name end }
-- their Sell tab's two forms: what each holds (a location of theirs, made at each hand-over)
THEIRS_ITEM, THEIRS_COMMODITY = nil, nil
function LOC(name) return { name = name, IsValid = function() return true end } end
function SetUIPanelAttribute(f, name, value) log(("attr %s %s"):format(name, tostring(value))) end
function GetUIPanelLayoutAttribute(name) return name == "PANEl_SPACING_X" and 32 or nil end
function CreateFrame()
	FRAMES = FRAMES + 1
	local f = {}
	function f:RegisterEvent(e) self.load = e == "ADDON_LOADED" or self.load end
	function f:UnregisterEvent(e) if e == "ADDON_LOADED" then self.load = false end end
	-- the stand-in's own load watch, apart from the file's events
	function f:SetScript(_, fn) if self.load then LOADS[#LOADS + 1] = { f = self, fn = fn } else EVENTS = fn end end
	function f:CreateAnimationGroup()
		local g = {}
		function g:CreateAnimation()
			local a = {}
			function a:SetFromAlpha() end
			function a:SetToAlpha(to) g.to = to end
			function a:SetDuration() end
			function a:SetTarget(t) g.target = t end
			return a
		end
		function g:SetToFinalAlpha() end
		function g:SetLooping(l) self.looping = l end
		-- a held animation stopped: what it held given back
		function g:Stop() if self.looping and self.playing then self.playing = false log("given back " .. tostring(self.target and self.target.name)) end end
		function g:Play()
			if self.looping then
				if self.playing then return end
				self.playing = true
			end
			log((self.to == 0 and "unseen " or "seen ") .. tostring(self.target and self.target.name))
		end
		return g
	end
	return f
end
-- the controller's pointer (SmartNavigation's)
SmartNavigation = {
	IsForbidden = function() return false end,
	Pointer = { name = "Pointer", IsForbidden = function() return false end },
}
THEIRS = { name = "AuctionHouseFrame", shown = false }
function THEIRS:IsShown() return self.shown end
function THEIRS:GetWidth() return 800 end
function THEIRS:GetHeight() return 538 end
function THEIRS:GetScale() return 1 end
THEIRS.ItemSellFrame = { GetItem = function() return THEIRS_ITEM end }
THEIRS.CommoditiesSellFrame = { GetItem = function() return THEIRS_COMMODITY end }
WINDOW = { opening = 0, shown = false, hooks = {} }
function WINDOW:HookScript(name, fn) self.hooks[name] = fn log("hook " .. name) end
function WINDOW:Hide() if self.shown then self.shown = false log("window:Hide") self.hooks.OnHide(self) end end
function WINDOW.AtLeast(w, h) log(w and ("AtLeast %d %d"):format(w, h) or "AtLeast nil") end
local owed = {}
function FIGHT_ENDS() FIGHT = false local run = owed owed = {} for _, fn in ipairs(run) do fn() end end
function COMPANION()
	return { window = function() return WINDOW end, ShowTab = function(name) log("tab " .. name) end,
		Open = function(kind, key) log(("open %s %s"):format(kind, tostring(key))) end }
end
WC = {
	Market = { Open = function() return OPEN end },
	AuctionBuying = { Tool = function() return { Home = function() log("Home") end, list = { Reset = function() log("fresh pick") end } } end },
	ShowPanel = function(f) if not f.shown then f.opening = f.opening + 1 end f.shown = true log("ShowPanel") end,
	HidePanel = function(f) log("HidePanel") f:Hide() end,
	PanelShown = function(f) return f.shown end,
	OutOfCycle = function(f) log("OutOfCycle " .. f.name) end,
	ReturnFocus = function(f) log(f == WINDOW and "focus ours" or "focus ?") end,
	Mouse = function() return MOUSE == true end,
	SmartNavPointer = function()
		local p = SmartNavigation and not SmartNavigation:IsForbidden() and SmartNavigation.Pointer
		return p and not p:IsForbidden() and p or nil
	end,
	AfterCombat = function(fn) if FIGHT then owed[#owed + 1] = fn else fn() end end,
	Use = function() return { kind = function(link) return "kind:" .. link end } end,
}
function LOCKED() EVENTS(nil, "ITEM_LOCK_CHANGED") FLUSH() end
function HOUSE(open, defer)
	OPEN = open and "Horde" or nil
	THEIRS.shown = open
	AuctionHouseFrame = THEIRS
	EVENTS(nil, open and "AUCTION_HOUSE_SHOW" or "AUCTION_HOUSE_CLOSED")
	if not defer then FLUSH() end
end
