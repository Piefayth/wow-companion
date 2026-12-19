local result, ready
    WC.ItemName=function() return "loading" end
    local function answer(ok, text)
        assert(not result)
        result = {ok=ok, text=text}
    end
    UnitFactionGroup=function() return "Horde" end
    C_Item.DoesItemExistByID=function() return true end
    Item={CreateFromItemID=function() return {ContinueOnItemLoad=function(_,fn) ready=fn end} end}
    local msg={kind="ask",key="123",look={10}}
    WC.Link.look(msg, answer)
    assert(not result)
    C_Item.GetItemInfo=function() return "Ore","item:10" end
    WC.Style.ItemTip=function(link) assert(link=="item:10") return {{left="Ore",right="Reagent"}} end
    ready()
    assert(result.ok == true)
    assert(result.text:find("^LOOK closed:") and result.text:find("item:10") and result.text:find("Ore Reagent"))
    result=nil
    InCombatLockdown=function() return true end
    WC.Link.look(msg, answer)
    assert(result.ok == false and result.text == "Blocked in combat")
    InCombatLockdown=function() return false end
