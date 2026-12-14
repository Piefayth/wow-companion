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

	-- 1. Core Lua 5.1 & WoW Forever 1.60.1 C++ engine primitives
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
		local tdTbl = { 10, 20, 30, 20 }
		local tdCnt = tDeleteItem and tDeleteItem(tdTbl, 20) or -1
		local xpOk, xpRes = xpcall(function(a, b) return a + b end, function(e) return e end, 19, 23)
		local ts1, ts2, ts3 = tostringall(1, nil, "x")
		local unord = { 10, 20, 30 }
		if table.removeunordered then table.removeunordered(unord, 1) end
		return {
			buildTypes = { type(b1), type(b2), type(b3), type(b4) },
			tocInterface = type(b4) == "number" and b4 or nil,
			strsplit = { s1, s2, s3 },
			strjoin = strjoin("-", "a", "b", "c"),
			strtrim = strtrim("  hi \t "),
			strconcat = strconcat("a", "b", "c"),
			posFormat = string.format("%2$s %1$d %1$04d %%1$s", 7, "ok"),
			wipeEmpty = emptyAfterWipe,
			tContainsTrue = tcTrue,
			tContainsFalse = tcFalse,
			tIndexOf = tIndexOf and tIndexOf({ "a", "b", "c" }, "b") or -1,
			tDeleteItemCount = tdCnt,
			tDeleteItemLen = #tdTbl,
			tableCount = table.count and table.count({ a = 1, b = 2, c = 3 }) or -1,
			tableIsEmptyTrue = table.isempty and table.isempty({}) or false,
			tableIsEmptyFalse = table.isempty and table.isempty({ 1 }) or false,
			tableRemoveUnordLen = #unord,
			tableRemoveUnordFirst = unord[1],
			mathClampHi = math.clamp and math.clamp(15, 0, 10) or -1,
			mathClampLo = math.clamp and math.clamp(-5, 0, 10) or -1,
			mathSaturate = math.saturate and math.saturate(1.5) or -1,
			mathLerp = math.lerp and math.lerp(10, 20, 0.25) or -1,
			mathRound = math.round and math.round(2.6) or -1,
			mathSignNeg = math.sign and math.sign(-9) or 0,
			mathSignZero = math.sign and math.sign(0) or -1,
			mathWrap = math.wrap and math.wrap(370, 0, 360) or -1,
			xpcallVararg = xpOk and xpRes or -1,
			tostringall = { ts1, ts2, ts3 },
			breakUpNum = BreakUpLargeNumbers and BreakUpLargeNumbers(1234567) or "",
			copyTableVal = c.x and c.x.y,
			mixinSum = (m.a or 0) + (m.b or 0),
			bitBand = bit and bit.band(0xF3, 0x0F) or nil,
			bitLshift = bit and bit.lshift(1, 5) or nil,
			hasIsSecretValue = type(issecretvalue) == "function",
			isSecretNormal = type(issecretvalue) == "function" and issecretvalue("abc") or nil,
			hasIsSecretTable = type(issecrettable) == "function",
			canAccessNormal = type(canaccessvalue) == "function" and canaccessvalue("abc") or nil,
			hasIsSecure = type(issecure) == "function",
			isSecureNow = type(issecure) == "function" and issecure() or nil,
			hasIsSecureVar = type(issecurevariable) == "function",
			hasCTimer = type(C_Timer) == "table" and type(C_Timer.After) == "function",
			projectID = WOW_PROJECT_ID,
			projectCamelot = WOW_PROJECT_CAMELOT,
			maxClasses = MAX_CLASSES,
			druidBearForm = DRUID_BEAR_FORM,
			numBagSlots = NUM_BAG_SLOTS,
			invslotHead = INVSLOT_HEAD,
		}
	end)

	-- 1b. Forever 1.60.1 Enums, Constants, GlobalStrings & Colors
	out.data = safe(function()
		local r, g, b = C_ColorUtil.ConvertHSVToRGB(0, 1, 1)
		local h, s, v = C_ColorUtil.ConvertRGBToHSV(0, 1, 0)
		local uiColors = C_UIColor and C_UIColor.GetColors and C_UIColor.GetColors() or {}
		local q4 = C_ColorOverrides and C_ColorOverrides.GetColorForQuality and C_ColorOverrides.GetColorForQuality(4)
		return {
			enumQualityEpic = Enum.ItemQuality.Epic,
			enumQualityCount = Enum.ItemQualityMeta and Enum.ItemQualityMeta.NumValues,
			enumRestrictCombat = Enum.AddOnRestrictionType.Combat,
			enumRestrictInactive = Enum.AddOnRestrictionState.Inactive,
			enumItemClassArmor = Enum.ItemClass.Armor,
			enumItemClassTrade = Enum.ItemClass.Tradegoods,
			enumPowerMana = Enum.PowerType.Mana,
			enumCompressDeflate = Enum.CompressionMethod.Deflate,
			constNumBagSlots = Constants.InventoryConstants.NumBagSlots,
			constMaxAccountMacros = Constants.MacroConsts.MAX_ACCOUNT_MACROS,
			constMaxCurrency = Constants.CurrencyConsts.MAX_CURRENCY_QUANTITY,
			constMaxCharNameBytes = Constants.ChatFrameConstants.MaxCharacterNameBytes,
			gsItemLevel = ITEM_LEVEL,
			gsItemLevelAlt = ITEM_LEVEL_ALT,
			gsItemMinLevel = ITEM_MIN_LEVEL,
			gsItemPetKnown = ITEM_PET_KNOWN,
			gsTooltipUnitLevel = TOOLTIP_UNIT_LEVEL,
			gsLevelGained = LEVEL_GAINED,
			gsMouseLabel = MOUSE_LABEL,
			gsUnknown = UNKNOWN,
			gsAvailable = AVAILABLE,
			uiColorsPos = (#uiColors >= 200),
			qualOverrideEpicHex = q4 and q4.GenerateHexColor and q4:GenerateHexColor() or "",
			wrapColorCode = C_ColorUtil.WrapTextInColorCode("hi", "ff112233"),
			hsvToRgbR = r, hsvToRgbG = g, hsvToRgbB = b,
			rgbToHsvH = h, rgbToHsvS = s, rgbToHsvV = v,
		}
	end)

	-- 1c. Real Blizzard SharedXML / FrameXML libraries
	out.shared = safe(function()
		local root = CreateFrame("Frame", nil, UIParent)
		root:Hide()
		local col = CreateColor(1, 0.5, 0, 1)
		local v2 = CreateVector2D(3, 4)
		local v3 = CreateVector3D(1, 2, 2)
		local pool = CreateFramePool("Frame", root)
		local pf, isNew = pool:Acquire()
		local active1 = pool:GetNumActive()
		pool:Release(pf)
		local active0 = pool:GetNumActive()
		local anc = CreateAnchor("TOPLEFT", root, "BOTTOMRIGHT", 5, -10)
		local ap, _, arp, ax, ay = anc:Get()
		local evtHit = nil
		local evtOwner = {}
		EventRegistry:RegisterCallback("WC_PROBE_EVT", function(_, val) evtHit = val end, evtOwner)
		EventRegistry:TriggerEvent("WC_PROBE_EVT", "fired")
		EventRegistry:UnregisterCallback("WC_PROBE_EVT", evtOwner)
		local iloc = ItemLocation:CreateFromBagAndSlot(0, 1)
		local ibag, islot = iloc:GetBagAndSlot()
		local shaman = C_ClassColor.GetClassColor("SHAMAN")
		return {
			colorHex = col:GenerateHexColor(),
			colorWrap = col:WrapTextInColorCode("X"),
			shamanClassHex = RAID_CLASS_COLORS.SHAMAN and RAID_CLASS_COLORS.SHAMAN.colorStr,
			shamanCC = shaman and shaman:GenerateHexColor(),
			warriorClassHex = RAID_CLASS_COLORS.WARRIOR and RAID_CLASS_COLORS.WARRIOR.colorStr,
			epicQualHex = ITEM_QUALITY_COLORS[4] and ITEM_QUALITY_COLORS[4].hex,
			normalFontRgb = NORMAL_FONT_COLOR and NORMAL_FONT_COLOR.GetRGB ~= nil,
			powerManaB = PowerBarColor and PowerBarColor.MANA and PowerBarColor.MANA.b,
			powerRageR = PowerBarColor and PowerBarColor.RAGE and PowerBarColor.RAGE.r,
			vec2Len = v2:GetLength(),
			vec3Len = v3:GetLength(),
			clampVal = Clamp(25, 0, 10),
			lerpVal = Lerp(0, 100, 0.5),
			roundVal = Round(3.6),
			poolNew = isNew,
			poolAct1 = active1,
			poolAct0 = active0,
			ancPt = ap, ancRelPt = arp, ancX = ax, ancY = ay,
			evtRegHit = evtHit,
			ilocIsBag = iloc:IsBagAndSlot(),
			ilocBag = ibag, ilocSlot = islot,
			hasSoundkitOpen = type(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPEN) == "number",
			hasAnchorUtil = type(AnchorUtil) == "table",
			hasFrameUtil = type(FrameUtil) == "table",
			hasEventUtil = type(EventUtil) == "table",
			hasPixelUtil = type(PixelUtil) == "table",
			hasAuraUtil = type(AuraUtil) == "table",
			hasChatFrameUtil = type(ChatFrameUtil) == "table",
			hasMapUtil = type(MapUtil) == "table",
			hasSecFormatter = type(SecondsFormatter) == "table",
			hasCvarRegistry = type(CVarCallbackRegistry) == "table",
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
		local attrLog = {}
		f:SetScript("OnAttributeChanged", function(_, k, v) attrLog[#attrLog + 1] = tostring(k) .. "=" .. tostring(v) end)
		f:SetAttribute("foo", 42)
		f:SetAttributeNoHandler("bar", 99)
		return {
			order = log,
			hasOnShow = f:HasScript("OnShow"),
			hasBogus = f:HasScript("OnDoesNotExist_XYZ"),
			evtBefore = hasEvtBefore and true or false,
			evtAfter = hasEvtAfter and true or false,
			evtUnreg = hasEvtUnreg and true or false,
			evtClear = hasEvtClear and true or false,
			attrLog = attrLog,
			attrFoo = f:GetAttribute("foo"),
			attrBar = f:GetAttribute("bar"),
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
		eb:SetMultiLine(true)
		eb:SetNumeric(true)
		eb:SetMaxLetters(12)
		eb:SetText("123")
		local ebText = eb:GetText()
		local ebNum = eb:GetNumber()
		local ebHas = eb:HasText()
		local ebLen = eb:GetNumLetters()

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
		sl:SetObeyStepOnDrag(true)
		sl:SetOrientation("VERTICAL")
		sl:SetValue(40)
		local slMin, slMax = sl:GetMinMaxValues()

		-- StatusBar
		local sb = CreateFrame("StatusBar", nil, root)
		sb:SetMinMaxValues(0, 50)
		sb:SetValue(20)
		sb:SetReverseFill(true)
		sb:SetStatusBarColor(0.2, 0.4, 0.6, 0.8)
		local sbNoTexR = (sb:GetStatusBarColor())
		sb:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
		sb:SetStatusBarColor(0.2, 0.4, 0.6, 0.8)
		local sbMin, sbMax = sb:GetMinMaxValues()
		local sbr, sbg, sbb = sb:GetStatusBarColor()

		-- Texture & Line & MaskTexture
		local tx = root:CreateTexture(nil, "ARTWORK", nil, 2)
		local layer, sub = tx:GetDrawLayer()
		tx:SetTexCoord(0.1, 0.9, 0.2, 0.8)
		local tc = tx.GetTexCoord and pack(tx:GetTexCoord()) or { n = -1 }
		tx:SetBlendMode("ADD")
		tx:SetDesaturation(0.5)
		tx:SetHorizTile(true)
		local mask = root:CreateMaskTexture()
		tx:AddMaskTexture(mask)
		local nMasks1 = tx:GetNumMaskTextures()
		tx:RemoveMaskTexture(mask)
		local nMasks0 = tx:GetNumMaskTextures()
		local ln = root:CreateLine(nil, "OVERLAY")
		ln:SetThickness(3)

		-- FontString & Font
		local fs = root:CreateFontString(nil, "OVERLAY")
		fs:SetFont("Fonts\\FRIZQT__.TTF", 14, "OUTLINE")
		fs:SetJustifyH("LEFT")
		fs:SetSpacing(2)
		fs:SetShadowOffset(1, -1)
		fs:SetText("")
		local wEmpty = fs:GetStringWidth()
		fs:SetText("Hello World")
		local wHello = fs:GetStringWidth()
		local _, fsH, fsFl = fs:GetFont()
		local shX, shY = fs:GetShadowOffset()

		-- AnimationGroup + Alpha/Translation/Scale/Rotation
		local ag = root:CreateAnimationGroup()
		ag:SetLooping("REPEAT")
		ag:SetToFinalAlpha(true)
		local aAlpha = ag:CreateAnimation("Alpha")
		aAlpha:SetFromAlpha(0)
		aAlpha:SetToAlpha(1)
		aAlpha:SetDuration(0.5)
		aAlpha:SetOrder(1)
		local aTrans = ag:CreateAnimation("Translation")
		aTrans:SetOffset(10, -20)
		local txOff, tyOff = aTrans:GetOffset()
		local aRot = ag:CreateAnimation("Rotation")
		aRot:SetDegrees(90)

		-- Cooldown
		local cd = CreateFrame("Cooldown", nil, root)
		cd:SetReverse(true)
		cd:SetDrawEdge(true)
		cd:SetHideCountdownNumbers(true)

		-- ScrollingMessageFrame
		local smf = CreateFrame("ScrollingMessageFrame", nil, root)
		smf:SetSize(200, 100)
		smf:SetMaxLines(50)
		smf:SetFading(false)
		smf:SetInsertMode("BOTTOM")
		smf:AddMessage("Line 1", 1, 0, 0)
		smf:AddMessage("Line 2", 0, 1, 0)
		local smfN = smf:GetNumMessages()
		local smf1 = smf:GetMessageInfo(1)
		smf:ScrollUp()
		local smfAtBotUp = smf:AtBottom()
		smf:ScrollToBottom()
		local smfAtBotDown = smf:AtBottom()
		smf:Clear()
		local smfAfterClr = smf:GetNumMessages()

		-- ColorSelect
		local cs = CreateFrame("ColorSelect", nil, root)
		cs:SetColorRGB(0.25, 0.5, 0.75)
		local csr, csg, csb = cs:GetColorRGB()

		-- ModelScene
		local ms = CreateFrame("ModelScene", nil, root)
		local act = ms:CreateActor()
		local msActors = ms:GetNumActors()
		ms:SetFogNear(12)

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
			ebHas = ebHas,
			ebLen = ebLen,
			ebMulti = eb:IsMultiLine(),
			ebNumeric = eb:IsNumeric(),
			ebMaxL = eb:GetMaxLetters(),
			sfChildMatch = (sf:GetScrollChild() == sc),
			sfScroll = sf:GetVerticalScroll(),
			slMin = slMin, slMax = slMax, slVal = sl:GetValue(), slStep = sl.GetValueStep and sl:GetValueStep() or "MISSING_FN",
			slObey = sl:GetObeyStepOnDrag(),
			slOrient = sl:GetOrientation(),
			sbMin = sbMin, sbMax = sbMax, sbVal = sb:GetValue(),
			sbRev = sb:GetReverseFill(),
			sbNoTexR = sbNoTexR,
			sbR = sbr, sbG = sbg, sbB = sbb,
			txLayer = layer, txSub = sub, txCoordArity = tc.n,
			txBlend = tx:GetBlendMode(),
			txDesat = tx:GetDesaturation(),
			txHTile = tx:GetHorizTile(),
			txMasks1 = nMasks1, txMasks0 = nMasks0,
			lnThick = ln:GetThickness(),
			fsEmptyZero = (wEmpty == 0),
			fsHelloPos = (wHello > 0),
			fsHeight = fsH, fsFlags = fsFl,
			fsJustifyH = fs:GetJustifyH(),
			fsSpacing = fs:GetSpacing(),
			fsShX = shX, fsShY = shY,
			agLoop = ag:GetLooping(),
			agFinal = ag:IsSetToFinalAlpha(),
			aAlphaTo = aAlpha:GetToAlpha(),
			aAlphaDur = aAlpha:GetDuration(),
			aTransX = txOff, aTransY = tyOff,
			aRotDeg = aRot:GetDegrees(),
			cdRev = cd:GetReverse(),
			cdEdge = cd:GetDrawEdge(),
			cdHideNum = cd:GetHideCountdownNumbers(),
			smfMaxL = smf:GetMaxLines(),
			smfFading = smf:GetFading(),
			smfN = smfN,
			smf1 = smf1,
			smfAtBotUp = smfAtBotUp,
			smfAtBotDown = smfAtBotDown,
			smfAfterClr = smfAfterClr,
			csR = csr, csG = csg, csB = csb,
			msActors = msActors,
			msFogNear = ms:GetFogNear(),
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
		local gh, gm = GetGameTime()
		local hp = UnitHealthPercent and UnitHealthPercent("player") or -1
		local ik = C_AuctionHouse.MakeItemKey(6948, 0, 0, 0)
		local cal = C_DateAndTime.GetCurrentCalendarTime()
		local c7, c7f, c7id = GetClassInfo(7)
		return {
			cvarMissingNil = (cvarMissing == nil),
			cvarBoolMissingType = type(cvarBoolMissing),
			cvarBoolMissingVal = cvarBoolMissing,
			addonLoadedSig = addonLoaded,
			itemZeroSig = itemZero,
			hearthInstantSig = hearthInstant,
			itemClass0 = C_Item.GetItemClassInfo(0),
			itemClass2 = C_Item.GetItemClassInfo(2),
			itemClass4 = C_Item.GetItemClassInfo(4),
			itemClass7 = C_Item.GetItemClassInfo(7),
			itemSubArmorCloth = C_Item.GetItemSubClassInfo(4, 1),
			itemSubArmorPlate = C_Item.GetItemSubClassInfo(4, 4),
			bag0SlotsPos = (type(bag0Slots) == "number" and bag0Slots >= 16),
			bagOobNil = (bagOob == nil),
			bag0Name = C_Container.GetBagName(0),
			bag1InvID = C_Container.ContainerIDToInventoryID(1),
			ahKeyItemID = ik and ik.itemID,
			ahCopper = C_AuctionHouse.SupportsCopperValues(),
			mapOrgrimmar = C_Map.GetMapInfo(1454) and C_Map.GetMapInfo(1454).name,
			questMaxAccept = C_QuestLog.GetMaxNumQuestsCanAccept(),
			questWatchesType = type(C_QuestLog.GetNumQuestWatches()),
			chatReserved = C_ChatInfo.GetNumReservedChatWindows(),
			uiParentMatch = (C_UI.GetUIParent() == UIParent),
			worldFrameMatch = (C_UI.GetWorldFrame() == WorldFrame),
			unitClassSig = unitClass,
			unitHpPctType = type(hp),
			gameTimeTypes = { type(gh), type(gm) },
			calYearType = type(cal and cal.year),
			expansionLvl = GetExpansionLevel(),
			maxPlayerLvl = GetMaxPlayerLevel(),
			numClasses = GetNumClasses(),
			shamanClassInfo = { c7, c7f, c7id },
			xmlMissingNil = (C_XMLUtil.GetTemplateInfo("__WC_NONEXISTENT_TMPL__") == nil),
			combatType = type(combat),
			uiParentScalePos = (UIParent:GetEffectiveScale() > 0),
			screenPos = (GetScreenWidth() > 0 and GetScreenHeight() > 0),
		}
	end)

	return encode(out)
end
return runProbe()
