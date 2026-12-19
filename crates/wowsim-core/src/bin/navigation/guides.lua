local C=HarvestChecklist
local function noop() end
C.Sources.DropTables=function() return CompendiumDropTables end
C.Sources.Places=function() return CompendiumPlaces end
C.LoadLog={}
C.BookMarket={}
C.OnRecord,C.OnSeen,C.OnNpcChanged,C.ReadWatched,C.Kept,C.OnReset,C.JournalRejected,C.JournalLive=noop,noop,noop,noop,noop,noop,noop,noop
C.Game={
    MapOrigin=function(map) local m=maps[map] return m[1],m[3],m[4] end,
    MapArtID=function(map) return maps[map][2] end,
    MapInfo=function(map) return {name=tostring(map)} end,
    PlayerMap=noop,
}
C.Map=function(map) local m=maps[map] if m then return {w=m[5],h=m[6]} end end
C.Facts=function() return F end
C.Ready=function() return ready end
C.BookFormat.keyOf=function(e) return "npc:"..e.npc end
C.BookFormat.player=noop
C.BookFormat.zoneName=tostring
C.BookFormat.getWants,C.BookFormat.setWants=noop,noop
C.NpcLabel=function(id) return tostring(id) end
WC.KeptEvents, WC.Saved=noop,noop
local module={Event=function(_,_,fn) login=fn end, On=noop}
WC.Module=function() return module end
function enable() module:Enable() end
WowCompanionAimDB={}
caps={}
WC.Provide=function(name,_,api) caps[name]=api end
WC.Has=function(name,method) return caps[name] and caps[name][method]~=nil end
WC.Use=function(name) return caps[name] end
WC.Safely=function(_,fn,...) return fn(...) end
WC.Row={Command=function(r) return r end,Address=noop,Kind=function() return "door" end}
WC.Pages={Register=function(key,api) if key=="compendium" then pages=api end end}
C.BookPlaces={list=function(set) return {set=set} end,name=function() return "Test" end}
C.BookListModel={of=function() return {items={bookRow}} end}
WC.Style={TONE={}}
WC.Background=function(fn) assert(not pending) pending=fn end
