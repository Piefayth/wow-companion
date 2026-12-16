"""Each ordinary UI state and its coroutines start without a debug hook."""
import os

import luagame


def main():
    lua = luagame.ui()
    lua.execute("""
        local active = ...
        local function check(hook, mask)
            if active then assert(hook and mask == "l") else assert(hook == nil) end
        end
        check(debug.gethook())
        check(debug.gethook(coroutine.create(function() end)))
    """, "WC_COVERAGE" in os.environ)
    lua.execute("""
        local a, log = CreateFrame("Frame"), {}
        local b = CreateFrame("EditBox", nil, a)
        assert(a:GetChildren() == b)
        for _, f in ipairs({a,b}) do
            f:RegisterEvent("TEST")
            f:SetScript("OnEvent", function(self, ev, n)
                assert(self == f and ev=="TEST")
                table.insert(log,n)
            end)
        end
        FIRE("TEST",1)
        a:UnregisterEvent("TEST")
        b:HookScript("OnEvent",function() table.insert(log,3) end)
        b:HookScript("OnEvent",function() table.insert(log,4) end)
        b:SetScript("OnEvent",function() table.insert(log,2) end)
        FIRE("TEST",5)
        b:UnregisterAllEvents()
        FIRE("TEST",6)
        assert(table.concat(log)=="11234")
        local updates = 0
        b:HookScript("OnUpdate", function() updates = updates + 1 end)
        TICK(0, true)
        assert(updates == 1)
        b:SetFocus()
        assert(GetCurrentKeyBoardFocus()==b and b:HasFocus())
        b:ClearFocus()
        a:Hide()
        assert(b:IsShown() and not b:IsVisible())
        TICK(0, true)
        assert(updates == 1)
        b:SetParent(nil)
        assert(not a:GetChildren() and b:IsVisible())
        a.forbidden=true
        assert(not pcall(CreateFrame,"Frame",nil,a) and not pcall(b.SetParent,b,a))
        assert(not b.MadeUp and not pcall(function() b:MadeUp() end))
        C_Timer.After(1,function()
            calls=1
            C_Timer.After(0,function() calls=2 end)
        end)
        TICK(.5)
        assert(not calls)
        TICK(.5)
        assert(calls==1)
    """)
    luagame.ui().execute("TICK(2) assert(not calls and not GetCurrentKeyBoardFocus())")
    lua.execute("TICK(0) assert(calls==2)")
    print("UI states, hooks, events, parents, focus, vocabulary and nested timers passed")


if __name__ == "__main__":
    main()
