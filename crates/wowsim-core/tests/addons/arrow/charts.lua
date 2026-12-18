local T=WC.Travel
local has,use=WC.Has,WC.Use
local ready=false
local installed=false
WC.Has=function(c,m) return installed and m=="flightCharts" or has(c,m) end
local charts={{t=9,node=23,rows={{node=80,reach=1}}},
   {t=2,node=11,rows={{node=11,reach=0},{node=20,reach=1},{node=18,reach=1},{node=68,reach=2}}},
   {t=1,node=20,rows={{node=68,reach=1}}}}
WC.Use=function(c)
    if c=="nav" then return {flightCharts=function() return ready and charts or false end} end
    return use(c)
end
WowCompanionNavKnown={[23]=true}
Maps[3000]={name="start",cont=1,north0=25,west0=0}
PROVIDED.aim(3000,0,0,"chart test")
ARROW_FRAME:OnUpdate()
installed=true
ARROW_FRAME:OnUpdate()
ready=true; RunJobs(10)
assert(WowCompanionNavKnown[18] and WowCompanionNavKnown[20] and WowCompanionNavKnown[11])
assert(not WowCompanionNavKnown[68] and WowCompanionNavKnown[80])
PROVIDED.release()
WC.Has,WC.Use=has,use
