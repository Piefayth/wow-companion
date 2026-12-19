_UI_ACTIVE_MENU = nil
-- The client owns its menu widgets, even when an addon hooks CreateFrame.
local create = CreateFrame
MenuUtil = {}
function MenuUtil.CreateContextMenu(owner, generator)
	if _UI_ACTIVE_MENU then _UI_ACTIVE_MENU:Hide() end
	local items = {}
	local rootDesc = {
		CreateTitle = function(_, text) items[#items + 1] = { kind = "title", text = text } end,
		CreateDivider = function() items[#items + 1] = { kind = "divider" } end,
		CreateButton = function(_, text, fn)
			local btn = { kind = "button", text = text, fn = fn, enabled = true }
			function btn:SetEnabled(v) self.enabled = not not v end
			items[#items + 1] = btn
			return btn
		end,
		CreateRadio = function(_, text, isSel, setSel, val)
			local btn = { kind = "button", text = (isSel and isSel(val) and "* " or "  ") .. text,
				fn = function() if setSel then setSel(val) end end, enabled = true }
			items[#items + 1] = btn
			return btn
		end,
		CreateCheckbox = function(_, text, isSel, setSel)
			local btn = { kind = "button", text = (isSel and isSel() and "[x] " or "[ ] ") .. text,
				fn = function() if setSel then setSel() end end, enabled = true }
			items[#items + 1] = btn
			return btn
		end,
	}
	if generator then generator(owner, rootDesc) end
	if #items == 0 then return nil end

	local menu = create("Frame", "WCOfflineContextMenu", UIParent)
	menu:SetFrameStrata("TOOLTIP")
	menu:SetFrameLevel(100)
	menu:EnableMouse(true)
	menu:SetBackdrop({
		bgFile = [[Interface\Tooltips\UI-Tooltip-Background]],
		edgeFile = [[Interface\DialogFrame\UI-DialogBox-Border]],
		tile = true, tileSize = 16, edgeSize = 12,
		insets = { left = 3, right = 3, top = 3, bottom = 3 },
	})
	menu:SetBackdropColor(0.06, 0.07, 0.10, 0.96)
	menu:SetBackdropBorderColor(0.80, 0.66, 0.34, 1.0)
	local y, maxW = -8, 160
	menu._buttons = {}
	for _, it in ipairs(items) do
		if it.kind == "divider" then
			local sep = menu:CreateTexture(nil, "ARTWORK")
			sep:SetColorTexture(0.55, 0.45, 0.25, 0.45)
			sep:SetHeight(1)
			sep:SetPoint("TOPLEFT", menu, "TOPLEFT", 8, y - 3)
			sep:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -8, y - 3)
			y = y - 7
		elseif it.kind == "title" then
			local fs = menu:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			fs:SetPoint("TOPLEFT", menu, "TOPLEFT", 12, y)
			fs:SetText(tostring(it.text or ""))
			maxW = math.max(maxW, (fs:GetUnboundedStringWidth() or 80) + 24)
			y = y - 20
		else
			local b = create("Button", nil, menu)
			b:SetHeight(24)
			b:EnableMouse(true)
			b:SetPoint("TOPLEFT", menu, "TOPLEFT", 6, y)
			b:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -6, y)
			local hl = b:CreateTexture(nil, "HIGHLIGHT")
			hl:SetColorTexture(0.95, 0.78, 0.32, 0.22)
			hl:SetAllPoints(b)
			local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
			fs:SetPoint("LEFT", b, "LEFT", 8, 0)
			fs:SetJustifyH("LEFT")
			fs:SetText(tostring(it.text or ""))
			if not it.enabled then fs:SetTextColor(0.5, 0.5, 0.5, 1) end
			maxW = math.max(maxW, (fs:GetUnboundedStringWidth() or 80) + 32)
			b:SetScript("OnClick", function()
				menu:Hide()
				_UI_ACTIVE_MENU = nil
				if it.enabled and it.fn then it.fn() end
			end)
			menu._buttons[#menu._buttons + 1] = b
			y = y - 24
		end
	end
	menu:SetSize(maxW, -y + 8)
	if owner and owner.GetRight then
		menu:SetPoint("TOPLEFT", owner, "TOPRIGHT", 4, 0)
	else
		menu:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	end
	menu:Show()
	_UI_ACTIVE_MENU = menu
	return menu
end
