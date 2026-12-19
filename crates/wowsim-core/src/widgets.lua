local M, secureHandlers = ...
local attach,dispatch
local new = NewWidget
NewWidget = nil
local scripts, hooks, listeners, order, serial = {}, {}, {}, {[UIParent]=0}, 0
local function subscribe(f,key)
    local list = listeners[key]
    if not list then list = {} listeners[key] = list end
    if list[f] then return end
    local i = #list+1
    while i > 1 and order[list[i-1]] > order[f] do i=i-1 end
    -- Inserting before a running listener must not shift its dispatch index.
    if i <= #list then
        local copy = {}
        for k,v in pairs(list) do copy[k]=v end
        list=copy
        listeners[key]=list
    end
    table.insert(list,i,f)
    list[f]=true
end
local function trigger(f,key,...)
    local fn = scripts[f] and scripts[f][key]
    dispatch(f,key,fn,...)
    local list = hooks[f] and hooks[f][key]
    if list then for i=1,#list do list[i](f,...) end end
end
local sizes = {}
local function watch(f,k,fn)
    if not fn then return end
    if k=="OnMouseDown" or k=="OnMouseUp" or k=="OnEnter" then f:EnableMouse(true) end
    if k=="OnUpdate" then subscribe(f,k) end
    if k=="OnSizeChanged" and not sizes[f] then
        subscribe(f,k)
        sizes[f]={}
    end
end
function M:SetScript(k,fn)
    scripts[self]=scripts[self] or {}
    scripts[self][k]=fn
    watch(self,k,fn)
end
function M:GetScript(k) return scripts[self] and scripts[self][k] end
function M:HookScript(k,fn)
    hooks[self]=hooks[self] or {}
    local h=hooks[self]
    h[k]=h[k] or {}
    table.insert(h[k],fn)
    watch(self,k,fn)
end
local events={}
function M:RegisterEvent(k)
    events[self]=events[self] or {}
    events[self][k]=true
    subscribe(self,k)
end
M.RegisterUnitEvent=M.RegisterEvent
function M:UnregisterEvent(k) if events[self] then events[self][k]=nil end end
function M:UnregisterAllEvents() events[self]=nil end
function M:IsEventRegistered(k) return not not (events[self] and events[self][k]) end
local function event(k,...)
    local list=listeners[k]
    if not list then return end
    for i=1,#list do
        local f=list[i]
        if events[f] and events[f][k] then trigger(f,"OnEvent",k,...) end
    end
end
local timers,elapsed={},0
function GetTime() return elapsed end
local function resetTime()
    for _,task in ipairs(timers) do task.due=task.due-elapsed end
    elapsed=0
