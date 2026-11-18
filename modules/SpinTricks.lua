-- Spin tricks (the player, 2026-11-18): turning while airborne out of combat is
-- scored. Every full circle in the air adds one to the combo, stamped down big
-- over the ring the moment it completes, with a chime and a spark. Landing confirms nothing:
-- the combo goes on while each next jump, taken off within COMBO_GAP seconds of
-- landing, makes at least one circle; it ends timed out, missed (a jump with no
-- circle) or in combat, saying so under it.
-- A ring of pips fills continuously with the circle under way, the way they turn, this jump's
-- degrees counting live in its middle (from 0 each jump). A completed circle is
-- banked: the next may turn either way (left then right is 720, not 0).
-- The combo heats up to HOT: bigger, faster sparks, a whiter tint, and embers
-- rising off the ring from x3.
-- A clean run stays in the air and turns only there (the player: you steer by
-- overturning in the air): under the ring a live meter shows the combo's share
-- of time in the air since its first takeoff and the degrees turned on the
-- ground between its jumps. Air drains red while on the ground; a ground turn
-- flashes red with a buzz, once a gap. At the end the meter keeps the combo's
-- own, up to its last scoring landing. Each takeoff in a combo says the gap
-- it left: its time on the ground and degrees turned there, red when any,
-- judged the way DDR judges a step (the player): the best word both the time
-- and the turn reach, from JUDGES, popped in big; a missed jump is Miss. The
-- combo's end counts its words.
-- Tightness is how fast a jump spins: every scoring jump lands showing its
-- degrees per second in the air and its time, so a short jump and a long one
-- are measured alike (the player). Beating the best ever is "tight!", a chime
-- and a spark; the combo's summary gives its own over all its air time.
-- Smoothness is how even the turn was while turning (the player): the jump's
-- turn rate in SLICE-long slices, from the first slice that turned to the last,
-- is 100% less its spread over its mean (slices weighted by their time). The
-- slices even out the game's facing, which moves in bursts frame to frame; still
-- air before and after the turning is not counted. Shown with each landing; the
-- combo's summary gives its own, weighted by air time.
-- A landing is a frame with IsFalling false, or the jump key pressed on the
-- ground while it never read false (a frame-perfect hop).
-- Facing comes from GetPlayerFacing (nil in instances: nothing scores there).
local M = WC.Module('SpinTricks')
-- rules: ok S is our saved settings (WC.Settings), not Blizzard's
local S = WC.Settings('SpinTricks', { bestSpin = 0, bestCombo = 0, bestTight = 0 })

local COMBO_GAP = 1.5
-- the gap's windows: time on the ground (DDR's own timing windows, seconds)
-- and degrees turned there; the first a gap fits both of is its word
local JUDGES = {
	{ 'Marvelous', 0.017, 0, { 1, 0.97, 0.85 } },
	{ 'Perfect', 0.033, 1, { 1, 0.82, 0.2 } },
	{ 'Great', 0.092, 3, { 0.4, 0.95, 0.4 } },
	{ 'Good', 0.142, 6, { 0.35, 0.7, 1 } },
	{ 'OK', 0.225, 12, { 0.8, 0.5, 1 } },
	{ 'Bad', math.huge, math.huge, { 0.85, 0.35, 0.25 } },
}
local MISS = { 'Miss', 0, 0, { 1, 0.2, 0.2 } }
-- a circle counts at 357 real degrees; the 3 forgiven are spread evenly over
-- the circle (every degree shown is 360/357 of one turned), so nothing jumps
local STRETCH = 360 / (360 - 3)
local HOT = 10
local SLICE = 0.05
local JUMPLOG = 20
local TAU = 2 * math.pi
local PIPS = 24
local RADIUS = 50
local CROWN = RADIUS + 30 -- the combo's centre above the ring's
local DISC = 'Interface\\CharacterFrame\\TempPortraitAlphaMask'
local SPARK = 'AftLevelup-WhiteStarBurst'
local HALO = 'ChallengeMode-Runes-CircleGlow'
local SOUNDS = { 'IG_QUEST_LIST_COMPLETE', 'UI_GARRISON_TOAST_MISSION_COMPLETE', 'UI_ADVENTURES_ADVENTURER_LEVEL_UP' }

