local function edges(r, row)
	if r == row then return row.h, 0 end
	local top, foot
	for _, p in ipairs(r.points) do
		local rt, rf = edges(p.rel, row)
		local y = (p.relPoint:find("TOP") and rt or p.relPoint:find("BOTTOM") and rf or (rt + rf) / 2) + p.y
		if p.point:find("TOP") then top = y elseif p.point:find("BOTTOM") then foot = y end
	end
	top = top or foot + r.h
	foot = foot or top - r.h
	return top, foot
end
function LAMP_AT(high, scale, units)
	SCREEN_H, SCALE = high, scale
	local row = CreateFrame("Button")
	row.h = units
	local lamp = WC.Style.Lamp(row)
	lamp:Show()
	local px = WC.Style.Pixel(row)
	local out = {}
	for i, t in ipairs(lamp.bands) do
		local top, foot = edges(t, row)
		out[i] = { top / px, foot / px, t:IsShown() }
	end
	return out, row.h / px
end