end
C_Timer={}
local function timer(delay,fn,n)
    local task={due=GetTime()+delay,delay=delay,fn=fn,n=n}
    function task:Cancel() self.cancelled=true end
    function task:IsCancelled() return self.cancelled or false end
    timers[#timers+1]=task
    return task
end
function C_Timer.After(delay,fn) timer(delay,function() fn() end,1) end
function C_Timer.NewTimer(delay,fn) return timer(delay,fn,1) end
C_Timer.NewTicker=timer
local function resize(f)
    local s=sizes[f]
    if s and not s.busy then
        local w,h=f:GetSize()
        if s[1]~=w or s[2]~=h then
            s[1],s[2]=w,h
            s.busy=true
            trigger(f,"OnSizeChanged",w,h)
            s.busy=nil
        end
    end
end
local function tick(dt)
    elapsed=elapsed+dt
    local list=listeners.OnUpdate or {}
    for i=1,#list do
        local f=list[i]
        if f:IsVisible() then trigger(f,"OnUpdate",dt) end
    end
    local pending,now=timers,GetTime()
    timers={}
    for _,t in ipairs(pending) do
        if not t.cancelled and t.due<=now then
            t.fn(t)
            if t.n then t.n=t.n-1 end
            t.due=now+t.delay
        end
        if not t.cancelled and t.n~=0 then timers[#timers+1]=t end
    end
    for _,f in ipairs(listeners.OnSizeChanged or {}) do resize(f) end
end

local function take(k) local fn=M[k] M[k]=nil return fn end
local setSize,setWidth,setHeight=take("SetSizeRaw"),take("SetWidthRaw"),take("SetHeightRaw")
function M:SetSize(w,h) setSize(self,w,h) resize(self) end
function M:SetWidth(w) setWidth(self,w) resize(self) end
function M:SetHeight(h) setHeight(self,h) resize(self) end
function M:GetSize() local _,_,w,h=self:GetRect() return w,h end
function M:GetWidth() local _,_,w=self:GetRect() return w end
function M:GetHeight() local _,_,_,h=self:GetRect() return h end
function M:GetLeft() return (self:GetRect()) end
function M:GetBottom() local _,b=self:GetRect() return b end
function M:GetTop() local _,b,_,h=self:GetRect() return b+h end
function M:GetRight() local l,_,w=self:GetRect() return l+w end
function M:GetCenter() local l,b,w,h=self:GetRect() return l+w/2,b+h/2 end
local function resolve(f) if type(f)=="string" then return _G[f] end return f end
local point,all=take("PointRaw"),take("AllRaw")
function M:SetPoint(p,f,r,x,y)
    if type(f)=="number" then f,r,x,y=nil,nil,f,r
    elseif type(r)=="number" then r,x,y=nil,r,x end
    point(self,p,resolve(f) or self:GetParent(),r or p,x or 0,y or 0)
end
function M:SetAllPoints(f) all(self,resolve(f) or self:GetParent()) end
function M:GetChildren() return self:Children(false) end
function M:GetRegions() return self:Children(true) end
function M:GetNumChildren() return select("#",self:GetChildren()) end
local show=take("ShowRaw")
local function visibility(f,on)
    trigger(f,on and "OnShow" or "OnHide")
    for _,child in ipairs({f:GetChildren()}) do if child:IsShown() then visibility(child,on) end end
end
function M:SetShown(on)
    local was=self:IsVisible()
    if show(self,not not on) and was~=self:IsVisible() then visibility(self,not was) end
end
local reparent=take("SetParent")
function M:SetParent(f)
    local before=self:IsVisible()
    reparent(self,resolve(f))
    if before~=self:IsVisible() then visibility(self,not before) end
end
function M:Show() self:SetShown(true) end
function M:Hide() self:SetShown(false) end
for _,axis in ipairs({"Horizontal","Vertical"}) do
    local key=axis.."Scroll"
    local set,get=M["Set"..key],M["Get"..key]
    M["Set"..key]=function(self,v)
        if get(self)~=v then set(self,v) trigger(self,"On"..key,v) end
    end
end
function M:GetHorizontalScrollRange() local c=self:GetScrollChild() return c and math.max(0,c:GetWidth()-self:GetWidth()) or 0 end
function M:GetVerticalScrollRange() local c=self:GetScrollChild() return c and math.max(0,c:GetHeight()-self:GetHeight()) or 0 end
local texture=take("TextureRaw")
local function wrap(mode)
    if type(mode)=="boolean" then return mode and "REPEAT" or "CLAMP" end
    return mode
end
function M:SetTexture(v,x,y) self._atlas=nil return texture(self,v,false,wrap(x),wrap(y)) end
function M:GetTextureFileID() return tonumber(self:GetTexture()) end
function M:SetAtlas(v,useSize) self._atlas=v texture(self,v,true,useSize) end
function M:GetAtlas() return self._atlas end
function M:SetGradient(dir,a,b) self:GradientRaw(dir=="VERTICAL",{a:GetRGBA()},{b:GetRGBA()}) end
for k,last in pairs({SetStartPoint=false,SetEndPoint=true}) do
    M[k]=function(self,p,f,x,y)
        if type(f)=="number" then f,x,y=nil,f,x end
        self:LineRaw(last,p,f or self:GetParent(),x or 0,y or 0)
    end
end
function M:LockHighlight() self:HighlightRaw(true) end
function M:UnlockHighlight() self:HighlightRaw(false) end
local setValue=take("SetValue")
function M:SetValue(v)
    if self:GetValue()~=v then
        setValue(self,v)
        trigger(self,"OnValueChanged",v,false)
    end
end
function M:SetStatusBarTexture(v,layer)
    local t=v
    if type(v)~="userdata" then
        t=self:GetStatusBarTexture() or self:CreateTexture(nil,layer)
        t:SetTexture(v)
    end
    self:FillRaw(t)
end
-- The bar's colour is its fill's: before a fill exists the client keeps none and reads white.
function M:SetStatusBarColor(...)
    local texture=self:GetStatusBarTexture()
    if texture then texture:SetVertexColor(...) end
end
function M:GetStatusBarColor()
    local texture=self:GetStatusBarTexture()
    if texture then return texture:GetVertexColor() end
    return 1,1,1,1
end
local setText=take("SetTextRaw")
M.GetText=take("GetTextRaw")
function M:SetText(v)
    v=tostring(v or "")
    if self:GetText()==v then return end
    setText(self,v)
    local k=self:GetObjectType()
    if k=="EditBox" then trigger(self,"OnTextChanged",false)
    elseif self:IsObjectType("Button") then
        if not self._label then
            self._label=self:CreateFontString(nil,"OVERLAY",self._normalFont or "GameFontNormal")
            self._label:SetPoint("CENTER")
        end
        self._label:SetText(v)
    end
end
function M:SetFormattedText(...) self:SetText(string.format(...)) end
function M:SetFontString(f) self._label=f end
function M:GetFontString() return self._label end
function M:SetNormalFontObject(f) self._normalFont=f if self._label then self._label:SetFontObject(f) end end
function M:SetFontObject(f)
    f=resolve(f)
    if not f then return end
    self:SetFont(f:GetFont())
    self:SetTextColor(f:GetTextColor())
    if f.shadow then self:SetShadowColor(unpack(f.shadow)) self:SetShadowOffset(unpack(f.offset)) end
end
M.CopyFontObject=M.SetFontObject
function M:GetStringWidth() return (self:Measure()) end
M.GetWrappedWidth=M.GetStringWidth
function M:GetStringHeight() return (select(2,self:Measure())) end
function M:GetUnboundedStringWidth() return (select(3,self:Measure())) end
function M:GetUnboundedStringWidthForText(v) return (select(3,self:Measure(v))) end
function M:GetNumLines() return (select(4,self:Measure())) end
function M:IsTruncated() return select(5,self:Measure()) end
function M:SetFocus()
    if self:HasFocus() then return end
    local prev=self:FocusRaw(true)
    if prev then trigger(prev,"OnEditFocusLost") end
    trigger(self,"OnEditFocusGained")
end
function M:ClearFocus() if self:HasFocus() then self:FocusRaw(false) trigger(self,"OnEditFocusLost") end end
function M:Insert(v)
    local text=self:GetText()
    local pos=self._CursorPosition or #text
    self:SetText(text:sub(1,pos)..v..text:sub(pos+1))
    self:SetCursorPosition(pos+#v)
end
function M:SetNumber(v) self:SetText(v) end
function M:GetNumber() return tonumber(self:GetText()) or 0 end
function M:IsObjectType(k)
    local kind=self:GetObjectType()
    return kind==k or k=="Button" and (kind=="CheckButton" or kind=="ItemButton") or
        k=="Frame" and kind~="Texture" and kind~="Line" and kind~="FontString"
end
function M:GetDebugName() return self:GetName() or tostring(self) end
function M:IsForbidden() return false end
function M:CanChangeProtectedState() return not self:IsProtected() or not InCombatLockdown() end
local attributes={}
function M:SetAttribute(k,v)
    attributes[self]=attributes[self] or {}
    attributes[self][k]=v
    trigger(self,"OnAttributeChanged",k,v)
end
function M:GetAttribute(k) if attributes[self] then return attributes[self][k] end end
function M:SetFrameRef(k,v) self:SetAttribute("ref-"..k,v) end
function M:GetFrameRef(k) return self:GetAttribute("ref-"..k) end
function M:SetEnabled(v)
    if self:IsEnabled()==not not v then return end
    self._disabled=not v
    trigger(self,v and "OnEnable" or "OnDisable")
end
function M:IsEnabled() return not self._disabled end
function M:Enable() self:SetEnabled(true) end
function M:Disable() self:SetEnabled(false) end
local protectedActions={macro=true,spell=true,item=true,action=true,target=true,focus=true,cancelaura=true}
local buttons={LeftButton="1",RightButton="2",MiddleButton="3"}
local function attribute(f,button,name)
    return f:GetAttribute(name..(buttons[button] or button)) or f:GetAttribute(name)
end
function M:Click(button,down)
    if not self:IsEnabled() then return end
    button=button or "LeftButton"
    trigger(self,"PreClick",button,down)
    local action=tostring(attribute(self,button,"type") or ""):lower()
    if self:IsProtected() and protectedActions[action] and not IsHardwareEvent() then
        error("ADDON_ACTION_FORBIDDEN: SecureActionButton:"..action)
    end
    local fires=not not down==(self:GetAttribute("useOnKeyDown")==true)
    if fires and action=="macro" then
        for line in (attribute(self,button,"macrotext") or ""):gmatch("[^\r\n]+") do
            local code=line:match("^/run%s+(.+)") or line:match("^/script%s+(.+)")
            if code then assert(loadstring(code))() end
        end
    elseif fires and action=="click" then
        local target=attribute(self,button,"clickbutton")
        if target then target:Click(button,false) end
    end
    trigger(self,"OnClick",button,down)
    trigger(self,"PostClick",button,down)
end
local drivers={}
local protect=take("Protect")
local setAttribute,setShown=M.SetAttribute,M.SetShown
local function conditional(expr)
    local combat=InCombatLockdown()
    for part in expr:gmatch("[^;]+") do
        local groups,value=part:match("^%s*(%[.*%])%s*(.-)%s*$")
        if not groups then return strtrim(part) end
        for group in groups:gmatch("%[(.-)%]") do
            local match=true
            for token in group:gmatch("[^,]+") do
                local k=strtrim(token):lower()
                if k=="combat" and not combat or k=="nocombat" and combat
                    or k=="exists" or k=="harm" or k=="help" then
                    match=false
                    break
                end
            end
            if match then return value end
        end
    end
end
local function update(f,state,expr)
    local value=conditional(expr)
    value=tonumber(value) or value
    if state=="visibility" then
        if value=="show" or value=="hide" then setShown(f,value=="show") end
    elseif f:GetAttribute("state-"..state)~=value then
        setAttribute(f,"state-"..state,value)
    end
end
local function requireChange(f,op)
    if f:CanChangeProtectedState() then return end
    local message="ADDON_ACTION_BLOCKED: "..op.." on "..f:GetDebugName()
    geterrorhandler()(message)
    error(message)
end
function RegisterStateDriver(f,state,expr)
    requireChange(f,"RegisterStateDriver")
    protect(f)
    drivers[f]=drivers[f] or {}
    drivers[f][state]=expr
    update(f,state,expr)
end
function UnregisterStateDriver(f,state)
    requireChange(f,"UnregisterStateDriver")
    if not state then drivers[f]=nil elseif drivers[f] then drivers[f][state]=nil end
end
local function combat()
    for f,states in pairs(drivers) do
        for state,expr in pairs(states) do update(f,state,expr) end
    end
end
attach,dispatch=secureHandlers(M)
for _,k in ipairs({"SetShown","SetSize","SetWidth","SetHeight","SetScale","SetPoint","SetAllPoints","ClearAllPoints","SetParent","SetAttribute","SetEnabled"}) do
    local fn=assert(M[k])
    M[k]=function(f,...)
        requireChange(f,k)
        return fn(f,...)
    end
end
local function protected(template)
    for name in (template or ""):gmatch("[^,%s]+") do
        if name:match("^SecureActionButton") or name:match("^SecureHandler") or name=="SecureFrameTemplate" then
            return true
        end
    end
    return false
end
local function create(kind,name,parent,template)
    parent=resolve(parent)
    local f=new(kind,name,parent,protected(template))
    serial=serial+1
    order[f]=serial
    if name then _G[name]=f end
    return f
end
function M:CreateTexture(n,l,template,sub)
    local f=create("Texture",n,self,template)
    f:SetDrawLayer(l or "ARTWORK",sub)
    return f
end
function M:CreateMaskTexture(n,l,template,sub)
    local m=self:CreateTexture(n,l,template,sub)
    m:MaskOnly()
    return m
end
function M:SetDesaturated(v) self:SetDesaturation(v and 1 or 0) end
function M:IsDesaturated() return self:GetDesaturation()>0 end
function M:CreateFontString(n,l,font)
    local f=create("FontString",n,self)
    f:SetDrawLayer(l or "OVERLAY")
    f:SetFontObject(font or "GameFontNormal")
    return f
end
function M:CreateLine(n,l,template,sub)
    local f=create("Line",n,self,template)
    f:SetDrawLayer(l or "ARTWORK",sub)
    return f
end
for _,role in ipairs({"Normal","Pushed","Highlight","Disabled"}) do
    local k="_texture"..role
    local function get(f)
        if not f[k] then
            local texture=f:CreateTexture(nil,role=="Highlight" and "HIGHLIGHT" or "ARTWORK")
            texture:SetAllPoints()
            texture:SetShown(role=="Normal" or role=="Highlight")
            f[k]=texture
        end
        return f[k]
    end
    M["Get"..role.."Texture"]=get
    M["Set"..role.."Texture"]=function(f,v) if type(v)=="userdata" then f[k]=v else get(f):SetTexture(v) end end
    M["Set"..role.."Atlas"]=function(f,v) get(f):SetAtlas(v) end
end
MinimalSliderWithSteppersMixin = {Event={OnValueChanged="OnValueChanged"}}
DropdownButtonMixin = {Event={OnUpdate="OnUpdate"}}

local function slider(f)
    function f:RegisterCallback(event,fn,owner)
        self:SetScript(event, function(_,...) fn(owner,...) end)
    end
    function f:Init(value,low,high,steps)
        self:SetMinMaxValues(low,high)
        self:SetValue(value)
        self.step=(high-low)/steps
    end
    function f:OnStepperClicked(up)
        local low,high=self:GetMinMaxValues()
        self:SetValue(math.min(high,math.max(low,self:GetValue()+(up and self.step or -self.step))))
    end
end
local function dropdown(f)
    local dd=CreateFrame("Frame",nil,f)
    f.Dropdown=dd
    dd:SetPoint("CENTER")
    dd:SetHeight(26)
    function dd:SetupMenu(generate) self.generate=generate end
    function dd:RegisterCallback(_,fn,owner) self.update=function() fn(owner) end end
    function dd:SignalUpdate() self.update() end
    dd.GenerateMenu=dd.SignalUpdate
    function dd:MouseDown() self.opening=true end
    function dd:MouseUp()
        if self.opening then MenuUtil.CreateContextMenu(self,self.generate) end
        self.opening=nil
    end
    local function step(dir)
        local options,index={}
        dd.generate(dd,{CreateRadio=function(_,_,selected,select,value)
            options[#options+1]=function() select(value) end
            if selected(value) then index=#options end
        end})
        local choose=index and options[index+dir]
        if choose then choose() end
    end
    local function button(dir)
        local b=CreateFrame("Button",nil,f)
        b:SetScript("OnClick",function() step(dir) end)
        return b
    end
    f.DecrementButton=button(-1)
    f.IncrementButton=button(1)
    function f:SetSteppersShown(on)
        self.DecrementButton:SetShown(on)
        self.IncrementButton:SetShown(on)
    end
end

local allFrames,framePos={UIParent},{[UIParent]=1}
function EnumerateFrames(cur)
    if cur==nil then return allFrames[1] end
    local i=framePos[cur]
    return i and allFrames[i+1] or nil
end

function CreateFrame(kind,name,parent,template)
    local f=create(kind,name,parent,template)
    allFrames[#allFrames+1]=f
    framePos[f]=#allFrames
    if template then attach(f,template) end
    if kind=="Cooldown" then
        function f:Clear() self:Hide() end
        function f:SetSwipeColor(r,g,b,a) self._swipeColor={r,g,b,a or 1} end
        function f:SetDrawEdge(on) self._drawEdge=on end
    end
    if template and template:find("%f[%w_]ActionButtonTemplate%f[^%w_]") then
        f.NormalTexture,f.PushedTexture=f:GetNormalTexture(),f:GetPushedTexture()
        f.icon,f.IconMask=f:CreateTexture(),f:CreateMaskTexture()
        f.icon:AddMaskTexture(f.IconMask)
        f.SlotArt,f.SlotBackground,f.CheckedTexture=f:CreateTexture(),f:CreateTexture(),f:CreateTexture()
        f.Count,f.Name=f:CreateFontString(),f:CreateFontString()
        for _,k in ipairs({"cooldown","chargeCooldown"}) do
            f[k]=CreateFrame("Cooldown",nil,f)
        end
    end
    if template=="GamepadActionBarEditModeFocusBackground" then
        f.EditFocusAllStart=f:CreateAnimationGroup()
        for _,k in ipairs({"EditBackgroundFocus","FocusParticles1","FocusParticles2","FocusParticles3"}) do
            f[k]=f:CreateTexture()
        end
    end
    if template=="MinimalSliderWithSteppersTemplate" then slider(f) end
    if template=="Metal2DropdownWithSteppersAndLabelTemplate" then dropdown(f) end
    if template and template:find("GamepadBaseDialogTemplate",1,true) then
        f.FrameGlow=CreateFrame("Frame",nil,f)
        f.FrameGlow:SetFrameLevel(math.max(0,f:GetFrameLevel()-1))
        f.FrameGlow:SetAllPoints()
    end
    if template and template:find("ButtonFrameTemplate",1,true) then
        f.NineSlice=CreateFrame("Frame",nil,f)
        f.NineSlice:SetAllPoints()
        for _,key in ipairs({"TopLeftCorner","TopRightCorner","BottomLeftCorner","BottomRightCorner","TopEdge","BottomEdge","LeftEdge","RightEdge"}) do
            f.NineSlice[key]=f.NineSlice:CreateTexture(nil,"BORDER")
        end
        f.TitleContainer=CreateFrame("Frame",nil,f)
        f.CloseButton=CreateFrame("Button",nil,f)
        f.Bg=f:CreateTexture(nil,"BACKGROUND",nil,-6)
    end
    return f
end
for _,k in ipairs({"ID","Checked","SwipeTexture","HideCountdownNumbers","ToFinalAlpha","Toplevel","PropagateKeyboardInput","InputKey","PromptText","MaxBytes","ClampedToScreen","Movable","Resizable","AutoFocus","MultiLine","MaxLetters","CursorPosition","HistoryLines","ButtonState","MouseMotionEnabled","MouseClickEnabled","IsHoldAction","SnapToPixelGrid","TexelSnappingBias","MotionScriptsWhileDisabled"}) do
    M["Set"..k]=function(f,v) f["_"..k]=v end
    M["Get"..k]=function(f) return f["_"..k] end
end
M.IsClampedToScreen=M.GetClampedToScreen
function M:EnableGamePadButton(on) self._pad=on end
function M:IsGamePadButtonEnabled() return self._pad==true end
function M:BeginHold(duration) assert(self:GetIsHoldAction()) self._hold=GetTime()+duration end
function M:EndHold() self._hold=nil end
function M:SetPromptInputIconKey(i,key)
    self._keys=self._keys or {}
    self._keys[i]=key
end
function M:RefreshInputPromptSize()
    self:SetText(self:GetPromptText())
end
function M:UpdateExtended()
    self._extended=self:GetID()>C_Container.GetContainerNumSlots(self:GetParent():GetID())
end
function M:IsExtended() return self._extended end
function M:UpdateNewItem(quality) self._newQuality=quality end
function M:UpdateQuestItem(quest,id,active) self._questItem,self._questID,self._questActive=quest,id,active end
for _,k in ipairs({"RegisterForClicks","RegisterForDrag","SetClampRectInsets","SetResizeBounds","EnableMouseWheel","SetAlphaGradient","HighlightText","SetDisabledFontObject","SetHighlightFontObject","SetTextInsets"}) do
    M[k]=function(f,...) f["_"..k]={...} end
end
function M:ClearAlphaGradient() self._SetAlphaGradient=nil end
function M:SetOwner(f) self._owner,self.link,self.item=f,nil,nil end
function M:SetItemByID(id) self.item=id end
function M:SetHyperlink(link) self.link=link end
function M:IsOwned(f) return self._owner==f end
function M:ClearLines() self._lines={} end
function M:AddLine(v) self._lines=self._lines or {} table.insert(self._lines,v) end

function M:UpdateScrollChildRect()
    local c=self:GetScrollChild()
    if c then c:GetRect() end
end
function M:ClearBindings() self._bindings={} end
function M:SetBindingClick(priority,key,target,button)
    self._bindings=self._bindings or {}
    self._bindings[key]={target,button}
end

function M:CreateAnimationGroup()
    local target=self
    local group=CreateFrame("Frame",nil,self:GetParent())
    local sequence={}
    function group:CreateAnimation(kind)
        assert(kind=="Alpha",kind)
        local a={Duration=0,Order=1}
        for _,key in ipairs({"FromAlpha","ToAlpha","Duration","Order","Target"}) do
            a["Set"..key]=function(anim,v) anim[key]=v end
        end
        table.insert(sequence,a)
        return a
    end
    function group:Stop() self:SetScript("OnUpdate",nil) end
    function group:Play()
        table.sort(sequence,function(a,b) return a.Order<b.Order end)
        local elapsed=0
        self:SetScript("OnUpdate",function(g,dt)
            elapsed=elapsed+dt
            local t=elapsed
            for _,a in ipairs(sequence) do
                local dest=a.Target or target
                if t<a.Duration then dest:SetAlpha(a.FromAlpha+(a.ToAlpha-a.FromAlpha)*t/a.Duration) return end
                t=t-a.Duration
                dest:SetAlpha(a.ToAlpha)
            end
            g:Stop()
            trigger(g,"OnFinished")
        end)
    end
    return group
end


local function click(f,button,down)
    local edge=down and "Down" or "Up"
    for _,v in ipairs(f._RegisterForClicks or {"AnyUp"}) do
        if v=="Any"..edge or v==button..edge then f:Click(button,down) return end
    end
end
local pressed,dragging,buttonDown
function IsMouseButtonDown(button) return buttonDown==button end
local function mouse(f,action,b,delta)
    if action=="down" then
        pressed,buttonDown=f,b
        event("GLOBAL_MOUSE_DOWN",b)
        if f then
            if f:IsObjectType("EditBox") then f:SetFocus() end
            trigger(f,"OnMouseDown",b)
            click(f,b,true)
        end
    elseif action=="move" and pressed and not dragging and pressed._RegisterForDrag then
        for _,button in ipairs(pressed._RegisterForDrag) do
            if button==b then dragging=pressed trigger(pressed,"OnDragStart",b) break end
        end
    elseif action=="up" then
        buttonDown=nil
        event("GLOBAL_MOUSE_UP",b)
        if not pressed then return end
        local p=pressed
        pressed=nil
        local drag=dragging
        if drag then trigger(drag,"OnDragStop") dragging=nil end
        trigger(p,"OnMouseUp",b,f==p)
        if not drag and f==p then click(f,b,false) end
    elseif action=="dblclick" and f then trigger(f,"OnDoubleClick",b)
    elseif action=="wheel" then
        while f do
            if f:GetScript("OnMouseWheel") or (hooks[f] and hooks[f].OnMouseWheel) then
                trigger(f,"OnMouseWheel",delta) return
            end
            f=f:GetParent()
        end
    end
end
local function keyboard(key,text)
    local f=GetCurrentKeyBoardFocus()
    if not f or not f:IsVisible() then
        f=GamepadMode.FrameControlsManager:GetFocusedFrame()
        if f then trigger(f,"OnKeyDown",key) end
        return
    end
    trigger(f,"OnKeyDown",key)
    local special=({ESCAPE="OnEscapePressed",ENTER="OnEnterPressed",TAB="OnTabPressed"})[key]
    if special then trigger(f,special) return end
    local value=f:GetText()
    local pos=f._CursorPosition or #value
    if key=="BACKSPACE" or key=="DELETE" then
        local before,after=value:sub(1,pos),value:sub(pos+1)
        if key=="BACKSPACE" then before=before:gsub("[%z\1-\127\194-\244][\128-\191]*$","")
        else after=after:gsub("^[%z\1-\127\194-\244][\128-\191]*","") end
        setText(f,before..after)
        f:SetCursorPosition(#before)
        trigger(f,"OnTextChanged",true)
    else
        for c in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            value=value:sub(1,pos)..c..value:sub(pos+1)
            pos=pos+#c
            setText(f,value)
            f:SetCursorPosition(pos)
            trigger(f,"OnChar",c)
            trigger(f,"OnTextChanged",true)
        end
    end
end

-- Capture the host's tables once its APIs are installed, before the first addon runs.
local function secure()
    local roots,snaps={},{}
    local function snapshot(t)
       if type(t)~="table" or snaps[t] then return end
       local s={}
       snaps[t]=s
       for k,v in pairs(t) do s[k]=v snapshot(v) end
    end
    for name,v in pairs(_G) do
       if name:match("^C_") or name=="Enum" or name=="UIParent" or name=="GameTooltip" then
           roots[name]=v snapshot(v)
       end
    end
    function issecurevariable(t,k)
       if k==nil then k,t=t,_G end
       local base=t==_G and roots or snaps[t]
       if not base or base[k]~=nil and base[k]==t[k] then return true end
       return false,"Addon"
    end
end
return {combat=combat,tick=tick,resetTime=resetTime,event=event,trigger=trigger,click=click,mouse=mouse,keyboard=keyboard,secure=secure}
