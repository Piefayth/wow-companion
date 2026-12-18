function _SIM_XML_APPEND_ARRAY(parent, key, obj)
    local arr = parent[key]
    if type(arr) ~= "table" then
        arr = {}
        parent[key] = arr
    end
    for i = 1, #arr do
        if arr[i] == obj then return end
    end
    arr[#arr + 1] = obj
end
function _SIM_XML_RESOLVE_GLOBAL(path)
    local cur = _G
    for seg in tostring(path):gmatch("[^%.]+") do
        if type(cur) ~= "table" then return nil end
        cur = cur[seg]
    end
    return cur
end
function _SIM_XML_METHOD_HANDLER(methodName)
    return function(self, ...)
        local fn = self[methodName]
        if type(fn) == "function" then
            return fn(self, ...)
        end
    end
end
function _SIM_XML_CHAIN_SCRIPT(prev, cur, mode)
    if not prev then return cur end
    if not cur then return prev end
    if mode == "prepend" then
        return function(self, ...)
            cur(self, ...)
            return prev(self, ...)
        end
    end
    return function(self, ...)
        prev(self, ...)
        return cur(self, ...)
    end
end
function _SIM_XML_SET_SCRIPT(obj, sname, handler, isIntrinsic, mode)
    if not obj.SetScript then return end
    if isIntrinsic then
        if mode == "postcall" then
            obj._xmlPost = obj._xmlPost or {}
            obj._xmlPost[sname] = _SIM_XML_CHAIN_SCRIPT(obj._xmlPost[sname], handler, "append")
        else
            obj._xmlPre = obj._xmlPre or {}
            obj._xmlPre[sname] = _SIM_XML_CHAIN_SCRIPT(obj._xmlPre[sname], handler, "append")
        end
    else
        obj._xmlUser = obj._xmlUser or {}
        if mode == "append" or mode == "prepend" then
            obj._xmlUser[sname] = _SIM_XML_CHAIN_SCRIPT(obj._xmlUser[sname], handler, mode)
        else
            obj._xmlUser[sname] = handler
        end
    end
    local pre = obj._xmlPre and obj._xmlPre[sname]
    local usr = obj._xmlUser and obj._xmlUser[sname]
    local post = obj._xmlPost and obj._xmlPost[sname]
    local combined = usr
    if pre then combined = _SIM_XML_CHAIN_SCRIPT(pre, combined, "append") end
    if post then combined = _SIM_XML_CHAIN_SCRIPT(combined, post, "append") end
    if combined then
        obj:SetScript(sname, combined)
    end
end
function _SIM_XML_CALL_ONLOAD(frame)
    local wasVis = frame.IsVisible and frame:IsVisible()
    local fn = frame.GetScript and frame:GetScript("OnLoad")
    if type(fn) == "function" then
        fn(frame)
    end
    return wasVis and frame.IsVisible and frame:IsVisible() or false
end
function _SIM_XML_CALL_ONSHOW(frame)
    local onShow = frame.GetScript and frame:GetScript("OnShow")
    if type(onShow) == "function" then
        onShow(frame)
    end
end
