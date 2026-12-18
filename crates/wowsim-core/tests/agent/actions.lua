WC.Link.Handle = function(kind, fn) if kind=="act" then act=fn end end
WC.Sandbox = {Busy=function() return false end, Record=function(_, outcome) recorded=outcome end}
WC.Problem = function(text) problem=text end
function GetMacroIndexByName(name) return name=="Taken" and 7 or 0 end
function CreateMacro(name) assert(name=="New") return 9 end
EditMacro = error
