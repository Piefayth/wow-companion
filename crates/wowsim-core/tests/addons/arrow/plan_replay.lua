local load, has = ...
local T = WC.Travel
function UnitGUID(unit) assert(unit == "player") return "Player-1-00000001" end
function C_AddOns.IsAddOnLoadable(n, character, demandLoaded)
    assert(character == UnitGUID("player") and demandLoaded)
    return has(n)
end
T.Game.LoadAddOn = function(n) return load(n) end
T.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end

WC.Problem = error
-- the game's clock: FPS frames a second, each frame's own work its CPU (a frame that works past its period
-- puts the next one back)
local wall, frameCpu = 0, 0
function debugprofilestop() return wall + CPU_MS() - frameCpu end
function GetTimePreciseSec() return debugprofilestop() / 1000 end
function NEXT_FRAME()
	wall = math.max(wall + 1000 / FPS, debugprofilestop())
	frameCpu = CPU_MS()
end
Harvest = { Height = function(done)
	if Player.busy and Player.busy > 0 then Player.busy=Player.busy-1 return false,"busy" end
	done(Player.z,Player.ze)
	return true
end }
function WC.Arrow.Jumps() return JUMPS and #JUMPS>0 and JUMPS or nil end
function UnitFactionGroup() return Player.side end
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
BUSY = 0
function busy(on)
	if not on then return end
	-- the Compendium's kind of job: wants its whole slice every frame, never done
	WC.Background(function(stop) while debugprofilestop() < stop do BUSY = BUSY + 1 end return false end)
end
function replay(r, label)
	WowCompanionNavKnown = {}
	for _, n in ipairs(r.known) do WowCompanionNavKnown[n] = true end
	JUMPS = r.jumps
	Maps[3000] = { cont = r.to.c, north0 = r.to.x, west0 = r.to.y, name = label }
	local p = Player
	p.ze,p.swim,p.busy,p.side=r.ze,r.swim,r.busy or 0,r.side
	p.cont, p.north, p.west, p.z, p.speed, p.run, p.facing, p.taxi, p.time = r.c, r.x, r.y, r.z, 0, r.run, 0, false, r.now
	local runner = Made[#Made]
	local traced = #TRACES
	PROVIDED.aim(3000, 0, 0, label, r.to)
	local worst, total = 0, 0
	for i = 1, FRAMES do
		NEXT_FRAME()
		local t = CPU_MS()
		ARROW_FRAME:OnUpdate(1 / FPS)
		if runner:IsShown() then runner:OnUpdate(1 / FPS) end
		local dt = CPU_MS() - t
		total = total + dt
		if dt > worst then worst = dt end
		if #TRACES > traced then
			local tr = TRACES[#TRACES]
		LAST = WC.Arrow.Display()
			PROVIDED.release()
			return DESCRIBE.plan(tr), i, total, worst
		end
	end
	PROVIDED.release()
	local words
	for _, m in pairs(Made) do if m.kind == "FontString" then words = words or m:GetText() end end
	return "no first direction in " .. FRAMES .. " frames: " .. tostring(words), FRAMES, total, worst
end
