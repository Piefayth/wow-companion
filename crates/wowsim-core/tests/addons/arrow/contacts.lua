function WC.Kept() return {} end
function WC.Module() return {On=function() end} end
local use = WC.Use
function WC.Use(cap) if cap == "nav" then return PROVIDED end return use(cap) end
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
WC.Problem = error
