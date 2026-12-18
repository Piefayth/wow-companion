local available=WC.Link.PreviewWindow
WC.Link.PreviewWindow=nil
assert(contains(loadPreview("bad","none"),"window addon is not loaded"))
WC.Link.PreviewWindow=available
assert(contains(loadPreview("bad","none",nil,nil,"different"),"installed build"))
WC.Tap.Fire()
assert(contains(loadPreview("bad","none"),"player has the Companion window open"))
WC.Tap.Fire()
assert(starts(loadPreview("first","none"),"PREVIEW"))
open("first")
for i=1,10 do advance(75) assert(WCPreview.renew()) end
assert(win.shown and WC.Style.Name()=="new 0.5")
assert(starts(loadPreview("second","first"),"PREVIEW") and undos==1 and not win.shown)
open("second")
assert(loadPreview("late","first")=="OWNER second" and release("first")=="no matching preview")
WC.Tap.Fire()
WC.Tap.Fire()
assert(contains(loadPreview("third","second"),"player has the Companion window open"))
assert(win.shown and win:GetAttribute("tab")=="Chat" and undos==2 and WC.Style.Name()=="old 1")
WC.Tap.Fire()
assert(starts(loadPreview("third","second"),"PREVIEW"))
open("third")
HELD="combat"
for i=1,4 do advance(75) assert(renew("third")=="RENEWED") end
assert(win.shown and not deferred)
advance(240)
assert(not WCPreview.renew() and deferred)
HELD=nil
deferred()
assert(not win.shown and WC.Style.Name()=="old 1")
assert(contains(loadPreview("failed","third",NEW.."\nerror('partial')"),"preview files failed") and WC.Style.Name()=="old 1")
assert(starts(loadPreview("released","failed"),"PREVIEW"))
open("released")
HELD="combat"
assert(release("released")=="restore pending until the game is free" and renew("released")=="preview inactive")
HELD=nil
deferred()
assert(not win.shown and WC.Style.Name()=="old 1")
