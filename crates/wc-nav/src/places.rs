//! Shipped travel stops and their contacts on final walk tiles via embedded Lua 5.1 (`mlua`).
//! Embedded Lua 5.1 client runtime and fixed travel contact resolution.
use anyhow::{Context, Result, ensure};
use base64::{Engine as _, engine::general_purpose::STANDARD as B64};
use flate2::{Compression, read::ZlibDecoder, write::ZlibEncoder};
use mlua::{Function, Lua, Table, Value};
use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::path::Path;

pub const CLIENT_SHIM: &str = r##"
local info = debug.getinfo
function debugstack(level)
    local at = info((level or 1) + 1, "Sl")
    return at and (at.short_src .. ":" .. at.currentline) or ""
end
strlen, strsub, strfind, strmatch, strlower, strupper, strrep, format, gsub, strbyte, strchar =
    string.len, string.sub, string.find, string.match, string.lower, string.upper, string.rep,
    string.format, string.gsub, string.byte, string.char
function string.trim(s, chars)
    s = tostring(s or "")
    if not chars then return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
    local esc = chars:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
    return (s:gsub("^[" .. esc .. "]+", ""):gsub("[" .. esc .. "]+$", ""))
end
strtrim = string.trim
tinsert, tremove, wipe = table.insert, table.remove, function(t) for k in pairs(t) do t[k] = nil end return t end
table.wipe = wipe
function table.create() return {} end
function table.count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
function table.isempty(t) return next(t) == nil end
function math.clamp(v, lo, hi)
    if v > hi then return hi elseif v < lo then return lo end
    return v
end
function math.saturate(v) return math.clamp(v, 0, 1) end
function math.lerp(a, b, t) return (1 - t) * a + t * b end
function math.sign(v) return v > 0 and 1 or (v < 0 and -1 or 0) end
function Mixin(o, ...)
    for i = 1, select("#", ...) do
        local m = select(i, ...)
        if type(m) == "table" then
            for k, v in pairs(m) do o[k] = v end
        end
    end
    return o
end
function CreateFromMixins(...) return Mixin({}, ...) end
floor, ceil, abs, min, max, mod = math.floor, math.ceil, math.abs, math.min, math.max, math.fmod
Enum = Enum or { CompressionMethod = { Zlib = 1 } }
"##;

const CBOR_LUA: &str = concat!(
    include_str!("../../wowsim-core/src/cbor.lua"),
    "\nC_EncodingUtil.SerializeCBOR = serialize\nC_EncodingUtil.DeserializeCBOR = decode\n",
);

pub fn inflate_b64_zlib(s: &str) -> Result<Vec<u8>> {
    let raw = B64.decode(s.as_bytes()).context("base64 decode")?;
    let mut dec = ZlibDecoder::new(raw.as_slice());
    let mut out = Vec::new();
    dec.read_to_end(&mut out).context("zlib decompress")?;
    Ok(out)
}

/// Instructions a millisecond of the instruction clock: the latency gate's frozen calibration (tools/work_budget.py's
/// INSTR_PER_MS, 1 << 17), so the harness's milliseconds are the VM's work, the same on every run and machine.
pub const INSTR_PER_MS: f64 = (1u64 << 17) as f64;
/// Instructions between two ticks of the clock's hook: its resolution (2^-7 ms), a power of two as INSTR_PER_MS is.
const CLOCK_STEP: u32 = 1 << 10;

