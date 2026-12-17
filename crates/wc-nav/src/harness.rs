//! Synthetic Recast scene builders and embedded Lua 5.1 test harnesses for walking maps and Arrow.
use anyhow::{Context, Result};
use mlua::{Lua, Table};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::path::Path;

use crate::bake::{self, A_GROUND, A_WATER, BakeInputs, BakedAdt, SLOPE, SWIM};
use crate::geometry::{TILE, Tri64, WATER};
use crate::mesh::{self, Mesh};
use crate::pack::{self, Blob, PackHead};
use crate::places;

pub fn quad(a: [f64; 3], b: [f64; 3], c: [f64; 3], d: [f64; 3]) -> Vec<Tri64> {
    vec![[a, b, c], [a, c, d]]
}

pub fn ground(
    z: f64,
    x0: f64,
    x1: f64,
    y0: f64,
    y1: f64,
    step: f64,
    ox: f64,
    oy: f64,
    mut skip: Option<&mut dyn FnMut(f64, f64) -> bool>,
) -> Vec<Tri64> {
    let mut out = Vec::new();
    let mut x = x0;
    while x < x1 {
        let mut y = y0;
        while y < y1 {
            let skip_it = skip.as_mut().is_some_and(|f| f(x + step / 2.0, y + step / 2.0));
            if !skip_it {
                out.extend(quad(
                    [ox + x, oy + y, z],
                    [ox + x + step, oy + y, z],
                    [ox + x + step, oy + y + step, z],
                    [ox + x, oy + y + step, z],
                ));
            }
            y += step;
        }
        x += step;
    }
    out
}

pub fn ground_default(z: f64) -> Vec<Tri64> {
    ground(z, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None)
}

pub fn wall(x: f64, y0: f64, y1: f64, z0: f64, z1: f64) -> Vec<Tri64> {
    let mut out = quad([x, y0, z0], [x, y1, z0], [x, y1, z1], [x, y0, z1]);
    out.extend(quad([x, y0, z0], [x, y0, z1], [x, y1, z1], [x, y1, z0]));
    out
}

pub fn wall_x(y: f64, x0: f64, x1: f64, z0: f64, z1: f64) -> Vec<Tri64> {
    let mut out = quad([x0, y, z0], [x1, y, z0], [x1, y, z1], [x0, y, z1]);
    out.extend(quad([x0, y, z0], [x0, y, z1], [x1, y, z1], [x1, y, z0]));
    out
}

pub fn slab(x0: f64, x1: f64, y0: f64, y1: f64, top: f64, bottom: f64, under: bool) -> Vec<Tri64> {
    let mut out = quad([x0, y0, top], [x1, y0, top], [x1, y1, top], [x0, y1, top]);
    if under {
        out.extend(quad(
            [x0, y0, bottom],
            [x0, y1, bottom],
            [x1, y1, bottom],
            [x1, y0, bottom],
        ));
    }
    out.extend(wall(x0, y0, y1, bottom, top));
    out.extend(wall(x1, y0, y1, bottom, top));
    out.extend(wall_x(y0, x0, x1, bottom, top));
    out.extend(wall_x(y1, x0, x1, bottom, top));
    out
}

pub fn ramp(x0: f64, x1: f64, y0: f64, y1: f64, z0: f64, z1: f64) -> Vec<Tri64> {
    quad([x0, y0, z0], [x1, y0, z1], [x1, y1, z1], [x0, y1, z0])
}

