GetCursorPosition = function() return 0, 0 end
        SetOverrideBindingClick, ClearOverrideBindings = function() end, function() end
        WC.FocusArt = { Sync = function() end }
        WC.Keys = function() end
        WC.WindowStore.SetBuilt(PAGE)
        WC.Companion.built = function() return PAGE end
        local n = 0
        local list = {{"Remove",function() n=n+1 end,hold=WC.HOLD},{"Guide",function() end}}
        local function show(mouse)
            WC.Mouse=function() return mouse end
            WC.ConvMenu.Show(list,PAGE)
        end
        show(false)
        local function pick(down)
            if down then
                return WC.ConvMenu.CrossDown()
            end
            local res = WC.ConvMenu.CrossUp()
            if res and res.press then WC.Press(res.label, res.press) end
        end
        pick(true); BASE=BASE+.1; pick(false); assert(n==0)
        pick(true); BASE=BASE+1; WC.ConvMenu.Step(1); WC.ConvMenu.Step(-1)
        pick(false); assert(n==0)
        pick(true); BASE=BASE+1; pick(false); pick(false); assert(n==1)
        show(true)
        local b = WCConvMenu.hits[1]
        b.scripts.OnMouseDown(b,"LeftButton"); BASE=BASE+1; b.scripts.OnLeave(b)
        b.scripts.OnClick(b,"LeftButton"); assert(n==1)
        b.scripts.OnMouseDown(b,"LeftButton"); BASE=BASE+1; b.scripts.OnClick(b,"LeftButton"); assert(n==2)
        list[1]={ "Return letter", function() assert(WC.Pressing()); n=n+1 end, hold=WC.HOLD, secure=true }
        show(false); pick(false); assert(n==2)
        pick(true); BASE=BASE+.1; pick(false); assert(n==2)
        pick(true); BASE=BASE+1; pick(false); assert(n==3)
        pick(false); assert(n==3)
        show(false); pick(true); BASE=BASE+1; WC.ConvMenu.Close(); pick(false); assert(n==3)
