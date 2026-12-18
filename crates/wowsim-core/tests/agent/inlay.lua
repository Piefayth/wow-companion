local t = WC.Transcript.newTranscript(CreateFrame("Frame"))
local scroll, art = t.scroll, t.inlay
art.SetTexCoord = function(self,l,r,u,v) self.uv = {l,r,u,v} end
scroll:SetSize(980,672)
t:Layout()
assert(art:IsShown() and art:GetWidth()==960 and art:GetHeight()==424)
assert(art:GetAlpha()==0.55 and t.empty:IsShown() and t.empty:GetText()=="No messages yet")
assert(t.empty.point[2]==scroll and t.empty.point[4]==-10 and t.empty.point[5]==0)
assert(not t.seam:IsShown() and not t.shade:IsShown())
t:Add({who="you",text="A short message"})
stepMotion(.2)
local edge = t.scroller:VisualHeight()
assert(edge==t.height+7 and t.turnTop+t.turnBand:GetHeight()==edge and t.seam.parent==scroll and t.seam.point[5]==-edge)
for _,width in ipairs({980,526}) do
    for _,gap in ipairs({500,182,8,7,1,0,-32}) do
        scroll:SetSize(width,edge+gap)
        TRIGGER(scroll,"OnSizeChanged")
        assert(not t.empty:IsShown())
        assert(t.content:GetHeight()==edge, "decoration changed scroll range")
        assert(t.seam:IsShown()==(gap>=8) and t.shade:IsShown()==t.seam:IsShown())
        if gap>=8 then assert(t.shade.point[5]==-edge and t.seam.point[5]==-edge) end
        assert(art:IsShown()==(gap>0))
        if gap>0 then
            assert(art:GetWidth()==width-20)
            assert(math.abs(art:GetHeight()-math.min(gap,(width-20)*424/960))<0.001)
            assert(art.uv[4]==424/512 and art.uv[2]==960/1024)
            assert(math.abs((art.uv[4]-art.uv[3])*512*(width-20)/960-art:GetHeight())<0.001)
        end
    end
end
scroll:SetSize(980,672)
t:Clear()
assert(t.empty:IsShown() and not t.seam:IsShown() and art:GetHeight()==424)
local live=t:AddLive("Agent","Working")
assert(not t.empty:IsShown())
local start=t.height
t:SetLive(live,"Reading","Agent",("Long paragraph. "):rep(800))
assert(t.height==start and t.ink.draft.clips and live.body.fs:GetParent()==t.ink.draft)
stepMotion(0.045)
local partial=t.height
assert(partial>start and live.line.fs.point[5]==-live.line.y)
stepMotion(0.15)
assert(t.height>partial and not t.ink.draft.clips)
assert(t.height > scroll:GetHeight(), "draft must overflow even with simulated wrapping")
assert(not art:IsShown() and not t.seam:IsShown())
local full=t.height
t:SetLive(live,"Reading","Agent","Short again.")
assert(t.height==full)
stepMotion(0.06)
assert(t.height<full and t.height>start)
stepMotion(0.12)
assert(art:IsShown() and t.seam:IsShown() and t.shade.point[5]==-t.scroller:VisualHeight() and t.seam.point[5]==-t.scroller:VisualHeight())

-- A plain conversation edit has no live job, activity line or drawer.
t:Clear()
t:Add({who="claude",text="Plain"})
local base=t.height
t:Add({who="claude",continued=true,text=("another word "):rep(150)})
local last=t.rows[#t.rows]
assert(t.height==base and t.paper.clips)
stepMotion(0.04)
assert(t.height>base and t.height<last.bottom)
stepMotion(0.2)
local tall=t.height
assert(tall==last.bottom and not t.paper.clips)
t:Batch(true)
last.fs:SetText("Short")
t:Layout()
t:Batch(false)
assert(t.height==tall)
stepMotion(0.04)
assert(t.height<tall and t.height>last.bottom)
stepMotion(0.2)
assert(t.height==last.bottom and not t.paper.clips)