pub fn baked_cached(
    checkout: &Path,
    tris_in: &[Tri64],
    liquids: &[(f64, f64, f64, f64, f64, u8)],
    x0: f64,
    y0: f64,
) -> Result<BakedAdt> {
    let cos_slope = SLOPE.to_radians().cos();
    let mut tris = Vec::with_capacity(tris_in.len());
    let mut area = Vec::with_capacity(tris_in.len());
    for &t in tris_in {
        let ux = t[1][0] - t[0][0];
        let uy = t[1][1] - t[0][1];
        let uz = t[1][2] - t[0][2];
        let vx = t[2][0] - t[0][0];
        let vy = t[2][1] - t[0][1];
        let vz = t[2][2] - t[0][2];
        let nx = uy * vz - uz * vy;
        let ny = uz * vx - ux * vz;
        let nz = ux * vy - uy * vx;
        let l = (nx * nx + ny * ny + nz * nz).sqrt();
        if l > 0.0 {
            tris.push(t);
            area.push(if nz >= cos_slope * l { A_GROUND } else { 0 });
        }
    }

    let mut liq = Vec::new();
    let mut kind = Vec::new();
    for &(a0, a1, b0, b1, z, k) in liquids {
        for t in quad([a0, b0, z], [a1, b0, z], [a1, b1, z], [a0, b1, z]) {
            liq.push(t);
            kind.push(k);
        }
    }
    let floor = vec![-1e9f64; liq.len()];
    for (idx, &k) in kind.iter().enumerate() {
        if k == WATER {
            let mut s = liq[idx];
            s[0][2] -= SWIM;
            s[1][2] -= SWIM;
            s[2][2] -= SWIM;
            tris.push(s);
            area.push(A_WATER);
        }
    }

    let inp = BakeInputs {
        tris,
        area,
        liq,
        kind,
        floor,
        x0,
        y0,
    };
    let payload = bake::pack_in(&inp);
    let mut hasher = Sha256::new();
    hasher.update(include_bytes!("../cpp/rcbake_lib.cpp"));
    hasher.update(&payload);
    let digest = hasher.finalize();
    let mut hex = String::with_capacity(64);
    for b in digest {
        use std::fmt::Write;
        let _ = write!(hex, "{b:02x}");
    }
    let cache_dir = checkout.join("target").join("nav-test-cache");
    let cache_file = cache_dir.join(format!("rs-{hex}.rcb"));
    let raw = if cache_file.is_file() {
        std::fs::read(&cache_file)?
    } else {
        let r = bake::exec_rcbake(&payload)?;
        let _ = std::fs::create_dir_all(&cache_dir);
        let tmp = cache_dir.join(format!("rs-{hex}.{}.tmp", std::process::id()));
        if std::fs::write(&tmp, &r).is_ok() {
            let _ = std::fs::rename(&tmp, &cache_file);
        }
        r
    };
    bake::read_out_bytes(&raw)
}

pub fn joined_scenes(
    checkout: &Path,
    scenes: BTreeMap<(i32, i32), (Vec<Tri64>, Vec<(f64, f64, f64, f64, f64, u8)>)>,
    seeds: &[(f64, f64, f64)],
) -> Result<Mesh> {
    let mut subs = BTreeMap::new();
    for ((tx, ty), (tris, liq)) in scenes {
        let cx = (32 - ty) as f64 * TILE;
        let cy = (32 - tx) as f64 * TILE;
        subs.insert((tx, ty), baked_cached(checkout, &tris, &liq, cx - TILE, cy - TILE)?);
    }
    mesh::joined(subs, seeds, None, false)
}

pub fn one_scene(
    checkout: &Path,
    tris: Vec<Tri64>,
    liquids: Vec<(f64, f64, f64, f64, f64, u8)>,
    seeds: &[(f64, f64, f64)],
) -> Result<Mesh> {
    let mut scenes = BTreeMap::new();
    scenes.insert((31, 31), (tris, liquids));
    joined_scenes(checkout, scenes, seeds)
}

