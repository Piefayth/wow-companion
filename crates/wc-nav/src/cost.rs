//! What a walk on the packed walking maps costs the game: the parts it loads, the pieces it inflates, the longest
//! piece of work that cannot be cut, the longest slice, and the Lua heap it leaves (`wc-nav cost`).
use anyhow::Result;
use mlua::{Function, Lua, Table};
use std::sync::{Arc, Mutex};
use std::path::Path;

use std::time::Instant;

use crate::places;

/// The game's slice of a frame for background work, the ms the walk's steps are cut to: the `WC.SLICE` that `addon`'s
/// `Background.lua` (its owner) has set once it has run, over a frame that does nothing.
pub fn slice_ms(addon: &Path) -> Result<f64> {
    let lua = Lua::new();
    lua.load(
        "WC = { Kept = function() return {} end }
         function CreateFrame() return { Hide = function() end, SetScript = function() end } end",
    )
    .exec()?;
    let background = std::fs::read(addon.join("WowCompanion/Background.lua"))?;
    lua.load(&background).set_name("Background.lua").exec()?;
    Ok(lua.globals().get::<Table>("WC")?.get("SLICE")?)
}

#[derive(Default, Debug, Clone)]
pub struct Cost {
    pub seconds: Option<f64>,
    pub reason: Option<String>,
    pub steps: usize,
    pub worst_step_ms: f64,
    pub total_ms: f64,
    pub loads: usize,
    pub load_ms: f64,
    pub worst_load_ms: f64,
    pub load_bytes: usize,
    pub inflates: usize,
    pub inflate_ms: f64,
    pub worst_inflate_ms: f64,
    /// the Lua heap after the walk and a full collection: what the read maps hold
    pub heap_mb: f64,
    /// where steps ran past twice their slice (Lua's places, innermost first), by samples, most first
    pub past: Vec<(String, usize)>,
}

/// The loads and inflates of the walk running.
#[derive(Default)]
pub struct Ops {
    loads: usize,
    load_ms: f64,
    worst_load_ms: f64,
    load_bytes: usize,
    inflates: usize,
    inflate_ms: f64,
    worst_inflate_ms: f64,
}

