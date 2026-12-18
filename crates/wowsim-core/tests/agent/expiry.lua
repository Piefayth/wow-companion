assert(starts(loadPreview("a","none"),"PREVIEW"))
if stop=="setup" then
 function setup() win:CreateTexture() error("setup stopped after drawing") end
 SENT={}
 opening(WCPreview)
 advance(.3)
 assert(contains(SENT[1].text,"setup stopped after drawing"))
 local r=release("a")
 assert(contains(r,"RESTORE UNVERIFIED") and contains(r,"/reload"))
 return
end
if stop~="loaded" then
 open("a")
 advance(.6)
 SENT={}
 bounds(WCPreview)
 assert(SENT[1].text=="SHOWN 1.0 748.0 10.0 763.0 1024 768" and WCPreview.owns())
 if stop=="renew" then advance(75) assert(renew("a")=="RENEWED") end
 if stop=="renew" or stop=="release" then assert(starts(release("a"),"RESTORED: ")) end
end
advance(121)
restored()
assert(undos==(stop=="loaded" and 0 or 1))