/// Create a fresh Lua 5.1 runtime with WoW client globals, fast native `bit` library,
/// `C_EncodingUtil` (`DecodeBase64`, `DecompressString`), and `WORK_MS()`: the instruction clock, every thread's
/// instructions as milliseconds (INSTR_PER_MS).
pub fn lua_runtime() -> Result<Lua> {
    let lua = unsafe { Lua::unsafe_new() };
    let ticks = std::sync::Arc::new(std::sync::atomic::AtomicU64::new(0));
    let hook = ticks.clone();
    lua.set_global_hook(mlua::HookTriggers::new().every_nth_instruction(CLOCK_STEP), move |_, _| {
        hook.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        Ok(mlua::VmState::Continue)
    })?;
    let g = lua.globals();

    // Native 32-bit `bit` table (exact Lua 5.1 / WoW bitlib semantics)
    let bit = lua.create_table()?;
    bit.set(
        "band",
        lua.create_function(|_, args: mlua::Variadic<i64>| {
            let mut acc = 0xFFFF_FFFFu32;
            for v in args {
                acc &= v as u32;
            }
            Ok(acc)
        })?,
    )?;
    bit.set(
        "bor",
        lua.create_function(|_, args: mlua::Variadic<i64>| {
            let mut acc = 0u32;
            for v in args {
                acc |= v as u32;
            }
            Ok(acc)
        })?,
    )?;
    bit.set(
        "bxor",
        lua.create_function(|_, args: mlua::Variadic<i64>| {
            let mut acc = 0u32;
            for v in args {
                acc ^= v as u32;
            }
            Ok(acc)
        })?,
    )?;
    bit.set(
        "bnot",
        lua.create_function(|_, a: i64| Ok(!(a as u32)))?,
    )?;
    bit.set(
        "lshift",
        lua.create_function(|_, (a, n): (i64, i64)| {
            let v = a as u32;
            Ok(if n < 0 || n >= 32 { 0u32 } else { v << (n as u32) })
        })?,
    )?;
    bit.set(
        "rshift",
        lua.create_function(|_, (a, n): (i64, i64)| {
            let v = a as u32;
            Ok(if n < 0 || n >= 32 { 0u32 } else { v >> (n as u32) })
        })?,
    )?;
    bit.set(
        "arshift",
        lua.create_function(|_, (a, n): (i64, i64)| {
            let v = a as i32;
            let res = if n < 0 || n >= 32 {
                if v < 0 { -1i32 } else { 0i32 }
            } else {
                v >> (n as u32)
            };
            Ok(res as u32)
        })?,
    )?;
    g.set("bit", bit)?;

    // C_EncodingUtil (EncodeBase64, DecodeBase64, CompressString, DecompressString, Serialize/DeserializeCBOR)
    let enc = lua.create_table()?;
    enc.set(
        "EncodeBase64",
        lua.create_function(|lua, s: mlua::String| {
            lua.create_string(B64.encode(s.as_bytes()))
        })?,
    )?;
    enc.set(
        "DecodeBase64",
        lua.create_function(|lua, s: mlua::String| {
            let raw = B64
                .decode(s.as_bytes())
                .map_err(|e| mlua::Error::external(e))?;
            lua.create_string(&raw)
        })?,
    )?;
    enc.set(
        "CompressString",
        lua.create_function(|lua, (s, _method): (mlua::String, Option<i32>)| {
            let mut enc = ZlibEncoder::new(Vec::new(), Compression::default());
            enc.write_all(s.as_bytes().as_ref())
                .map_err(|e| mlua::Error::external(e))?;
            let out = enc.finish().map_err(|e| mlua::Error::external(e))?;
            lua.create_string(&out)
        })?,
    )?;
    enc.set(
        "DecompressString",
        lua.create_function(|lua, (s, _method): (mlua::String, Option<i32>)| {
            let bytes = s.as_bytes();
            let mut dec = ZlibDecoder::new(bytes.as_ref());
            let mut out = Vec::new();
            dec.read_to_end(&mut out)
                .map_err(|e| mlua::Error::external(e))?;
            lua.create_string(&out)
        })?,
    )?;
    g.set("C_EncodingUtil", enc)?;

    g.set(
        "WORK_MS",
        lua.create_function(move |_, ()| {
            Ok((ticks.load(std::sync::atomic::Ordering::Relaxed) * CLOCK_STEP as u64) as f64 / INSTR_PER_MS)
        })?,
    )?;

    lua.load(CLIENT_SHIM).exec()?;
    lua.load(CBOR_LUA).set_name("cbor.lua").exec()?;
    Ok(lua)
}

/// Create a Lua 5.1 runtime with `TravelData.lua`, `Travel.lua`, and `Walk.lua` loaded.
pub fn walker(checkout: &Path, addon_root: Option<&Path>) -> Result<Lua> {
    let lua = lua_runtime()?;
    // (no runner: no slice of Background's, each caller its own deadline)
    lua.load("WC = {} function WC.Slice() end function WC.Saved(_, g) _G[g] = _G[g] or {} end function WC.Stacked(_, e) return e end").exec()?;
    let tdir = checkout.join("addon").join("WowCompanion_Travel");
    for name in ["TravelData", "Travel", "Walk"] {
        let p = tdir.join(format!("{name}.lua"));
        let bytes = std::fs::read(&p).with_context(|| format!("read {}", p.display()))?;
        lua.load(&bytes)
            .set_name(format!("{name}.lua"))
            .exec()
            .with_context(|| format!("exec {name}.lua"))?;
    }
    lua.load(
        "WC.Travel.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end",
    )
    .exec()?;

    if let Some(root) = addon_root {
        let root_has = root.to_path_buf();
        let root_load = root.to_path_buf();
        let game: Table = lua.load("return WC.Travel.Game").eval()?;
        game.set(
            "CanLoad",
            lua.create_function(move |_, name: String| {
                Ok(root_has.join(&name).join("Tiles.lua").is_file())
            })?,
        )?;
        game.set(
            "LoadAddOn",
            lua.create_function(move |lua, name: String| {
                let p = root_load.join(&name).join("Tiles.lua");
                let bytes = std::fs::read(&p).map_err(mlua::Error::external)?;
                lua.load(&bytes).set_name(format!("{name}/Tiles.lua")).exec()?;
                Ok(true)
            })?,
        )?;
    }
    Ok(lua)
}

