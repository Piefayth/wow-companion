local function send(v) return receive{kind="ask",key="k",due=2000,dev_load=v} end
function loadPreview(id,prev,text,installed,build)
 return send{preview=id,previous=prev,lease=120,build=build or "stamp",
 changes={{path="WowCompanion/Style.lua",text="branchOnly=function() end\nWC.Companion.extra=branchOnly\n"..(text or NEW),installed=installed or STYLE}}}
end
function release(id) return send{owner=id,release=true} end
function renew(id) return send{owner=id,release=false} end
function open(id)
 SENT={}
 local p=WCPreview
 assert(id==p.id and p.renew(60))
 opening(p)
 advance(.3)
 assert(SENT[1].text=="OPENED",SENT[1].text)
end
function restored()
 assert(WC.Style.Name()=="old 1" and not WC.Style.NEW and not branchOnly and not WC.Companion.extra)
 assert(not win.shown and win:GetAttribute("tab")=="Settings")
end
