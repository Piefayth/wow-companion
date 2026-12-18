function frame()
    local f={alpha=1}
    function f:SetScript(k,fn) self[k]=fn end
    function f:HookScript(k,fn) assert(not self[k]); self[k]=fn end
    function f:IsVisible() return not self.hidden end
    function f:IsProtected() return self.protected end
    function f:GetAlpha() return self.alpha end
    function f:SetAlpha(a) self.alpha=a end
    function f:SetHeight(h) self.h=h end
    function f:GetHeight() return self.h end
    function f:IsShown() return not self.hidden end
    function f:GetText() return "abc" end
    function f:SetAlphaGradient() self.mask=true end
    function f:ClearAlphaGradient() self.mask=nil end
    return f
end
CreateFrame=frame
function InCombatLockdown() return combat end
WC={Perf={Wrap=function(_,fn) return fn end},
    AfterCombat=function(fn) pending=fn end}
function close(a,b) assert(math.abs(a-b)<1e-6,a.." vs "..b) end
