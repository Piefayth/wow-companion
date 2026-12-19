local rules=C.Book
BOOK=rules.Facts()
C.OnRecord(function(rec,time,character) rules.Add(BOOK,rec,time,character) end,rules.RECORD_KINDS)
C.Read()
local i=CUT+1
if INTERLEAVE then
    local first=pick(1,.5)
    local frames=0
    while i<=#EVENTS or not C.Ready() do
        frames=frames+1
        assert(frames<200000,"journal read never ended")
        if i<=#EVENTS and (C.Ready() or math.random()<first) then
            NOW=EVENTS[i][1]
            LIVE(EVENTS[i][2])
            i=i+1
        else FRAME() end
    end
end
RUN()
for j=i,#EVENTS do NOW=EVENTS[j][1] LIVE(EVENTS[j][2]) RUN() end
NOW=(#EVENTS>CUT and EVENTS[#EVENTS][1] or 0)+2
RUN()
