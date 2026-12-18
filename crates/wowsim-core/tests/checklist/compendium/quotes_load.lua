EVENTS={}
local module=WC.Module
WC.Module=function(name,...)
    if name=="Compendium" then return {On=function(_,msg,fn) EVENTS[msg]=fn end} end
    return module(name,...)
end