local LIT = WowCompanion_Style and WowCompanion_Style.BRONZE_LIT or { 0.95, 0.80, 0.53 }

local function sound(circles)
	local id = SOUNDKIT and SOUNDKIT[SOUNDS[math.min(circles, #SOUNDS)]]
	if id then PlaySound(id) end
end

-- 0 at no combo, 1 at HOT; bronze heats to white gold
local function heat(combo) return math.min(combo / HOT, 1) end
local function tint(h)
	return LIT[1] + (1 - LIT[1]) * h, LIT[2] + (0.96 - LIT[2]) * h, LIT[3] + (0.82 - LIT[3]) * h
end

-- each piece made once per session, so a new version adds only what it lacks
local function build()
	local f = WCSpinFrame or CreateFrame('Frame', 'WCSpinFrame', UIParent)
	f:SetSize(2 * RADIUS + 12, 2 * RADIUS + 12)
	f:SetPoint('CENTER', UIParent, 'CENTER', 0, 210)
	f:SetFrameStrata('HIGH')
	if not f.pips then
		f.pips = {}
		for i = 1, PIPS do
			local p = f:CreateTexture(nil, 'ARTWORK')
			p:SetTexture(DISC)
			p:SetSize(10, 10)
			local a = math.pi / 2 - (i - 0.5) / PIPS * TAU
			p:SetPoint('CENTER', f, 'CENTER', RADIUS * math.cos(a), RADIUS * math.sin(a))
			f.pips[i] = p
		end
		f.degrees = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalHuge')
		f.degrees:SetPoint('CENTER')
		f.combo = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalHuge')
		f.line = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalLarge')
		-- the stamp: the combo drops in from twice its size
		local stamp = f:CreateAnimationGroup()
		local drop = stamp:CreateAnimation('Scale')
		drop:SetTarget(f.combo)
		drop:SetScaleFrom(2.2, 2.2); drop:SetScaleTo(1, 1); drop:SetDuration(0.14); drop:SetSmoothing('IN')
		f.stamp = stamp
		local out = f:CreateAnimationGroup()
		local fade = out:CreateAnimation('Alpha')
		fade:SetFromAlpha(1); fade:SetToAlpha(0); fade:SetStartDelay(2); fade:SetDuration(0.5)
		out:SetScript('OnFinished', function() f:Hide() end)
		f.out = out
	end
	if not f.spark then
		-- the spark on the combo, a flash round the ring
		f.spark = f:CreateTexture(nil, 'OVERLAY')
		f.spark:SetAtlas(SPARK)
		f.spark:SetBlendMode('ADD')
		f.spark:SetSize(70, 70)
		f.spark:SetAlpha(0)
		local burst = f:CreateAnimationGroup()
		local grow = burst:CreateAnimation('Scale')
		grow:SetTarget(f.spark)
		grow:SetScaleFrom(0.3, 0.3); grow:SetScaleTo(1.4, 1.4); grow:SetDuration(0.35); grow:SetSmoothing('OUT')
		local show = burst:CreateAnimation('Alpha')
		show:SetTarget(f.spark)
		show:SetFromAlpha(1); show:SetToAlpha(0); show:SetDuration(0.35)
		f.burst = burst
		f.flash = f:CreateTexture(nil, 'BACKGROUND')
		f.flash:SetAtlas(HALO)
		f.flash:SetBlendMode('ADD')
		f.flash:SetSize(2 * RADIUS + 50, 2 * RADIUS + 50)
		f.flash:SetPoint('CENTER')
		f.flash:SetAlpha(0)
		local flare = f:CreateAnimationGroup()
		local lit = flare:CreateAnimation('Alpha')
		lit:SetTarget(f.flash)
		lit:SetFromAlpha(0.9); lit:SetToAlpha(0); lit:SetDuration(0.45)
		f.flare = flare
		f.motes, f.spare = {}, {}
	end
	f:Hide()
	return f
end

-- the ring: `fill` pips lit in this heat's colour, the one under way lighting
-- in proportion, so the ring fills continuously and the last pip with it; it
-- fills from the top the way the player turns (left: anticlockwise)
local DIM = { 0.35, 0.3, 0.22, 0.6 }
local function ring(f, fill, h, left)
	local r, g, b = tint(h)
	for i, p in ipairs(f.pips) do
		local k = math.max(0, math.min(1, fill - ((left and PIPS + 1 - i or i) - 1)))
		p:SetVertexColor(DIM[1] + (r - DIM[1]) * k, DIM[2] + (g - DIM[2]) * k, DIM[3] + (b - DIM[3]) * k,
			DIM[4] + (1 - DIM[4]) * k)
	end
end

-- motes: soft additive dots flying from a point, falling (g < 0) or rising
local function mote(f, x, y, vx, vy, g, size, life, h)
	local m = table.remove(f.spare)
	if not m then
		m = { tex = f:CreateTexture(nil, 'OVERLAY') }
		m.tex:SetTexture(DISC)
		m.tex:SetBlendMode('ADD')
	end
	m.x, m.y, m.vx, m.vy, m.g, m.size, m.life, m.t = x, y, vx, vy, g, size, life, 0
	local r, gg, b = tint(math.min(1, h + math.random() * 0.3))
	m.tex:SetVertexColor(r, gg, b)
	m.tex:Show()
	f.motes[#f.motes + 1] = m
end

local function stepMotes(f, dt)
	local motes = f.motes
	for i = #motes, 1, -1 do
		local m = motes[i]
		m.t = m.t + dt
		if m.t >= m.life then
			m.tex:Hide()
			table.remove(motes, i)
			f.spare[#f.spare + 1] = m
		else
			m.vy = m.vy + m.g * dt
			m.x, m.y = m.x + m.vx * dt, m.y + m.vy * dt
			local k = 1 - m.t / m.life
			m.tex:ClearAllPoints()
			m.tex:SetPoint('CENTER', f, 'CENTER', m.x, m.y)
			m.tex:SetSize(m.size * (0.4 + 0.6 * k), m.size * (0.4 + 0.6 * k))
			m.tex:SetAlpha(k)
		end
	end
end

-- a circle closed: the spark, the flash, and a burst off the combo that grows with it
local function spark(f, combo)
	local h = heat(combo)
	f.burst:Stop(); f.burst:Play()
	f.flare:Stop(); f.flare:Play()
	for _ = 1, math.min(8 + combo * 4, 60) do
		local a = math.random() * TAU
		local speed = (80 + 260 * h) * (0.5 + math.random())
		mote(f, 0, CROWN, speed * math.cos(a), speed * math.sin(a), -260,
			5 + 7 * h * math.random(), 0.45 + 0.5 * h, h)
	end
end

function M:Enable()
	local f = build()
	f.degrees:SetFont(f.degrees:GetFont(), 30, 'THICKOUTLINE')
	f.degrees:SetTextColor(LIT[1], LIT[2], LIT[3])
	f.combo:SetFont(f.combo:GetFont(), 44, 'THICKOUTLINE')
	-- the combo crowns the ring and the sparks fly off it; why it ended goes under
	f.combo:ClearAllPoints()
	f.combo:SetPoint('CENTER', f, 'CENTER', 0, CROWN)
	f.spark:ClearAllPoints()
	f.spark:SetPoint('CENTER', f, 'CENTER', 0, CROWN)
	f.meter = f.meter or f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalLarge')
	f.meter:ClearAllPoints()
	f.meter:SetPoint('TOP', f, 'BOTTOM', 0, -2)
	if not f.judge then
		f.judge = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalHuge')
		local pop = f:CreateAnimationGroup()
		local grow = pop:CreateAnimation('Scale')
		grow:SetTarget(f.judge)
		grow:SetScaleFrom(1.7, 1.7); grow:SetScaleTo(1, 1); grow:SetDuration(0.12); grow:SetSmoothing('IN')
		f.judgePop = pop
	end
	f.judge:SetFont(f.judge:GetFont(), 28, 'THICKOUTLINE')
	f.judge:ClearAllPoints()
	f.judge:SetPoint('TOP', f.meter, 'BOTTOM', 0, -4)
	f.line:ClearAllPoints()
	f.line:SetPoint('TOP', f.judge, 'BOTTOM', 0, -2)
	f.line:SetTextColor(0.6, 0.6, 0.6)
	local air, last, turned, circles = false, nil, 0, 0
	local combo, landedAt, embers = 0, nil, 0
	-- the combo's flow: when its first jump left the ground, time in the air,
	-- the last scoring landing, ground turning counted and still pending (a gap
	-- counts once the jump after it scores)
	local takeoff, start, airTime, lastLand, groundTurn, pendingTurn, groundFacing = 0, 0, 0, nil, 0, 0, nil
	local spun = 0 -- the combo's degrees turned in the air
	-- this jump's slices (degrees and seconds each, the one under way last),
	-- and the combo's smoothness summed over its air time
	local sliceDeg, sliceT, smoothSum = { 0 }, { 0 }, 0
	local jumpLog = {}

	-- how even the turn was from the first slice that turned to the last
	local function smoothness()
		local first, last = nil, nil
		for i = 1, #sliceDeg do
			if sliceDeg[i] > 0 and sliceT[i] > 0 then first, last = first or i, i end
		end
		if not first then return 0 end
		local t, deg = 0, 0
		for i = first, last do t, deg = t + sliceT[i], deg + sliceDeg[i] end
		local mean, var = deg / t, 0
		for i = first, last do
			var = var + (sliceDeg[i] / sliceT[i] - mean) ^ 2 * sliceT[i]
		end
		return math.max(0, 1 - math.sqrt(var / t) / mean)
	end
	-- the last ground turn, and whether this gap has buzzed yet
	local hurt, stung = 0, false
	local GOOD = ('|cff%02x%02x%02x'):format(LIT[1] * 255, LIT[2] * 255, LIT[3] * 255)
	local BAD = '|cffff4030'
	local BUZZ = SOUNDKIT and SOUNDKIT.UI_GARRISON_ARCHITECT_TABLE_BUILDING_PLACEMENT_ERROR

	local function meter(airShare, ground, draining, sore)
		f.meter:SetText(('%sair %d%%|r  ·  %s%d° ground|r'):format(draining and BAD or GOOD,
			math.floor(100 * airShare + 0.5), sore and BAD or GOOD, math.floor(ground + 0.5)))
	end

	-- the combo's words, counted
	local tally = {}
	local function judge(j)
		f.judge:SetText(j[1])
		f.judge:SetTextColor(j[4][1], j[4][2], j[4][3])
		f.judgePop:Stop(); f.judgePop:Play()
		tally[j[1]] = (tally[j[1]] or 0) + 1
	end

	local function live()
		f.out:Stop()
		f:SetAlpha(1)
		f:Show()
	end

	-- the combo ends: its count stays a moment with why, then fades
	local function endCombo(why)
		local record = combo >= 2 and combo > S.bestCombo
		if record then S.bestCombo = combo end -- rules: ok our settings
		if f:IsShown() then
			ring(f, 0, 0)
			local said = record and '|cffffd100best!|r' or why
			if combo >= 2 and lastLand and lastLand > start then
				meter(airTime / (lastLand - start), groundTurn, false, false)
				said = ('%s  ·  %d°/s  ·  smooth %d%%'):format(said, math.floor(spun / airTime + 0.5),
					math.floor(100 * smoothSum / airTime + 0.5))
				local words = {}
				for _, j in ipairs(JUDGES) do
					if tally[j[1]] then words[#words + 1] = ('%d %s'):format(tally[j[1]], j[1]) end
				end
				if #words > 0 then said = said .. '\n' .. table.concat(words, '  ·  ') end
			else
				f.meter:SetText('')
			end
			f.line:SetText(said)
			f.out:Play()
		end
		combo, landedAt, lastLand, groundFacing = 0, nil, nil, nil
	end

	-- what heats with the combo, each frame it shows
	local function glow(dt)
		local h = heat(combo)
		f.combo:SetTextColor(tint(h))
		if combo >= 3 then
			embers = embers + dt * math.min(combo * 3, 40)
			while embers >= 1 do
				embers = embers - 1
				local a = math.random() * TAU
				mote(f, RADIUS * math.cos(a), RADIUS * math.sin(a), (math.random() - 0.5) * 30,
					25 + 40 * math.random(), 20, 3 + 5 * h * math.random(), 0.8 + 0.6 * math.random(), h)
			end
		end
	end

	-- a landing: the jump scores, or misses the combo
	local function land(now)
		local deg = (circles + math.abs(turned) * STRETCH / TAU) * 360
		air, turned = false, 0
		if circles > 0 then
			local t = now - takeoff
			landedAt, lastLand = now, now
			airTime, spun = airTime + t, spun + deg
			groundFacing, pendingTurn = GetPlayerFacing(), 0
			local rate = math.floor(deg / t + 0.5)
			local smooth = smoothness()
			smoothSum = smoothSum + smooth * t
			-- where smoothness is lost (the player asked): each scoring jump's slice
			-- rates, sent once WCSpinProbe names a read and JUMPLOG jumps are in
			local rates = {}
			for i = 1, #sliceT do
				rates[i] = sliceT[i] > 0 and math.floor(sliceDeg[i] / sliceT[i] + 0.5) or 0
			end
			jumpLog[#jumpLog + 1] = ('%d %d%% %s'):format(circles, math.floor(100 * smooth + 0.5),
				table.concat(rates, ' '))
			if #jumpLog > JUMPLOG then table.remove(jumpLog, 1) end
			if WCSpinProbe and #jumpLog >= JUMPLOG and WowCompanion_Strip then
				WowCompanion_Strip.Send(('WCREQ %s\n%s'):format(WCSpinProbe, table.concat(jumpLog, '\n')), 30)
				WCSpinProbe, jumpLog = nil, {}
			end
			local feel = ('  ·  smooth %d%%'):format(math.floor(100 * smooth + 0.5))
			if rate > S.bestTight then
				S.bestTight = rate -- rules: ok our settings
				f.line:SetText(('|cffffd100tight!|r %d°/s  ·  %.2fs'):format(rate, t) .. feel)
				PlaySound(SOUNDKIT.UI_EPICLOOT_TOAST)
				spark(f, combo)
			else
				f.line:SetText(('%d°/s  ·  %.2fs'):format(rate, t) .. feel)
			end
		elseif combo > 0 then
			judge(MISS)
			endCombo('missed')
		elseif f:IsShown() then
			f.out:Play()
		end
	end

	-- the jump key pressed on the ground. A jump taken the frame it lands never
	-- shows IsFalling false to a frame; this press says it touched down. A jump
	-- repeated by holding the key calls nothing, and is still not seen.
	local hopped, hopLast = false, nil
	WCSpinHop = function() if not IsFalling() then hopped = true end end
	if not WCSpinHooked then
		WCSpinHooked = true
		hooksecurefunc('JumpOrAscendStart', function() if WCSpinHop then WCSpinHop() end end)
	end

	local driver = WCSpinTricksDriver or CreateFrame('Frame', 'WCSpinTricksDriver')
	driver:SetScript('OnUpdate', function(_, dt)
		local now = GetTime()
		if f:IsShown() then
			stepMotes(f, dt)
			glow(dt)
		end
		if InCombatLockdown() or IsFlying() or IsSwimming() then
			if air or combo > 0 then
				air, last, turned, circles = false, nil, 0, 0
				endCombo('combat')
			end
			return
		end
		local falling = IsFalling()
		if falling and air and hopped then
			-- landed and left again between two frames: score the landing, and
			-- the new jump turns on from the last facing seen
			land(now)
			hopLast = last
		end
		hopped = false
		if falling then
			local facing = GetPlayerFacing()
			if not facing then air, last = false, nil; return end
			if not air then
				air, last, turned, circles = true, hopLast or facing, 0, 0
				hopLast = nil
				-- the gap just left: how long on the ground, how far turned there
				if landedAt then
					local gap, off = now - landedAt, math.floor(pendingTurn + 0.5)
					for _, j in ipairs(JUDGES) do
						if gap <= j[2] and off <= j[3] then judge(j); break end
					end
					f.line:SetText(('%s%.2fs|r on the ground  ·  %s%d° off|r'):format(
						GOOD, gap, off > 0 and BAD or GOOD, off))
				end
				takeoff, groundFacing, stung = now, nil, false
				sliceDeg, sliceT = { 0 }, { 0 }
				return
			end
			local d = facing - last
			if d > math.pi then d = d - TAU elseif d < -math.pi then d = d + TAU end
			-- `turned` is the circle under way, signed; a full one is banked
			turned, last = turned + d, facing
			local n = #sliceT
			if sliceT[n] >= SLICE then n = n + 1; sliceDeg[n], sliceT[n] = 0, 0 end
			sliceDeg[n], sliceT[n] = sliceDeg[n] + math.abs(d) * 360 / TAU, sliceT[n] + dt
			local full = TAU / STRETCH
			while math.abs(turned) >= full do
				turned = turned - (turned > 0 and full or -full)
				circles, combo = circles + 1, combo + 1
				if combo == 1 then
					start, airTime, groundTurn, spun, tally, smoothSum = takeoff, 0, 0, 0, {}, 0
				elseif circles == 1 then
					groundTurn = groundTurn + pendingTurn
				end
				pendingTurn = 0
				if circles > S.bestSpin then S.bestSpin = circles end -- rules: ok our settings
				live()
				sound(circles)
				spark(f, combo)
				f.stamp:Stop()
				f.stamp:Play()
			end
			local part = math.abs(turned) / full
			local deg = (circles + part) * 360
			if deg >= 15 or combo > 0 then
				live()
				if combo == 0 then f.line:SetText(''); f.meter:SetText(''); f.judge:SetText('') end
				ring(f, part * PIPS, heat(combo), turned > 0)
				f.degrees:SetText(math.floor(deg) .. '°')
				f.combo:SetText(combo > 0 and ('x%d'):format(combo) or '')
			end
		elseif air then
			land(now)
		elseif landedAt and now - landedAt > COMBO_GAP then
			endCombo('timed out')
		elseif groundFacing then
			local facing = GetPlayerFacing()
			if facing then
				local d = facing - groundFacing
				if d > math.pi then d = d - TAU elseif d < -math.pi then d = d + TAU end
				pendingTurn, groundFacing = pendingTurn + math.abs(d) * 360 / TAU, facing
				if d ~= 0 then
					hurt = now
					if not stung and BUZZ then PlaySound(BUZZ) end
					stung = true
				end
			end
		end
		if combo > 0 then
			local inAir = air and now - takeoff or 0
			meter((airTime + inAir) / math.max(now - start, 0.01), groundTurn + pendingTurn,
				not air, now - hurt < 0.4)
		end
	end)
	self.driver = driver
end
