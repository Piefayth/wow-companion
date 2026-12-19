local S = WC.Style
if InCombatLockdown() or (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or (MailFrame and MailFrame:IsShown())
	or (MerchantFrame and MerchantFrame:IsShown()) or (WC.Market and WC.Market.Open and WC.Market.Open())
	or (WC.Mail and WC.Mail.Open and WC.Mail.Open()) then
	WCAnswer(false, "A fight or an open trade window prevents the probe.")
	return
end
local f = WCHairlines or CreateFrame("Frame", "WCHairlines", UIParent)
f:SetFrameStrata("TOOLTIP")
f:SetScale(WowCompanionLog:GetEffectiveScale() / UIParent:GetEffectiveScale())
f:ClearAllPoints()
f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40.3 / f:GetScale(), -180.7 / f:GetScale())
f:SetSize(200, N * STEP + 20)
if not f.scroll then
	f.bg = f:CreateTexture(nil, "BACKGROUND", nil, -8)
	f.bg:SetAllPoints()
	f.bg:SetColorTexture(0, 0, 0, 1)
	f.scroll = CreateFrame("ScrollFrame", nil, f)
	f.scroll:SetPoint("TOPLEFT", 3.3, -3.7)
	f.scroll:SetPoint("BOTTOMRIGHT", -3, 3)
	f.content = CreateFrame("Frame", nil, f.scroll)
	f.content:SetSize(190, N * STEP + 10)
	f.scroll:SetScrollChild(f.content)
	f.boxes, f.icons = {}, {}
	for k = 1, N do
		f.boxes[k], f.icons[k] = {}, {}
		for c = 1, 2 do
			f.boxes[k][c] = S.Container(f.content)
			local t = f.content:CreateTexture(nil, "ARTWORK")
			t:SetColorTexture(0.2, 0.2, 0.2, 1)
			t.lit = S.Hairframe(f.content, t, { 1, 1, 0, 1 }, true)
			f.icons[k][c] = t
		end
	end
end
if not f.rows then
	f.rows = {}
	for k = 1, N do
		f.rows[k] = {}
		for c = 1, 2 do
			local row = CreateFrame("Frame", nil, f.content)
			row.rule = S.Hairline(row, "BACKGROUND", 3)
			row.rule:SetPoint("BOTTOMLEFT", 1, 0)
			row.rule:SetPoint("BOTTOMRIGHT", -1, 0)
			row.rule:SetVertexColor(c == 1 and 1 or 0, c == 1 and 0 or 1, 1, 1)
			f.rows[k][c] = row
		end
	end
end
f.scroll:SetVerticalScroll(0.37)
for k = 1, N do
	local top = -(2 + (k - 1) * STEP)
	for c = 1, 2 do
		local box, t = f.boxes[k][c], f.icons[k][c]
		box:Set(2 + (c - 1) * 40, top, 34, 7.3 + (k % 5) * 0.31)
		box.hair:Colour(c == 1 and 1 or 0, c == 1 and 0 or 1, 0, 1)
		t:ClearAllPoints()
		t:SetPoint("CENTER", f.content, "TOPLEFT", 100 + (c - 1) * 30 + k * 0.11, top - 5)
		t:SetSize(8 - 2 * S.Snap(f.content, S.HAIR), 8 - 2 * S.Snap(f.content, S.HAIR))
		t.lit:SetShown(true)
		local row = f.rows[k][c]
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", f.content, "TOPLEFT", 150 + (c - 1) * 20, top)
		row:SetSize(16, 6.1 + (k % 7) * 0.23)
		row.rule:Fit()
		if c == 2 then
			row.rule:SetSnapToPixelGrid(true)
			row.rule:SetTexelSnappingBias(0.3)
			for i = 1, 4 do
				box.hair[i]:SetSnapToPixelGrid(true)
				box.hair[i]:SetTexelSnappingBias(0.3)
				t.lit[i]:SetSnapToPixelGrid(true)
				t.lit[i]:SetTexelSnappingBias(0.3)
			end
		end
	end
end
f:Show()
C_Timer.After(6, function() f:Hide() end)
local s = f:GetEffectiveScale() * select(2, GetPhysicalScreenSize()) / 768
WCAnswer(true, string.format("%.4f %.4f %.6f %d %d", f:GetLeft() * s, select(2, GetPhysicalScreenSize()) - f:GetTop() * s, s, GetPhysicalScreenSize()))
