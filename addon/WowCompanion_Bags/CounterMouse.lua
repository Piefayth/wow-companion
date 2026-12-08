-- The Counter has two kinds of clicks: inspecting an object and accepting its
-- displayed terms. Only the latter arms a transaction, on its own named button.
local X, S, playerPress = WC.AuctionBuying, WC.Style, WC.Press

-- Only the secure button's macro consumes a validated release; OnClick never
-- submits a transaction. A release is consumed once and expires at PostClick.
local armed
function WCCounterConfirm()
	local b = armed
	if b and b:IsVisible() and b:Valid() and b.accept == b.marker.token then
		armed, b.accept = nil, nil
		local a = b.marker.action
		playerPress(a.label, a.run)
	end
end

-- The secure click target is clipped without protecting the layout frame.
local function commandSurface(t, marker, scroll)
	if InCombatLockdown() then return end
	local surface = marker.surface
	if not surface then
		local clip = CreateFrame("Frame",nil,UIParent)
		clip:SetClipsChildren(true)
		clip:EnableMouse(false)
		local b = CreateFrame("Button",nil,clip,"SecureActionButtonTemplate,SecureHandlerStateTemplate")
		S.ButtonLook(b)
		WC.MarkIgnored(b)
		b:RegisterForClicks("LeftButtonUp"); b:SetAttribute("type1","macro"); b:SetAttribute("useOnKeyDown",false)
		b:SetAttribute("_onstate-fight", [[if newstate == "combat" then self:SetAttribute("macrotext1",nil); self:Hide() end]])
		RegisterStateDriver(b,"fight","[combat] combat; free")
		b:Hide()
		marker.surface, surface = b, b
		b.marker,b.scroll=marker,scroll
		if scroll:GetScript("OnMouseWheel") then
			b:EnableMouseWheel(true)
			b:SetScript("OnMouseWheel",function(_,d) scroll:GetScript("OnMouseWheel")(scroll,d) end)
		end
		function b:Disarm()
			self.down,self.downAt,self.accept=nil,nil,nil
			if armed==self then armed=nil end
		end
		local function disarm() b:Disarm() end
		local function valid()
			local m = b.marker
			return m and m:IsVisible() and m.action and m.token and not m.action.disabled and m.page == t:Top() and WC.Mouse() and not InCombatLockdown()
		end
		b.Valid=valid
		b:HookScript("OnMouseDown",function(_,btn)
			b.down=btn=="LeftButton" and valid() and b.marker.token or nil
			b.downAt=b.down and GetTime() or nil
		end)
		b:HookScript("OnLeave",disarm); b:HookScript("OnHide",disarm)
		b:SetScript("PreClick",function(self,btn)
			self:Position()
			local down,at=self.down,self.downAt
			disarm()
			if InCombatLockdown() then return end
			self:SetAttribute("macrotext1",nil)
			if btn=="LeftButton" and down and self:IsVisible() and valid() and self.marker.token==down then
				local action=self.marker.action
				if action.hold and action.hold > 0 and (not at or GetTime() - at < action.hold) then return end
				if action.errandMacro then
					local press=action.errandMacro()
					if press and press.macro then
						if press.before then press.before() end
						self:SetAttribute("macrotext1",press.macro)
					end
				elseif action.run then
					armed,self.accept=self,down
					self:SetAttribute("macrotext1","/run WCCounterConfirm()")
				end
			end
		end)
		b:SetScript("PostClick",function(self)
			disarm()
			if not InCombatLockdown() then self:SetAttribute("macrotext1",nil) end
			t:Later()
		end)
		function b:Position()
			if InCombatLockdown() then return end
			if not valid() then self:Hide();return end
			local m,s=self.marker,self.scroll
			local x,y,w,h=s:GetRect()
			local l,v,bw,bh=m:GetRect()
			if not x or not l or v+bh<=y or v>=y+h then self:Hide();return end
			local k=s:GetEffectiveScale()/UIParent:GetEffectiveScale()
			local frameLevel=m:GetFrameLevel()+4
			local layer=s:GetFrameStrata()
			if x~=self.x or y~=self.y or w~=self.viewWidth or h~=self.viewHeight or l~=self.l or v~=self.v or bw~=self.bw or bh~=self.bh or k~=self.k or frameLevel~=self.z or layer~=self.layer then
				disarm()
				self.x,self.y,self.viewWidth,self.viewHeight,self.l,self.v,self.bw,self.bh,self.k,self.z,self.layer=x,y,w,h,l,v,bw,bh,k,frameLevel,layer
				clip:SetScale(k);clip:SetFrameStrata(layer);clip:SetFrameLevel(frameLevel)
				clip:ClearAllPoints();clip:SetPoint("BOTTOMLEFT",UIParent,"BOTTOMLEFT",x,y);clip:SetSize(w,h)
				self:ClearAllPoints();self:SetPoint("BOTTOMLEFT",clip,"BOTTOMLEFT",l-x,v-y);self:SetSize(bw,bh)
			end
			self:Show()
		end
		marker:HookScript("OnHide",function()
			b:Disarm()
			if not InCombatLockdown() then b:Hide() end
		end)
		marker:HookScript("OnUpdate",function() b:Position() end)
	end
	local label = marker.action.label
	if surface:GetText()~=label then surface:SetLabel(label); surface.bw=nil end
	surface:Position()
