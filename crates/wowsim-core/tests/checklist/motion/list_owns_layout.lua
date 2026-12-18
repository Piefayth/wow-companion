local S = WC.Style
local function frozen(t)
    return setmetatable({}, {__index=t, __newindex=function(_, k) error("list wrote " .. k) end})
end
local data = {key="pair", name="Target creature", label={text="HERE", cols={"Count"}},
    detail="note", cells={"10"}, facts="10 kills"}
local pair = frozen(data)
local tick = {key="pair", name="B", right="…", rightSample=S.YARD_SAMPLE}
local rows = {pair, frozen(tick), frozen({name="C", state={words="Done"}})}
local function fill(row, e)
    row:SetLines(e.name, e.detail)
    row:SetRight(e.right)
    row:SetState(e.state)
end
local function draw(w)
    local f = CreateFrame("Frame")
    f:SetWidth(w)
    local l = S.List(f)
    l:View(0, 500)
    assert(l:Pick(rows, "pair#2") == 2)
    l:Lay(rows, 0, 0, 0, false, fill)
    l:Through()
    return l
end
local wide, narrow = draw(400), draw(120)
local h = narrow.tops[2].h
for _, value in ipairs({"85 yd", "1,020 yd"}) do
    tick.right = value
    wide:Paint()
    narrow:Paint()
    assert(wide.tops[1].cols and wide.painted[1].detail:GetText()=="note")
    assert(not narrow.tops[1].cols and narrow.painted[1].detail:GetText()=="10 kills\nnote")
    assert(narrow.tops[2].h == h and narrow:RowOf("pair#2").right.points[1][1]=="TOPLEFT")
    assert(wide:RowOf("pair#2").right.points[1][1]=="RIGHT")
end
assert(S.Ident({rows[2]}, 1)=="pair" and S.Ident(rows, 2)=="pair#2")
for _, row in ipairs(rows) do assert(next(row)==nil) end