pub const ARROW_STAND_IN: &str = r##"
local made = {}
local function widget(kind)
    local w = { kind = kind, shown = true, alpha = 1, text = nil, rotation = 0 }
    local methods = {
        SetSize = function() end, SetWidth = function() end, SetPoint = function() end, SetFrameStrata = function() end,
        SetAllPoints = function() end, SetTexture = function(self, t) self.texture = t end,
        SetAtlas = function(self, a) self.atlas = a end,
        SetJustifyH = function() end, SetJustifyV = function() end, SetTextColor = function() end,
        Show = function(self) self.shown = true end, Hide = function(self) self.shown = false end,
        IsShown = function(self) return self.shown end, SetAlpha = function(self, a) self.alpha = a end,
        SetText = function(self, t) self.text = t end, GetText = function(self) return self.text end,
        SetRotation = function(self, r) self.rotation = r end,
        SetVertexColor = function(self, r, g, b) self.colour = { r, g, b } end,
        SetTexCoord = function(self, ...)
            local c = rawget(self, "coords") or {}
            for i = 1, select("#", ...) do c[i] = (select(i, ...)) end
            self.coords = c
        end,
        SetBlendMode = function(self, m) self.blend = m end,
        GetFont = function(self) return rawget(self, "face") or "Fonts\\FRIZQT__.TTF", rawget(self, "size") or 12, rawget(self, "flags") end,
        SetFont = function(self, face, size, flags) self.face, self.size, self.flags = face, size, flags end,
        SetShown = function(self, on) self.shown = on and true or false end,
        SetScript = function(self, name, fn) self[name] = fn end,
        RegisterEvent = function() end, UnregisterEvent = function() end, UnregisterAllEvents = function() end,
        CreateTexture = function() local t = widget("Texture") made[#made + 1] = t return t end,
        CreateFontString = function() local f = widget("FontString") made[#made + 1] = f return f end,
    }
    return setmetatable(w, { __index = function(_, name)
        return methods[name] or error("the stand-in lacks " .. name, 2)
    end })
end
UIParent = widget("Frame")
function CreateFrame(kind) local f = widget(kind) made[#made + 1] = f ARROW_FRAME = ARROW_FRAME or f return f end
Made = made
WC = { Style = { FONT = { caption = "caption" }, PARCHMENT = {}, LABEL = {}, BRONZE = { 0.78, 0.66, 0.45 } } }
function WC.Style.Font(parent) return parent:CreateFontString() end
TRACES, DESCRIBE = {}, {}
WC.Perf = { Trace = function(kind, record) TRACES[#TRACES + 1] = record end, Describe = function(kind, fn) DESCRIBE[kind] = fn end }
function WC.Provide(cap, name, impl) PROVIDED = impl end
ROUTES = {}
function WC.Has(cap, method) return cap == "pins" and method == "route" end
function WC.Use(cap)
    return { route = function(lines, marks) ROUTES[#ROUTES + 1] = { lines = lines or false, marks = marks } return true end }
end
issecretvalue = function(v) return type(v) == "table" and v.secret end
Player = { north = 0, west = 0, cont = 1, facing = 0, taxi = false }
function UnitPosition() return Player.north, Player.west, 0, Player.cont end
function GetPlayerFacing() return Player.facing end
function UnitOnTaxi() return Player.taxi end
function IsFalling() return Player.falling == true end
function IsInInstance() return Player.instance ~= nil, Player.instance or "none" end
Fight = false
function InCombatLockdown() return Fight end
function GetServerTime() return Player.time or 0 end
Clock = 0
function GetTime() return Clock / 1000 end
function GetTimePreciseSec() return Clock / 1000 end
function hooksecurefunc() end
function WC.Say() end
function debugprofilestop() Clock = Clock + 1 return Clock end
-- the runner's slice (Background.lua's WC.Slice: when it began, its ms, when the job running was given its turn):
-- RunJobs' own, each job's turn a slice; nothing outside it
SliceStart, SliceMs = nil, nil
function WC.Slice() if SliceStart then return SliceStart, SliceMs, SliceStart end end
-- one job's turn as the runner gives it, a slice of its own until stop -> whether the job is done
function Serve(j, stop)
    SliceStart, SliceMs = Clock, stop - Clock
    local ok, done = pcall(j, stop)
    SliceStart = nil
    if not ok then error(done, 0) end
    return done
end
Jobs, CombatJobs = {}, {}
function WC.Background(job, _, _, combat)
    CombatJobs[job] = combat and true or nil
    for _, j in ipairs(Jobs) do if j == job then return end end
    Jobs[#Jobs + 1] = job
end
function RunJobs(slice)
    local paused = {}
    while #Jobs > 0 do
        local j = table.remove(Jobs, 1)
        if Fight and not CombatJobs[j] then paused[#paused + 1] = j
        else
            if not Serve(j, Clock + (slice or 1e9)) then Jobs[#Jobs + 1] = j end
        end
    end
    for _, j in ipairs(paused) do Jobs[#Jobs + 1] = j end
end
function WC.Saved(addon, global) _G[global] = _G[global] or {} end
function GetUnitSpeed() return Player.speed or 0, Player.run or 7, 0, Player.swim or 4.72 end
Enum = { UIMapType = { Continent = 2 }, FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 } }
Listed = {}
C_TaxiMap = { GetAllTaxiNodes = function(m)
    local out = {}
    for _, n in ipairs(m == 1414 and Listed or {}) do out[#out + 1] = { nodeID = n, state = 1 } end
    return out
end }
Loaded = 0
UnitFactionGroup = function() return "test" end
C_AddOns = { LoadAddOn = function(name) if name == "WowCompanion_Travel" then Loaded = Loaded + 1 LOAD_TRAVEL() end end }
function CreateVector2D(x, y) return { x = x, y = y } end
Maps = {}
C_Map = {
    GetWorldPosFromMapPos = function(map, v)
        local m = Maps[map]
        if not m then return nil end
        return m.cont, { GetXY = function() return m.north0 - v.y * 1000, m.west0 - v.x * 1000 end }
    end,
    GetMapInfo = function(map)
        if map == 1414 then return { name = "Kalimdor", mapType = 2 } end
        return Maps[map].name and { name = Maps[map].name, mapType = 3, parentMapID = 1414 } or nil
    end,
    GetBestMapForUnit = function() return 3000 end,
}
"##;

/// Lua 5.1 runtime with `Walk.lua` and `Sources.lua` over in-memory packed maps.
pub fn lua_maps(
    checkout: &Path,
    maps: &[(u32, &BTreeMap<(i32, i32), Blob>, &PackHead)],
) -> Result<Lua> {
    let lua = places::lua_runtime()?;
    // (no runner: no slice of Background's, each caller its own deadline)
    lua.load("WC = { Travel = {} } function WC.Slice() end function WC.Saved(_, g) _G[g] = _G[g] or {} end function WC.Stacked(_, e) return e end InCombatLockdown = function() return false end local t = 0 debugprofilestop = function() t = t + 0.01 return t end")
        .exec()?;
    let addon = checkout.join("addon");
    let walk_src = std::fs::read(addon.join("WowCompanion_Travel").join("Walk.lua"))?;
    lua.load(&walk_src).set_name("Walk.lua").exec()?;
    lua.load(
        "local T = WC.Travel
         T.Game.CanLoad = function() return false end
         T.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end",
    )
    .exec()?;
    for &(m, tiles, head) in maps {
        pack::fill_memory_map(&lua, m, tiles, head)?;
    }
    let src_bytes = std::fs::read(addon.join("Harvest_Checklist").join("Sources.lua"))?;
    lua.load(&src_bytes).set_name("Sources.lua").exec()?;
    Ok(lua)
}

pub fn install_kept(lua: &Lua, checkout: &Path) -> Result<()> {
    let startup = std::fs::read_to_string(checkout.join("addon/WowCompanion/Startup.lua"))?;
    let start = startup
        .find("-- kept >>>")
        .and_then(|i| startup[i..].find('\n').map(|j| i + j + 1))
        .context("missing '-- kept >>>' in Startup.lua")?;
    let end = startup
        .find("-- <<< kept")
        .context("missing '-- <<< kept' in Startup.lua")?;
    let body = &startup[start..end];
    let script = format!(
        "local function kept(WC)\n{body}\nend\n\
         if type(WC) == 'table' and rawget(WC, 'Kept') == nil then kept(WC) end\n\
         setmetatable(_G, {{ __newindex = function(t, k, v) \
            if k == 'WC' and type(v) == 'table' and rawget(v, 'Kept') == nil then kept(v) end \
            rawset(t, k, v) \
         end }})"
    );
    lua.load(&script).set_name("Startup.kept").exec()?;
    Ok(())
}

/// Arrow stand-in runtime over a synthetic `Mesh` packed as map 1.
pub fn game(checkout: &Path, m: &Mesh, with_arrow: bool) -> Result<Lua> {
    let (tiles, head) = pack::pack(checkout, m, pack::MARKS, false, None)?;
    let lua = places::lua_runtime()?;
    install_kept(&lua, checkout)?;
    lua.load(ARROW_STAND_IN).set_name("ARROW_STAND_IN").exec()?;
    let addon = checkout.join("addon");
    for f in ["TravelData", "Travel", "Walk", "Plan"] {
        let p = addon.join("WowCompanion_Travel").join(format!("{f}.lua"));
        let bytes = std::fs::read(&p).with_context(|| format!("read {}", p.display()))?;
        lua.load(&bytes).set_name(format!("{f}.lua")).exec()?;
    }
    pack::fill_memory_map(&lua, 1, &tiles, &head)?;
    if with_arrow {
        let p = addon.join("WowCompanion_Nav").join("Arrow.lua");
        let bytes = std::fs::read(&p)?;
        lua.load(&bytes).set_name("Arrow.lua").exec()?;
    }
    lua.load(
        "local T = WC.Travel
         T.Game.CanLoad = function() return false end
         T.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end
         T.Data.nodes, T.Data.transports, T.Data.entrances, T.Data.transfers, T.Data.passages = {}, {}, {}, {}, {}
         LOAD_TRAVEL = function() end
         WC.Problem = error",
    )
    .exec()?;
    Ok(lua)
}

/// Arrow + Travel + Walk + Plan runtime loading shipped `addon/WowCompanion_Walk*` on demand.
pub fn shipped_mesh(checkout: &Path) -> Result<Lua> {
    let lua = places::lua_runtime()?;
    install_kept(&lua, checkout)?;
    lua.load(ARROW_STAND_IN).set_name("ARROW_STAND_IN").exec()?;
    let addon = checkout.join("addon");
    for f in ["TravelData", "Travel", "Walk", "Plan"] {
        let p = addon.join("WowCompanion_Travel").join(format!("{f}.lua"));
        let bytes = std::fs::read(&p)?;
        lua.load(&bytes).set_name(format!("{f}.lua")).exec()?;
    }
    let arrow_bytes = std::fs::read(addon.join("WowCompanion_Nav").join("Arrow.lua"))?;
    lua.load(&arrow_bytes).set_name("Arrow.lua").exec()?;

    let root_has = addon.clone();
    let root_load = addon.clone();
    let game_tbl: Table = lua.load("return WC.Travel.Game").eval()?;
    game_tbl.set(
        "CanLoad",
        lua.create_function(move |_, name: String| Ok(root_has.join(&name).is_dir()))?,
    )?;
    game_tbl.set(
        "LoadAddOn",
        lua.create_function(move |lua, name: String| {
            let file = if name
                .strip_prefix("WowCompanion_Walk")
                .is_some_and(|s| s.contains('_'))
            {
                "Tiles.lua"
            } else {
                "Map.lua"
            };
            let p = root_load.join(&name).join(file);
            let bytes = std::fs::read(&p).map_err(mlua::Error::external)?;
            lua.load(&bytes).set_name(format!("{name}/{file}")).exec()?;
            Ok(true)
        })?,
    )?;
    lua.load(
        "WC.Travel.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end",
    )
    .exec()?;
    Ok(lua)
}

/// Runtime with real `Background.lua`, `Arrow.lua`, `Travel.lua`, `Walk.lua`, and `Plan.lua`.
pub fn plan_replay_runtime(checkout: &Path, fps: f64) -> Result<Lua> {
    let lua = places::lua_runtime()?;
    install_kept(&lua, checkout)?;
    lua.load(ARROW_STAND_IN).set_name("ARROW_STAND_IN").exec()?;
    lua.globals().set("FPS", fps)?;
    let addon = checkout.join("addon");
    for f in ["TravelData.lua", "Travel.lua", "Plan.lua", "Walk.lua"] {
        let p = addon.join("WowCompanion_Travel").join(f);
        let bytes = std::fs::read(&p)?;
        lua.load(&bytes).set_name(f).exec()?;
    }
    let arrow_bytes = std::fs::read(addon.join("WowCompanion_Nav").join("Arrow.lua"))?;
    lua.load(&arrow_bytes).set_name("Arrow.lua").exec()?;
    lua.load("WC.Kept = function() return {} end").exec()?;
    let bg_bytes = std::fs::read(addon.join("WowCompanion").join("Background.lua"))?;
    lua.load(&bg_bytes).set_name("Background.lua").exec()?;

    let root_has = addon.clone();
    let root_load = addon.clone();
    lua.globals().set(
        "RS_HAS",
        lua.create_function(move |_, name: String| Ok(root_has.join(&name).is_dir()))?,
    )?;
    lua.globals().set(
        "RS_LOAD",
        lua.create_function(move |lua, name: String| {
            let folder = root_load.join(&name);
            let mut entries: Vec<_> = std::fs::read_dir(&folder)
                .map_err(mlua::Error::external)?
                .filter_map(|e| e.ok())
                .map(|e| e.path())
                .filter(|p| p.extension().is_some_and(|e| e == "lua"))
                .collect();
            entries.sort();
            for p in entries {
                let bytes = std::fs::read(&p).map_err(mlua::Error::external)?;
                let label = format!("{name}/{}", p.file_name().unwrap().to_string_lossy());
                lua.load(&bytes).set_name(label).exec()?;
            }
            Ok(true)
        })?,
    )?;
    lua.load(
        r##"
local T = WC.Travel
function UnitGUID(unit) assert(unit == "player") return "Player-1-00000001" end
function C_AddOns.IsAddOnLoadable(n, character, demandLoaded)
    assert(character == UnitGUID("player") and demandLoaded)
    return RS_HAS(n)
end
T.Game.LoadAddOn = function(n) return RS_LOAD(n) end
T.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end
date = os.date
WC.Problem = error
-- (the instruction clock's milliseconds, places::lua_runtime's WORK_MS: a frame's work, then the wall waits a frame)
local wall, frameWork = 0, 0
function debugprofilestop() return wall + WORK_MS() - frameWork end
function GetTimePreciseSec() return debugprofilestop() / 1000 end
function NEXT_FRAME()
    wall = math.max(wall + 1000 / FPS, debugprofilestop())
    frameWork = WORK_MS()
end
Harvest = { Height = function(done)
    if Player.busy and Player.busy > 0 then Player.busy = Player.busy - 1 return false, "busy" end
    done(Player.z, Player.ze)
    return true
end }
function WC.Arrow.Jumps() return JUMPS and #JUMPS > 0 and JUMPS or nil end
function UnitFactionGroup() return Player.side end
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
"##,
    )
    .exec()?;
    Ok(lua)
}

/// Client `C_Map` origin/size/art constants and `HarvestChecklist.Places` reader helper (build 71346).
pub const PLAN_REPLAY_READER: &str = r##"
local P = HarvestChecklist.Places
maps={
 [1454]={1,2176,2273.8771972656,-3680.6010742188,1402.6044921875,935.41662597656},
 [1458]={0,2163,1877.9453125,873.19262695312,959.375,640.10412597656},
 [1449]={1,2184,-5966.6665039062,533.33331298828,3699.9997558594,2466.6665039062},
 [1416]={0,2133,1500,783.33331298828,2800,1866.6666259766},
 [1451]={1,2177,-5958.333984375,2537.5,3483.333984375,2322.916015625}}
function surfaces(f,id,map,service,art,confirmed)
    local c,a,x,y,w,h=unpack(maps[map])
    return P.Surfaces(f,id,map,c,art or a,service,x,y,{w=w,h=h},nil,nil,confirmed)
end
function reader()
    local f, scope, inside = P.Facts()
    local kinds={instance=true}
    for _,k in ipairs(P.KINDS) do kinds[k]=true end
    local function take(r,t)
        if r.kind=="session" then
            if r.start=="login" or r.start=="reload" or not scope then scope=r.time end
            inside=r.instance and r.instance~="none"
        elseif r.kind=="instance" then inside=r.type and r.type~="none" end
        if inside then r.map=nil end
        P.Add(f,r,t,scope,45)
    end
    return f,function(ch) HarvestChecklist.Records.Reader(ch,kinds)(take) end
end
"##;