/// All shipped travel stops on `map_id`: `(pid, x, y, z)`.
pub fn travel_stops(lua: &Lua, map_id: u32) -> Result<Vec<(String, f64, f64, Option<f64>)>> {
    let d: Table = lua.load("return WC.Travel.Data").eval()?;
    let mut out = Vec::new();

    let read_opt_f64 = |t: &Table, key: &str| -> Result<Option<f64>> {
        match t.get::<Value>(key)? {
            Value::Nil => Ok(None),
            Value::Integer(i) => Ok(Some(i as f64)),
            Value::Number(f) => Ok(Some(f)),
            _ => Ok(None),
        }
    };

    // Nodes
    let nodes: Table = d.get("nodes")?;
    let mut node_ids: Vec<i64> = Vec::new();
    for pair in nodes.pairs::<i64, Table>() {
        let (k, _) = pair?;
        node_ids.push(k);
    }
    node_ids.sort_unstable();
    for n in node_ids {
        let node: Table = nodes.get(n)?;
        if node.get::<i64>("c")? == map_id as i64 {
            out.push((
                format!("n{n}"),
                node.get::<f64>("x")?,
                node.get::<f64>("y")?,
                read_opt_f64(&node, "z")?,
            ));
        }
    }

    // Transports, transfers, passages
    for (prefix, tbl_name, field) in [
        ("t", "transports", "docks"),
        ("l", "transfers", "stops"),
        ("p", "passages", "stops"),
    ] {
        let links: Table = d.get(tbl_name)?;
        let mut link_ids: Vec<i64> = Vec::new();
        for pair in links.pairs::<i64, Table>() {
            let (k, _) = pair?;
            link_ids.push(k);
        }
        link_ids.sort_unstable();
        for ident in link_ids {
            let link: Table = links.get(ident)?;
            let stops_val: Value = link.get(field)?;
            let Value::Table(stops) = stops_val else {
                continue;
            };
            let mut stop_ids: Vec<i64> = Vec::new();
            for pair in stops.pairs::<i64, Table>() {
                let (k, _) = pair?;
                stop_ids.push(k);
            }
            stop_ids.sort_unstable();
            for i in stop_ids {
                let stop: Table = stops.get(i)?;
                if stop.get::<i64>("c")? == map_id as i64 {
                    out.push((
                        format!("{prefix}{ident}.{i}"),
                        stop.get::<f64>("x")?,
                        stop.get::<f64>("y")?,
                        read_opt_f64(&stop, "z")?,
                    ));
                }
            }
        }
    }
    Ok(out)
}

/// Seed coordinates `(x, y, z)` for `map_id` from shipped `TravelData.lua` + `Travel.lua`.
pub fn seeds(checkout: &Path, map_id: u32) -> Result<Vec<(f64, f64, f64)>> {
    let lua = walker(checkout, None)?;
    let stops = travel_stops(&lua, map_id)?;
    Ok(stops
        .into_iter()
        .filter_map(|(_, x, y, z)| z.map(|zv| (x, y, zv)))
        .collect())
}

pub type PlaceContacts = BTreeMap<String, (f64, f64, Option<f64>, Vec<u32>)>;

/// Resolve fixed travel stops on `map_id` via `WC.Travel.Locate` in `Walk.lua`.
pub fn contacts(lua: &Lua, map_id: u32) -> Result<PlaceContacts> {
    let places_is_nil: bool = lua
        .load(format!("return WC.Travel.Maps[{map_id}].places == nil"))
        .eval()?;
    ensure!(places_is_nil, "WC.Travel.Maps[{map_id}].places must be nil before contacts()");

    let locate: Function = lua
        .load(
            r#"
            return function(c, x, y, z)
                local T, hold = WC.Travel, {}
                while not T.Load(c, x, y, hold) do end
                local at, why = T.Locate(c, x, y, z)
                if at then return hold[c * 4096 + at.a].pc[at.p] end
                assert(why == "nowhere" or why == "floors", tostring(why))
                return nil
            end
            "#,
        )
        .eval()?;

    let mut result = BTreeMap::new();
    for (pid, x, y, z) in travel_stops(lua, map_id)? {
        let comp: Option<u32> = locate.call((map_id, x, y, z))?;
        let comps = match comp {
            Some(c) => vec![c],
            None => Vec::new(),
        };
        result.insert(pid, (x, y, z, comps));
    }
    Ok(result)
}
