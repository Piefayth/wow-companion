local handlers, current = {}, nil
local function audit() end
local function report(_, reason) error(reason) end
WC.Perf = {Call=function(_,fn,...) return pcall(fn,...) end}
WC.Link.Handle = function(kind,fn) handlers[kind]=fn end
local strip = {Post=function(msg) result=msg end}
WC.Problem = error
