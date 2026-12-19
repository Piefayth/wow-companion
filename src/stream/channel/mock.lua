local function noop() end
function reset()
  t, cpu, cost, prior, busy = 0, 0, 0, 0, false
  combat, stale, focus, volume, sound, bg = false, false, true, "1", "1", "1"
  listeners, files, binds, active, sounds, views, timers, attempts = {}, {}, {}, {}, {}, {}, {}, {}
  frames, owned, clears, scale, writes, serial = {}, nil, 0, 1, 0, 0
  WowCompanionLinkDB = {}
  WC.kept = {}
  WC.Link = { Unheard=function() return stale end }
  WC.Conversations = {list={"","l1","l2","r1","r2","quick"}, Wire=function() return "main" end}
  WC.Perf = {Call=function(_, fn, ...) return pcall(fn, ...) end, Used=function() return prior,0 end}
  WC.Module = function() return { On=function(_, key, fn) listeners[key]=fn end } end
  WC.Send = function(key, v)
    if key == "STREAM_PAUSED" then clears=clears+1 end
    if listeners[key] then listeners[key](v) end
  end
  WC.Link.Dispatch = function(msg, carrier, label, check, size)
    assert(carrier=="Stream" and WC.Wire.Check(msg, carrier, check, size))
    return function()
      views[#views+1]=msg
      if preview then preview(msg) end
      return msg
    end
  end
  WC.AfterCombat, WC.Saved, WC.Held = noop, noop, InCombatLockdown
  WC.Problem, WC.Say = error, error
  SlashCmdList = {}
  files.Cal = ramp
  mask, lastPlay, maxUsed, seenBind = false, -1, 0, false
end
function GetBuildInfo() return "1.60.1", "71427", "", 16001 end
function GetTimePreciseSec() return t end
GetTime, time = GetTimePreciseSec, GetTimePreciseSec
function debugprofilestop() cpu=cpu+cost return cpu end
function InCombatLockdown() return combat end
function IsWindowFocused() return focus end
C_CVar = {GetCVar=function(k)
  return ({Sound_MasterVolume=volume, Sound_EnableAllSound=sound, Sound_EnableSoundWhenGameIsInBG=bg})[k]
end}
UIParent = setmetatable({GetEffectiveScale=function() return scale end},{__newindex=error})
local meter = {
  SetPoint=function(m,_,p) assert(not combat and p==m.parent) end,
  SetWordWrap=function(_,v) assert(v==false) end,
  SetNonSpaceWrap=function(_,v) assert(v==false) end, SetAlpha=function(_,a) assert(a==0) end,
  GetFont=function(m) return m.font:GetFont() end,
  SetFontObject=function(m,f) assert(f==owned) m.font=f end,
  SetText=function(m,v) m.text=v end,
  GetStringWidth=function(m)
    if widthCost then
      assert(cpu < limit, "started a width past deadline")
      cpu = cpu + widthCost
    end
    local a,b,c=m.text:byte(1,3)
    assert(a==238 and m.text:sub(4)==string.char(238,128,130))
    local i=(b-128)*64+c-128
    if widths then return widths[i+1] end
    local v=({[0]=0,[1]=255,[2]=16})[i] or assert(m.font.data:byte(i-2),"past end")
    return (64+4*v)*scale+7.375
  end
}
function CreateFrame(kind,name,parent,template)
  assert(not combat and kind=="Frame" and name==nil and not template and parent==nil)
  local f = {events={},
    RegisterEvent=function(self,k) self.events[k]=true end,
    UnregisterEvent=function(self,k) self.events[k]=nil end,
    UnregisterAllEvents=function(self) self.events={} end,
    SetParent=function(self,p) assert(not combat and p==UIParent) self.parent=p end,
    SetSize=function(self,x,y) assert(not combat and x>0 and y>0) self.sized=true end,
    SetPoint=function(self,_,p) assert(not combat and p==UIParent) self.anchored=true end,
    SetScript=function(self,k,v) self[k]=v end,
    CreateFontString=function(self)
      assert(not combat and self.parent==UIParent and self.sized and self.anchored)
      meter.parent=self
      return meter
    end}
  frames[#frames+1]=f
  return f
end
function fight(on)
  combat=on
  local event=on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED"
  for _,f in ipairs(frames) do
    if f.events[event] then f:OnEvent(event) end
  end
end
function CreateFont(name)
  assert(not combat and not owned and name=="WowCompanionStreamMeterFont")
  owned = {
    SetFont=function(self,path,size,flags)
      assert(self==owned and size==64 and flags=="")
      local key=path:match("([^\\]+)%.ttf$")
      if key~="test" then
        assert(not seenBind)
        seenBind=true
        if key~="Cal" then
          key=tonumber(key)
          assert(WowCompanionLinkDB.stream.spent>=key and not attempts[key])
          attempts[key]=true
          binds[#binds+1]=key
        end
      end
      if failFont then return false end
      self.data, self.path=assert(files[key],"unexpected font"),path
      return nil
    end,
    GetFont=function(self) return self.path,64 end
  }
  return owned
end
function PlaySoundFile(path,channel)
  assert(channel=="Master")
  if not path:find("s%-%d%d%.wav$") then return true,-1 end
  assert(next(active)==nil and t-lastPlay>=0.399999)
  lastPlay=t
  serial=serial+1
  sounds[serial]=tonumber(path:match("s%-(%d+)%.wav$"))
  if missing then return false,nil end
  active[serial]=t
  return true,serial
end
function StopSound(h)
  if h==-1 then return end
  assert(active[h],"double stop")
  active[h]=nil
end
C_Sound = {IsPlaying=function(h)
  if h==-1 then return true end
  assert(t-active[h]>=0.149999)
  if failSound then error("sound failure") end
  return mask
end}
C_Timer = {After=function(delay,call)
  assert(delay==0.15)
  timers[#timers+1]=call
end}
function tick()
  cpu, seenBind = 0, false
  WC.Stream.Tick(0.016,busy,math.min(5,8-prior))
  maxUsed=math.max(maxUsed,cpu)
  assert(cpu<=5+cost*2+0.0001,"over budget")
end
function start(k,q)
  writes=writes+1
  return WC.Stream.Join(ad(k,q),writes)
end
function ad(k,q)
  return {v=WC.Wire.Version,capacity=8192,generation=1,next_slot=k,next_seq=q}
end
function play(v,delay)
  t=t+0.251
  tick()
  assert(#timers==1,WC.Stream.State().reason or "no timer")
  t=t+(delay or 0.151)
  mask=v
  table.remove(timers,1)()
  assert(next(active)==nil)
end
function calibrated()
  tick()
  for i=1,200 do
    if not WC.Stream.State().decoding then break end
    tick()
  end
  assert(WC.Stream.State().calibrated==scale,WC.Stream.State().reason)
end
function drain(n)
  for i=1,500 do
    local s=WC.Stream.State()
    if not s.armed or s.next_seq~=n then return end
    tick()
  end
  error("drain stalled")
end
function run(task,slice)
  for i=1,20000 do
    cpu=0
    local status,v=WC.Inflate.Step(task,slice)
    if status~="pending" then return status,v,i end
  end
  error("no progress")
end
function decode(data,slice)
  files.test=data
  local e={slot=1,generation=1,seq=1,capacity=8192,path="test.ttf"}
  local status, batch, slices = run(WC.StreamDecode.Start(e,meter,owned),slice)
  if status=="done" then
    for i,send in ipairs(batch) do if send then batch[i]=send() end end
  end
  return status,batch,slices
end
function inflate(data,limit,slice)
  return run(WC.Inflate.Start(data,limit),slice)
end
reset()
