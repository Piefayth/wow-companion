DRAWING, MADE = false, 0
function stepMotion(dt)
	local pieces = math.max(1, math.ceil(dt / 0.05))
	for i = 1, pieces do WC.Motion.Step(dt / pieces) end
end
C_Spell.GetSpellTexture = function() return 136096 end
C_Item.IsItemDataCachedByID = function() return true end
C_Item.GetItemIconByID = function() return 135349 end
C_Item.GetItemQualityByID = function() return 4 end
C_Item.GetItemQualityColor = function() return 0.64, 0.21, 0.93 end
GetPhysicalScreenSize = function() return 3840, 2160 end
WC = {
	Saved = function() end,
	Perf = { Wrap = function(_, fn) return fn end },
	Module = function() return { On = function() end } end,
	HasAtlas = function() end, Mouse = function() return false end,
	MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
	Companion = { LOG_KEEP = 300 },
}
function watchViewport(t)
	local s, sc = t.scroll, t.scroller
	local function near(a, b, what)
		assert(math.abs(a - b) < 1e-6, ("%s: %.8f vs %.8f"):format(what, a, b))
	end
	local function check()
		local y, view = s:GetVerticalScroll(), s:GetHeight()
		local h = t.height + (t.extra or 0)
		local occupied = #t.rows > 0 or (t.extra or 0) > 0 or (t.pending or 0) > 0
		local doc = occupied and h + WC.Transcript.HALF_GAP or h
		near(t.content:GetHeight(), doc, "scroll child")
		assert(sc:Slack() == 0)
		assert(t.seam.parent == s, "seam must not overhang scroll child")
		local gap = view - (occupied and doc or 0)
		assert(t.inlay:IsShown() == (gap > 0), "inlay beyond free space")
		assert(t.seam:IsShown() == (occupied and gap >= t.seam:GetHeight() / 2))
		assert(t.shade:IsShown() == t.seam:IsShown())
		if doc >= view then
			assert(not t.inlay:IsShown() and not t.seam:IsShown() and not t.shade:IsShown())
		end
		local bottom = math.max(0, doc - view)
		if sc:Mode() == "bottom" and sc.gap:Settled() then
			near(y, math.min(bottom, s:GetVerticalScrollRange()), "bottom pin")
		end
		assert(y <= bottom + 1e-6, "scroll below document")
		local edge = -y
		for _, row in ipairs(t.rows) do
			local band = row.turn
			if band then
				local a = band.point
				assert(a[2] == t.content and a[3]:find("TOP"))
				local top = -y - a[5]
				if band:IsShown() then
					near(top, edge, "turn join")
					local rule = row.divider
					assert(rule:IsShown() == (top > -y))
					if rule:IsShown() then
						assert(rule.point[2] == band and rule.point[3]:find("TOP"))
						near(top - rule.point[5], edge, "divider")
					end
					edge = top + band:GetHeight()
				else
					assert(top >= t.height + WC.Transcript.HALF_GAP - y and not row.divider:IsShown())
				end
			end
		end
		if (t.extra or 0) > 0 then
			local ghosts = t.jobsGhosts
			local foot = ghosts.foot
			assert(foot:IsShown() and foot.point[2] == t.content)
			near(-y - foot.point[5], edge, "pending join")
			assert(ghosts.band:IsShown() and ghosts.band.allPoints == foot)
			edge = edge + foot:GetHeight()
		end
		if #t.rows > 0 or (t.extra or 0) > 0 then
			assert(edge >= h - y - 1e-6, "last backing ended before the document")
			if h >= view then assert(edge >= view - 1e-6, "exposed viewport bottom") end
		end
	end
	local fit, step = t.FitContent, WC.Motion.Step
	function t:FitContent()
		fit(self)
		check()
	end
	function WC.Motion.Step(dt)
		step(dt)
		check()
	end
	return check
end
local module = WC.Module
WC.Module = function(name, ...)
    if name ~= "ActivityDetails" then return module(name, ...) end
    return { On = function(_, event, fn)
        assert(event == "COMBAT_CHANGED")
        detailsCombat = fn
    end }
end
