-- Read-only WoW Forever 1.60.1 behavioral contract probe.
-- Runs identically inside live WoW (via `wow-companion strip --send`) and inside WoWSim.
-- Mutates zero game/character state; creates only temporary hidden frames.
local function runProbe()
	local function encStr(s)
		return '"' .. tostring(s):gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n'):gsub('\r', '\\r'):gsub('\t', '\\t') .. '"'
	end
	local function encode(v)
		local t = type(v)
		if v == nil then return "null"
		elseif t == "boolean" then return v and "true" or "false"
		elseif t == "number" then
			if v ~= v or v == math.huge or v == -math.huge then return "null" end
			if math.floor(v) == v and math.abs(v) < 1e15 then return string.format("%.0f", v) end
			return string.format("%.4f", v)
		elseif t == "string" then return encStr(v)
		elseif t == "table" then
			local n, isArr = 0, true
			for k in pairs(v) do
				n = n + 1
				if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then isArr = false end
			end
			if isArr and n == #v and n > 0 then
				local p = {}
				for i = 1, n do p[i] = encode(v[i]) end
				return "[" .. table.concat(p, ",") .. "]"
			end
			local keys = {}
			for k in pairs(v) do keys[#keys + 1] = tostring(k) end
			table.sort(keys)
			local p = {}
			for i = 1, #keys do
				local k = keys[i]
				p[i] = encStr(k) .. ":" .. encode(v[k])
			end
			return "{" .. table.concat(p, ",") .. "}"
		end
		return encStr(t)
	end

	local function pack(...)
		return { n = select("#", ...), ... }
	end
	local function sig(...)
		local r = pack(...)
		local out = { n = r.n, types = {} }
		for i = 1, r.n do out.types[i] = type(r[i]) end
		return out
	end
	local function safe(fn)
		local ok, res = pcall(fn)
		if not ok then return { err = tostring(res) } end
		return res
	end

	local out = {}

	-- 1. Core Lua & WoW utility globals
	out.core = safe(function()
		local b1, b2, b3, b4 = GetBuildInfo()
		local s1, s2, s3 = strsplit(",", "a,,c")
		local t = { a = 1, b = 2 }
		wipe(t)
		local emptyAfterWipe = (next(t) == nil)
		local c = CopyTable({ x = { y = 7 } })
		local m = CreateFromMixins({ a = 1 }, { b = 2 })
		local tcTrue, tcFalse = "MISSING_FN", "MISSING_FN"
		if type(tContains) == "function" then
			tcTrue = tContains({ "x", "y" }, "y") and true or false
			tcFalse = tContains({ "x", "y" }, "z") and true or false
		end
		return {
			buildTypes = { type(b1), type(b2), type(b3), type(b4) },
			tocInterface = type(b4) == "number" and b4 or nil,
			strsplit = { s1, s2, s3 },
			strjoin = strjoin("-", "a", "b", "c"),
			strtrim = strtrim("  hi \t "),
			wipeEmpty = emptyAfterWipe,
			tContainsTrue = tcTrue,
			tContainsFalse = tcFalse,
			copyTableVal = c.x and c.x.y,
			mixinSum = (m.a or 0) + (m.b or 0),
			bitBand = bit and bit.band(0xF3, 0x0F) or nil,
			bitLshift = bit and bit.lshift(1, 5) or nil,
			hasIsSecretValue = type(issecretvalue) == "function",
			isSecretNormal = type(issecretvalue) == "function" and issecretvalue("abc") or nil,
			hasIsSecure = type(issecure) == "function",
			isSecureNow = type(issecure) == "function" and issecure() or nil,
			hasIsSecureVar = type(issecurevariable) == "function",
			hasCTimer = type(C_Timer) == "table" and type(C_Timer.After) == "function",
		}
	end)

	-- 2. Frame defaults, parent/child visibility, level & scale propagation
	out.frame = safe(function()
		local f = CreateFrame("Frame", nil, UIParent)
		local orphan = CreateFrame("Frame")
		local child = CreateFrame("Frame", nil, f)
		local def = {
			objType = f:GetObjectType(),
			isFrame = f:IsObjectType("Frame"),
			isRegion = f:IsObjectType("Region"),
			isButton = f:IsObjectType("Button"),
			shownDefault = f:IsShown(),
			visibleDefault = f:IsVisible(),
			orphanShown = orphan:IsShown(),
			orphanVisible = orphan:IsVisible(),
			alphaDefault = f:GetAlpha(),
			scaleDefault = f:GetScale(),
			strataDefault = f:GetFrameStrata(),
			levelDiff = child:GetFrameLevel() - f:GetFrameLevel(),
			widthDefault = f:GetWidth(),
			heightDefault = f:GetHeight(),
			numPointsDefault = f:GetNumPoints(),
			parentIsUIParent = (f:GetParent() == UIParent),
			orphanParentNil = (orphan:GetParent() == nil),
			nameNil = (f:GetName() == nil),
			protectedType = type((f:IsProtected())),
			canChangeProt = f.CanChangeProtectedState and f:CanChangeProtectedState() or "MISSING_FN",
		}
		f:SetScale(0.5)
		child:SetScale(0.5)
		f:SetAlpha(0.5)
		child:SetAlpha(0.5)
		def.effScaleRatio = child:GetEffectiveScale() / UIParent:GetEffectiveScale()
		def.effAlpha = child.GetEffectiveAlpha and child:GetEffectiveAlpha() or nil

		f:Hide()
		def.afterHideParentShown = f:IsShown()
		def.afterHideChildShown = child:IsShown()
		def.afterHideChildVisible = child:IsVisible()

		f:Show()
		def.afterShowChildVisible = child:IsVisible()
		f:Hide()
		orphan:Hide()
		return def
	end)

	-- 3. Anchors & geometry return arity/defaults
	out.anchors = safe(function()
		local p = CreateFrame("Frame", nil, UIParent)
		p:Hide()
		p:SetSize(200, 100)
		local c = CreateFrame("Frame", nil, p)
		c:SetPoint("CENTER")
		local pt1 = pack(c:GetPoint(1))
		c:ClearAllPoints()
		local nAfterClear = c:GetNumPoints()
		c:SetPoint("TOPLEFT", 12, -8)
		local pt2 = pack(c:GetPoint(1))
		c:ClearAllPoints()
		c:SetAllPoints()
		local nAllPoints = c:GetNumPoints()
		local ap1 = pack(c:GetPoint(1))
		local ap2 = pack(c:GetPoint(2))
		-- Replacing same anchor point keeps count = 1
		c:ClearAllPoints()
		c:SetPoint("TOPLEFT", p, "TOPLEFT", 1, -1)
		c:SetPoint("TOPLEFT", p, "TOPLEFT", 5, -5)
		local nReplace = c:GetNumPoints()
		local ptRep = pack(c:GetPoint(1))
		return {
			centerArity = pt1.n,
			centerPoint = pt1[1],
			centerRelIsParent = (pt1[2] == p),
			centerRelPoint = pt1[3],
			centerX = pt1[4],
			centerY = pt1[5],
			afterClearCount = nAfterClear,
			short3Arity = pt2.n,
			short3Point = pt2[1],
			short3RelIsParent = (pt2[2] == p),
			short3RelPoint = pt2[3],
			short3X = pt2[4],
			short3Y = pt2[5],
			allPointsCount = nAllPoints,
			allPoints1 = ap1[1],
			allPoints2 = ap2[1],
			replaceCount = nReplace,
			replaceX = ptRep[4],
		}
	end)

	-- 4. Scripts, HookScript order, OnShow/OnHide dedup, Events
	out.scripts = safe(function()
		local f = CreateFrame("Frame", nil, UIParent)
		f:Hide()
		local log = {}
		f:SetScript("OnShow", function() log[#log + 1] = "show1" end)
		f:HookScript("OnShow", function() log[#log + 1] = "showHook" end)
		f:SetScript("OnHide", function() log[#log + 1] = "hide1" end)
		f:Show()
		f:Show() -- already shown: must not refire OnShow
		f:Hide()
		f:Hide() -- already hidden: must not refire OnHide
		local hasEvtBefore = f:IsEventRegistered("BAG_UPDATE")
		f:RegisterEvent("BAG_UPDATE")
		local hasEvtAfter = f:IsEventRegistered("BAG_UPDATE")
		f:UnregisterEvent("BAG_UPDATE")
		local hasEvtUnreg = f:IsEventRegistered("BAG_UPDATE")
		f:RegisterEvent("BAG_UPDATE")
		f:UnregisterAllEvents()
		local hasEvtClear = f:IsEventRegistered("BAG_UPDATE")
		return {
			order = log,
			hasOnShow = f:HasScript("OnShow"),
			hasBogus = f:HasScript("OnDoesNotExist_XYZ"),
			evtBefore = hasEvtBefore and true or false,
			evtAfter = hasEvtAfter and true or false,
			evtUnreg = hasEvtUnreg and true or false,
			evtClear = hasEvtClear and true or false,
		}
	end)

	-- 5. Specialized widgets
	out.widgets = safe(function()
		local root = CreateFrame("Frame", nil, UIParent)
		root:Hide()

		-- Button
		local b = CreateFrame("Button", nil, root)
		local clicked = {}
		b:SetScript("OnClick", function(_, btn, down)
			clicked = { btn = btn, downType = type(down) }
		end)
		b:Click("LeftButton", false)
		local enBefore = b:IsEnabled()
		b:Disable()
		local enDisabled = b:IsEnabled()
		b:Enable()

		-- CheckButton
		local cb = CreateFrame("CheckButton", nil, root)
		local cbDef, cbTrue, cbFalse = "MISSING_FN", "MISSING_FN", "MISSING_FN"
		if cb.GetChecked and cb.SetChecked then
			cbDef = cb:GetChecked()
			cb:SetChecked(true)
			cbTrue = cb:GetChecked()
			cb:SetChecked(false)
			cbFalse = cb:GetChecked()
		end

		-- EditBox
		local eb = CreateFrame("EditBox", nil, root)
		eb:SetAutoFocus(false)
		eb:SetText("123")
		local ebText = eb:GetText()
		local ebNum = eb:GetNumber()

		-- ScrollFrame
		local sf = CreateFrame("ScrollFrame", nil, root)
		sf:SetSize(200, 100)
		local sc = CreateFrame("Frame", nil, sf)
		sc:SetSize(200, 300)
		sf:SetScrollChild(sc)
		sf:SetVerticalScroll(25)

		-- Slider
		local sl = CreateFrame("Slider", nil, root)
		sl:SetMinMaxValues(0, 100)
		sl:SetValueStep(5)
		sl:SetValue(40)
		local slMin, slMax = sl:GetMinMaxValues()

		-- StatusBar
		local sb = CreateFrame("StatusBar", nil, root)
		sb:SetMinMaxValues(0, 50)
		sb:SetValue(20)
		local sbMin, sbMax = sb:GetMinMaxValues()

		-- Texture
		local tx = root:CreateTexture(nil, "ARTWORK", nil, 2)
		local layer, sub = tx:GetDrawLayer()
		tx:SetTexCoord(0.1, 0.9, 0.2, 0.8)
		local tc = tx.GetTexCoord and pack(tx:GetTexCoord()) or { n = -1 }

		-- FontString
		local fs = root:CreateFontString(nil, "OVERLAY")
		fs:SetFont("Fonts\\FRIZQT__.TTF", 12, "")
		fs:SetText("")
		local wEmpty = fs:GetStringWidth()
		fs:SetText("Hello World")
		local wHello = fs:GetStringWidth()

		return {
			btnClickBtn = clicked.btn,
			btnClickDownType = clicked.downType,
			btnEnBefore = enBefore,
			btnEnDisabled = enDisabled,
			cbDefType = type(cbDef),
			cbDefVal = cbDef,
			cbTrueVal = cbTrue,
			cbFalseVal = cbFalse,
			ebText = ebText,
			ebNum = ebNum,
			sfChildMatch = (sf:GetScrollChild() == sc),
			sfScroll = sf:GetVerticalScroll(),
			slMin = slMin, slMax = slMax, slVal = sl:GetValue(), slStep = sl.GetValueStep and sl:GetValueStep() or "MISSING_FN",
			sbMin = sbMin, sbMax = sbMax, sbVal = sb:GetValue(),
			txLayer = layer, txSub = sub, txCoordArity = tc.n,
			fsEmptyZero = (wEmpty == 0),
			fsHelloPos = (wHello > 0),
		}
	end)

	-- 6. Blizzard API edge contracts (CVars, AddOns, Items, Containers, Units, Combat)
	out.apis = safe(function()
		local cvarMissing = C_CVar.GetCVar("WC_NonExistent_CVar_XYZ")
		local cvarBoolMissing = C_CVar.GetCVarBool("WC_NonExistent_CVar_XYZ")
		local addonLoaded = sig(C_AddOns.IsAddOnLoaded("WC_NonExistent_Addon_XYZ"))
		local itemZero = sig(C_Item.GetItemInfo(0))
		local hearthInstant = sig(C_Item.GetItemInfoInstant(6948))
		local bag0Slots = C_Container.GetContainerNumSlots(0)
		local bagOob = C_Container.GetContainerItemInfo(0, 99)
		local unitClass = sig(UnitClass("player"))
		local combat = InCombatLockdown()
		return {
			cvarMissingNil = (cvarMissing == nil),
			cvarBoolMissingType = type(cvarBoolMissing),
			cvarBoolMissingVal = cvarBoolMissing,
			addonLoadedSig = addonLoaded,
			itemZeroSig = itemZero,
			hearthInstantSig = hearthInstant,
			bag0SlotsPos = (type(bag0Slots) == "number" and bag0Slots >= 16),
			bagOobNil = (bagOob == nil),
			unitClassSig = unitClass,
			combatType = type(combat),
			uiParentScalePos = (UIParent:GetEffectiveScale() > 0),
			screenPos = (GetScreenWidth() > 0 and GetScreenHeight() > 0),
		}
	end)

	return encode(out)
end
return runProbe()
