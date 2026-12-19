local c = HarvestChecklist
        c.Read(); c.BookStore.wake()
        BOOKPAGE:Show()
        for _ = 1, 200000 do
            if c.Ready() and not (c.LoadLog.read.kept and not c.LoadLog.read.kept.ended) then break end
            TICK(1 / 60, true)
        end
