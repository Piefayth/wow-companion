local C = HarvestChecklist
-- Refresh Claims generation after building pack indexes
C.Claims.cache = nil
C.Claims.Generation()
C.Read()
for i = 1, 200 do TICK(0.05, true); if C.Ready() and C.BookStore.known() then break end end
-- Finish indexing & claim work
C.BookStore.sliceEnd = math.huge
for i = 1, 200 do
    TICK(0.05, true)
    if C.BookIndex.isBuilt() and C.BookStore.claimsPlaced() then break end
end