end

function X.MouseControls(p, t)
	t.list.clickContext = function() return t.nav:Top() end
	local function command(parent, clip)
		local b = S.Button(parent)
		WC.MarkIgnored(b)
		b.clip = clip or b
		return b
	end
	local function set(b, a, key)
		if (b.page ~= t:Top() or b.ownerKey ~= key or b.token ~= a.token or (b.action and b.action.label ~= a.label)) and b.surface then b.surface:Disarm() end
		b.page, b.ownerKey, b.token, b.action = t:Top(), key, a.token, a
		b:SetLabel(a.label)
		b:SetEnabled(not a.disabled and not InCombatLockdown())
		b:Show()
	end
	local head = command(t.head)
	head:SetPoint("RIGHT", t.head, "RIGHT", -S.HEAD_END, 0)
	head:Hide()
	local beside, blocked
	function t:MouseDetailAction(a,key)
		beside = beside or command(self.body)
		set(beside,a,key)
		local width=math.max(1,self.detailWidth-20)
		blocked = blocked or S.Font(beside,S.FONT.caption)
		blocked:SetWidth(width); blocked:SetJustifyH("LEFT"); blocked:SetWordWrap(true)
		blocked:ClearAllPoints(); blocked:SetPoint("BOTTOMLEFT",beside,"TOPLEFT",0,3)
		blocked:SetText(type(a.disabled)=="string" and a.disabled or "")
		local note=blocked:GetText()~="" and blocked:GetStringHeight()+4 or 0
		local height=beside:GetHeight()+12+note
		self.detail:SetPoint("BOTTOMRIGHT",self.body,"BOTTOMRIGHT",0,height)
		beside:ClearAllPoints()
		beside:SetPoint("BOTTOMLEFT",self.body,"BOTTOMRIGHT",8-self.detailWidth,6)
		beside:SetWidth(math.min(beside:GetWidth(),width))
		commandSurface(self,beside,beside.clip)
		self.detailAction, self.detailReserve = beside, height
	end
	p.mouseRows = {
		active = function(r) return not not (r.mouseOpen or r.mouseMenu or r.go or r.money or r.number or r.slots) end,
		open = function(r)
			if t:Top().mouseInspect then t.nav:Top().inspected = r.key end
			if r.mouseOpen then r.mouseOpen(r, t)
			elseif r.go then return t:Push(r.go) end
			t:Draw()
		end,
		menu = function(r, owner)
			if r.mouseMenu then r.mouseMenu(r, t, owner) end
		end,
		header = function()
			local place = t:Top()
			local a = WC.Mouse() and place.mouseHeader and place.mouseHeader(t)
			if not a then head:Hide(); return 0 end
			set(head, a, place)
			if type(a.disabled) == "string" and a.disabled ~= "" then head:SetLabel(a.disabled) end
			commandSurface(t,head,head.clip)
			return head:GetWidth() + 12
		end,
	}

	local host, scroll, content, bar, dock, shelf, rail, oldKey, oldPlace
	local pool, buttons = {}, {}
	local function viewport(parent)
		local scroll = WC.ChildFrame("ScrollFrame",parent,true)
		local content = WC.ChildFrame("Frame",scroll,true)
		content:SetSize(1,1)
		scroll:SetScrollChild(content)
		local bar=WC.ChildFrame("Frame",scroll,true)
		bar:SetPoint("TOPRIGHT"); bar:SetPoint("BOTTOMRIGHT"); bar:SetWidth(WC.ScrollBar.ROOM)
		WC.MarkIgnored((WC.ScrollBar.Build(bar,scroll,0,scroll:GetFrameLevel()+2)))
		scroll:EnableMouseWheel(true)
		scroll:SetScript("OnMouseWheel", function(self, d)
			self:SetVerticalScroll(math.max(0, math.min(self:GetVerticalScrollRange(), self:GetVerticalScroll()-d*36)))
		end)
		return scroll, content, bar
	end
	local function coinField()
		local f=S.MoneyField(content)
		for i,c in ipairs(f.cells) do
			local index=i
			local b=WC.ChildFrame("EditBox",UIParent,true)
			c.edit=b
			b:SetFontObject(_G[S.FONT.row]); b:SetJustifyH("RIGHT"); b:SetAutoFocus(false)
			b:SetPoint("LEFT",c,"LEFT",4,0); b:SetPoint("RIGHT",c.icon,"LEFT",-4,0); b:SetHeight(24)
			b:SetScript("OnTextChanged",function(self,user)
				if user and f.change then f.change(index,self:GetText()); t:Later() end
			end)
			b:SetScript("OnEditFocusGained",function(self) self:HighlightText() end)
			b:SetScript("OnEnterPressed",function(self) self:ClearFocus() end)
			b:SetScript("OnEscapePressed",function(self) self:ClearFocus() end)
			b:SetScript("OnHide",function(self) self:ClearFocus() end)
			b:SetScript("OnEnter",function() c:SetStepped(false,false,true) end)
			b:SetScript("OnLeave",function() c:SetStepped(false,false,false) end)
			b:SetScript("OnUpdate",function(self) if not c:IsVisible() then self:Hide() end end)
			c:HookScript("OnHide",function() b:Hide() end)
			b:Hide()
			c.n:Hide()
			WC.MarkIgnored(b)
		end
		f.onCell=function(i)
			local b=f.cells[i].edit
			if b:IsShown() then b:SetFocus() end
		end
		return f
	end
	-- Build detail viewports and scrollbars during tab build (never lazily after window build).
	host=WC.ChildFrame("Frame",t.detail,true)
	host:SetAllPoints()
	scroll,content,bar=viewport(host)
	dock,shelf,rail=viewport(host)
	dock:SetPoint("BOTTOMLEFT"); dock:SetPoint("BOTTOMRIGHT")
	host:HookScript("OnHide",function()
		for _,cell in ipairs(pool) do
			if cell.coins then
				for _,c in ipairs(cell.coins.cells) do c.edit:Hide() end
			end
		end
	end)
	host:Hide()
	t.mouseDetailsScroll=host
	-- Actions have their own bottom-anchored viewport. Text reflow and a late
	-- chart resize only the reading area, never an existing command's position.
	function t:MouseDetails(entries, key, drawChart)

		host:Show()
		local changed = oldKey ~= key or oldPlace ~= self:Top()
		oldKey, oldPlace = key, self:Top()
		local full=math.max(1,self.detailWidth-12)
		local count,y=0,4
		for _,a in ipairs(entries) do
			if a.label then
				count=count+1
				local b=buttons[count] or command(shelf,dock)
				buttons[count]=b
				b:ClearAllPoints(); b:SetPoint("TOPLEFT",8,-y)
				set(b,a,key); y=y+b:GetHeight()+8
				if a.context then
					local f=b.context or S.Font(shelf,S.FONT.caption)
					b.context=f
					f:ClearAllPoints(); f:SetPoint("LEFT",b,"RIGHT",6,0); f:SetJustifyH("LEFT"); f:SetWordWrap(false)
					f:SetHeight(20); f:SetText(a.context); f:Show()
				elseif b.context then b.context:Hide() end
			end
		end
		for i=count+1,#buttons do
			buttons[i]:Hide()
			if buttons[i].context then buttons[i].context:Hide() end
		end
		local high=count>0 and math.min(y,math.max(1,math.floor(self.detail:GetHeight()/2))) or 0
		local width=math.max(1,full-(y>high and WC.ScrollBar.ROOM or 0)-16)
		for i=1,count do
			local b=buttons[i]; b:SetWidth(math.min(width,b:GetWidth()))
			if b.context then
				local space=width-b:GetWidth()-6
				b.context:SetWidth(math.max(1,space))
				b.context:SetShown(b.action.context and space>0 or false)
			end
		end
		dock:SetHeight(math.max(1,high)); dock:SetShown(count>0); rail:SetShown(y>high and high>=64)
		shelf:SetSize(full,y)
		dock:SetVerticalScroll(changed and 0 or math.min(dock:GetVerticalScroll(),math.max(0,y-high)))
		for i=1,count do commandSurface(self,buttons[i],dock) end
		self.itemLines = nil
		self:ShowChart(false)
		self:Lines({})
		local chartHeight = 0
		local reading=self.detail:GetHeight()-high
		if drawChart and reading >= 230 then
			drawChart()
			if self.chart:IsShown() then
				chartHeight = math.min(130, math.floor(reading/3))
				self.chart:SetHeight(chartHeight)
				chartHeight = chartHeight+8
			end
		end
		scroll:ClearAllPoints()
		scroll:SetPoint("TOPLEFT",self.detail,"TOPLEFT",0,-chartHeight)
		scroll:SetPoint("BOTTOMRIGHT",self.detail,"BOTTOMRIGHT",0,high)
		self.mouseDetailsDrawn = true
		scroll:Show()
		local function layout(width)
			local y = 4
			for i=1, math.max(#pool,#entries) do
				local a = entries[i]
				local cell = pool[i] or {}
				pool[i] = cell
				local caption = a and (a.text or a.field or a.disabled)
				if caption and type(caption) == "string" then
					local f = cell.words or S.Font(content,S.FONT.row)
					cell.words = f
					f:SetJustifyH("LEFT"); f:SetWordWrap(true)
					f:ClearAllPoints(); f:SetPoint("TOPLEFT", 2, -y); f:SetWidth(width-2); f:SetText(caption); f:Show()
					y = y + f:GetStringHeight() + 8
				elseif cell.words then cell.words:Hide() end
				if a and a.coins then
					local f=cell.coins or coinField()
					cell.coins,f.change=f,a.change
					local scale=math.min(1, width/f:GetWidth())
					f:SetScale(scale); f:ClearAllPoints(); f:SetPoint("TOPLEFT",0,-y/scale); f:Show()
					local eff = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
					local strata, lvl = scroll:GetFrameStrata(), f:GetFrameLevel() + 4
					for j,c in ipairs(f.cells) do
						local b = c.edit
						b:SetScale(eff); b:SetFrameStrata(strata); b:SetFrameLevel(lvl); b:Show()
						if changed then b:ClearFocus() end
						local value=tostring(a.coins[j])
						if b:GetText()~=value then b:SetText(value) end
					end
					y = y + 36
				elseif cell.coins then
					cell.coins:Hide()
					for _,c in ipairs(cell.coins.cells) do c.edit:Hide() end
				end
			end
			content:SetSize(width, math.max(1,y))
			return y
		end
		local y=layout(full)
		local over=y>scroll:GetHeight()
		bar:SetShown(over)
		if over then y=layout(math.max(1,full-WC.ScrollBar.ROOM)) end
		scroll:SetVerticalScroll(changed and 0 or math.min(scroll:GetVerticalScroll(),math.max(0,y-scroll:GetHeight())))
	end
end

function X.ErrandDetails(t,e,key)
	local E = WC.Errands
	local function current(read)
		if E.Get(e.id)~=e or e.doneAt then return false, "Errand no longer open" end
		local can, why, press, terms = E.CanPress(e, read)
		if can and not press then press, terms = E.PressOf(e, read) end
		return can, why, press, terms
	end
	local can, why, press, terms = current(true)
	local rows={{text=e.text or "Errand"}}
	local p=E.Progress(e)
	if p then rows[#rows+1]={text=("%d of %d %s"):format(p.got,p.of,p.kind)} end
	for _,v in ipairs({e.note or "",terms or "",E.FailedWords(e) or ""}) do if v~="" then rows[#rows+1]={text=v} end end
	if press then
		local function exact()
			local ok, _, now = current()
			if ok and now and (not now.ready or now.ready()) and now.words==press.words
				and now.expect==press.expect and now.macro==press.macro then return now end
		end
		local token=table.concat({e.id,press.words,press.expect or "",press.macro or ""},"|")
		rows[#rows+1]={label=press.words,token=token,hold=press.hold,
			disabled=not can and (why or "Unavailable") or press.ready and not press.ready() and "Waiting for the auction house",
			errandMacro=press.macro and exact or nil,run=function()
				local now=exact()
				if now and not now.macro and now.fn then now.fn() end
			end}
	elseif why then rows[#rows+1]={text=why} end
	t:MouseDetails(rows,key)
end
