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
-- a spine row's and a state row's body: the body face, spacing and ink, as tall as the list measured it
local prose = ("Walk the ridge to the forge. "):rep(6)
local told = {
    {name="Step", spine={state="active", body=prose}},
    {name="Later", spine={state="queued", body=prose}},
    {name="Job", state={words="Done", body=prose}},
}
local f = CreateFrame("Frame")
f:SetWidth(300)
local l = S.List(f)
l:View(0, 2000)
local want = f:CreateFontString(nil, "OVERLAY", S.FONT.body)
want:SetSpacing(S.LINE_SPACING)
want:SetText(prose)
local dim = false
for _ = 1, 2 do
    l:Lay(told, 0, 0, 0, false, function(row, e)
        row.dim = dim
        row:SetLines(e.name)
        row:SetSpine(e.spine)
        row:SetState(e.state)
    end)
    l:Through()
    for i, alpha in ipairs({0.88, 0.74, 0.88}) do
        local row, body = l.painted[i], l.painted[i].body
        assert(select(2, body:GetFont()) == S.SIZE.body and body:GetSpacing() == S.LINE_SPACING)
        want:SetWidth(body:GetWidth())
        assert(body:GetNumLines() > 1 and body:GetStringHeight() == want:GetStringHeight())
        local above = i == 3 and 2 * 14 + 7 or 8 + 8 + 26
        assert(l.tops[i].h == math.floor(above + row.text:GetStringHeight() + body:GetStringHeight() + 0.5))
        local ink = {0.92, 0.90, 0.86, alpha}
        if dim then ink = {S.DisabledColor()} ink[4] = 0.8 end
        for k, v in ipairs({body:GetTextColor()}) do assert(math.abs(v - ink[k]) < 0.01, i .. " ink " .. k .. " " .. v) end
    end
    dim = true
end
