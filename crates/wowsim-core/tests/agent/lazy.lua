if stop=="partial" then branch=branch.."drawPage(); error('next part of the load failed')" end
local reply=loadPreview("widgets","none",branch,installed)
if stop=="partial" then
 assert(contains(reply,"preview files failed") and contains(reply,"RESTORE UNVERIFIED"))
else
 assert(starts(reply,"PREVIEW") and not kept.row)
 open("widgets")
 local function visible() return Addon.state.UI.label:IsVisible() and kept.row.text:IsVisible() end
 assert(visible())
 if stop=="expiry" then advance(121) else
  if stop=="combat" then HELD="combat" end
  if stop=="refused" then Addon.state.UI.label.locked=true end
  reply=release("widgets")
  if stop=="combat" then
   assert(reply=="restore pending until the game is free" and visible())
   HELD=nil
   deferred()
  end
 end
end
local r=WCPreview.result
assert(starts(r,stop=="refused" and "RELOAD REQUIRED" or "RESTORE UNVERIFIED") and contains(r,"/reload"))
assert(release("widgets")==r and contains(loadPreview("next","widgets"),r) and not win.shown)