/// Walk.lua alone (`addon`'s own, so another version's maps are read by their own reader) over the walking-map addons
/// in `addon` as the game loads them, each part's load and each piece's inflate timed (wall clock).
pub fn runtime(addon: &Path) -> Result<(Lua, Arc<Mutex<Ops>>)> {
    let lua = places::lua_runtime()?;
    // Background's slice (WC.Slice), each step's own: walk() runs every step as a slice of its own
    lua.load("WC = { Travel = {} } InCombatLockdown = function() return false end function WC.Slice() return SLICE_START end function WC.Saved(_, g) _G[g] = _G[g] or {} end function WC.Stacked(_, e) return e end")
        .exec()?;
    // every coroutine sampled every SAMPLE instructions while a step runs past its slice: where work that is not cut
    // runs (PAST[where] = samples)
    lua.load(
        r#"
        PAST, PAST_AT = {}, math.huge
        local function sample()
            if CLOCK_MS() <= PAST_AT then return end
            local at = {}
            for level = 2, 4 do
                local i = debug.getinfo(level, "Sl")
                if not i then break end
                at[#at + 1] = i.short_src .. ":" .. i.currentline
            end
            local k = table.concat(at, " < ")
            PAST[k] = (PAST[k] or 0) + 1
        end
        local create = coroutine.create
        coroutine.create = function(f)
            local co = create(f)
            debug.sethook(co, sample, "", 1000)
            return co
        end
        "#,
    )
    .exec()?;
    let walk = std::fs::read(addon.join("WowCompanion_Travel/Walk.lua"))?;
    lua.load(&walk).set_name("Walk.lua").exec()?;
    let ops = Arc::new(Mutex::new(Ops::default()));
    let game: Table = lua.load("return WC.Travel.Game").eval()?;
    let has = addon.to_path_buf();
    game.set("CanLoad", lua.create_function(move |_, n: String| Ok(has.join(&n).is_dir()))?)?;
    let (root, o) = (addon.to_path_buf(), ops.clone());
    game.set(
        "LoadAddOn",
        lua.create_function(move |lua, n: String| {
            let mut files: Vec<_> = std::fs::read_dir(root.join(&n))
                .map_err(mlua::Error::external)?
                .filter_map(|e| e.ok().map(|e| e.path()))
                .filter(|p| p.extension().is_some_and(|e| e == "lua"))
                .collect();
            files.sort();
            let bytes: Vec<Vec<u8>> = files.iter().map(std::fs::read).collect::<std::io::Result<_>>().map_err(mlua::Error::external)?;
            let t0 = Instant::now();
            for b in &bytes {
                lua.load(b).exec()?;
            }
            let ms = t0.elapsed().as_secs_f64() * 1e3;
            let mut o = o.lock().unwrap();
            o.loads += 1;
            o.load_ms += ms;
            o.worst_load_ms = o.worst_load_ms.max(ms);
            o.load_bytes += bytes.iter().map(Vec::len).sum::<usize>();
            Ok(true)
        })?,
    )?;
    let inflate: Function = lua
        .load("return function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end")
        .eval()?;
    let o = ops.clone();
    game.set(
        "Inflate",
        lua.create_function(move |_, s: mlua::Value| {
            let t0 = Instant::now();
            let out: mlua::Value = inflate.call(s)?;
            let ms = t0.elapsed().as_secs_f64() * 1e3;
            let mut o = o.lock().unwrap();
            o.inflates += 1;
            o.inflate_ms += ms;
            o.worst_inflate_ms = o.worst_inflate_ms.max(ms);
            Ok(out)
        })?,
    )?;
    let start = Instant::now();
    lua.globals().set("CLOCK_MS", lua.create_function(move |_, ()| Ok(start.elapsed().as_secs_f64() * 1e3))?)?;
    Ok((lua, ops))
}

/// One walk on map `c` from (ax, ay, az) to (bx, by, bz) in `lua` (Walk.lua's T.WalkFrom, the level policy), each step
/// a slice of its own (Background's) cut at `slice` ms of wall clock as the game cuts it.
pub fn walk(lua: &Lua, ops: &Arc<Mutex<Ops>>, slice: f64, c: u32, from: (f64, f64, f64), to: (f64, f64, f64)) -> Result<Cost> {
    *ops.lock().unwrap() = Ops::default();
    let run: Function = lua
        .load(
            r#"
            return function(c, ax, ay, az, bx, by, bz, slice)
                PAST = {}
                local job = WC.Travel.WalkFrom({c=c,x=ax,y=ay,z=az}, {run=7,swim=4.72}).To({c=c,x=bx,y=by,z=bz})
                local worst, total, steps = 0, 0, 0
                while true do
                    local t0 = CLOCK_MS()
                    local stop = t0 + slice
                    SLICE_START, PAST_AT = t0, stop + slice
                    local done = job.Step(function() return CLOCK_MS() < stop end)
                    SLICE_START, PAST_AT = nil, math.huge
                    local dt = CLOCK_MS() - t0
                    steps, total = steps + 1, total + dt
                    if dt > worst then worst = dt end
                    if done then break end
                end
                return job.seconds, job.reason, steps, worst, total
            end
            "#,
        )
        .eval()?;
    let (seconds, reason, steps, worst, total): (Option<f64>, Option<String>, usize, f64, f64) =
        run.call((c, from.0, from.1, from.2, to.0, to.1, to.2, slice))?;
    let mut past: Vec<(String, usize)> = lua.globals().get::<Table>("PAST")?.pairs::<String, usize>().collect::<mlua::Result<_>>()?;
    past.sort_by(|a, b| b.1.cmp(&a.1));
    lua.gc_collect()?;
    lua.gc_collect()?;
    let o = ops.lock().unwrap();
    Ok(Cost {
        seconds,
        reason,
        steps,
        worst_step_ms: worst,
        total_ms: total,
        loads: o.loads,
        load_ms: o.load_ms,
        worst_load_ms: o.worst_load_ms,
        load_bytes: o.load_bytes,
        inflates: o.inflates,
        inflate_ms: o.inflate_ms,
        worst_inflate_ms: o.worst_inflate_ms,
        heap_mb: lua.used_memory() as f64 / (1024.0 * 1024.0),
        past,
    })
}
