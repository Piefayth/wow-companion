WC.Problem = error
function firstWay(north, west, n, w, walking, limit, z)
    Maps[3001] = { cont = 1, north0 = n, west0 = w, name = "aim" }
    local p, runner = Player, Made[#Made]
    p.cont, p.north, p.west, p.speed, p.facing, p.taxi = 1, north, west, 0, 0, false
    local said
    local traced = #TRACES
    PROVIDED.aim(3001, 0, 0, "aim", {z=z})
    for i = 1, limit do
        if walking and i > 1 then
            local dn, dw = n - p.north, w - p.west
            local d = math.sqrt(dn * dn + dw * dw)
            p.speed = 7
            -- The breadcrumb measures the start only.
            p.z = nil
            if d > 1 then p.north, p.west = p.north + 7 / 60 * dn / d, p.west + 7 / 60 * dw / d end
        end
        ARROW_FRAME:OnUpdate(1/60)
        if runner:IsShown() then runner:OnUpdate(1/60) end
        if #TRACES > traced then
            PROVIDED.release()
            return i, said, TRACES[#TRACES].result
        end
        said = WORDS:GetText():match("^%d+ yd, (.*)$") or WORDS:GetText()
    end
    PROVIDED.release()
    return nil, said, "no way in time"
end
