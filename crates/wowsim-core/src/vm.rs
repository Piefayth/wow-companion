use crate::{
    api,
    assets::Assets,
    tree::{NodeId, Tree},
};
use mlua::{Function, IntoLuaMulti, Lua, LuaOptions, LuaSerdeExt, Result, StdLib, Table};
use std::time::Instant;

/// Mark simulator code at its loading boundary, before it creates closures.
pub fn host(lua: &Lua, name: &str, source: &str) -> Result<Function> {
    unsafe extern "C-unwind" {
        fn wowsim_host(state: *mut mlua::ffi::lua_State) -> std::ffi::c_int;
    }
    // SAFETY: count.h defines a lua_CFunction in the same VM as mlua.
    let mark = unsafe { lua.create_c_function(wowsim_host)? };
    mark.call(lua.load(source).set_name(name).into_function()?)
}

pub struct Simulator {
    pub lua: Lua,
}
impl Simulator {
    /// Only run trusted local addon code. The Lua 5.1 debug library exposes VM internals.
    pub fn new(tree: Tree, assets: Assets, items: &[serde_json::Value]) -> Result<Self> {
        // SAFETY: this simulator runs trusted scripts and never loads native modules.
        let lua = unsafe {
            Lua::unsafe_new_with(
                StdLib::TABLE | StdLib::MATH | StdLib::STRING | StdLib::DEBUG | StdLib::OS,
                LuaOptions::default(),
            )
        };
        crate::alloc::install(&lua)?;
        let g = lua.globals();
        g.set("date", g.get::<Table>("os")?.get::<Function>("date")?)?;
        for name in ["os", "dofile", "loadfile", "loadlib"] {
            g.set(name, mlua::Value::Nil)?
        }
        let maps = lua.create_table()?;
        for (&id, m) in &tree.world.maps {
            let record = lua.create_table()?;
            record.set("mapID", id)?;
            record.set("mapType", m.kind)?;
            record.set("name", m.name.as_str())?;
            record.set("parentMapID", m.parent)?;
            if let Some((instance, bounds)) = m.bounds {
                record.set("instance", instance)?;
                for (k, v) in ["left", "right", "bottom", "top"].into_iter().zip(bounds) {
                    record.set(k, v)?
                }
            }
            maps.set(id, record)?;
        }
        g.set(
            "PlayerPosition",
            lua.create_function(|l, ()| Ok(l.app_data_ref::<Tree>().unwrap().world.position))?,
        )?;
        lua.set_app_data(tree);
        lua.set_app_data(assets);
        let start = Instant::now();
        // Frozen Lua 5.1 instruction clock calibration shared with tools/work_budget.py (1 << 17 instr/ms).
        g.set(
            "WOWSIM_WALL_MS",
            lua.create_function(move |_, ()| {
                crate::record::nondet("wowsim-core.wall_ms");
                Ok(start.elapsed().as_secs_f64() * 1000.)
            })?,
        )?;
        host(
            &lua,
            "@clock.lua",
            "debug.counter() local instr = debug.instructions function debugprofilestop() return instr() / 131072 end",
        )?
        .call::<()>(())?;
        g.set(
            "InCombatLockdown",
            lua.create_function(|l, ()| Ok(l.app_data_ref::<Tree>().unwrap().world.combat))?,
        )?;
        g.set(
            "IsHardwareEvent",
            lua.create_function(|l, ()| Ok(l.app_data_ref::<Tree>().unwrap().world.hardware))?,
        )?;
        g.set(
            "GetCursorPosition",
            lua.create_function(|l, ()| {
                let t = l.app_data_ref::<Tree>().unwrap();
                Ok(t.world
                    .cursor
                    .map(|a| a / t.pixel_ratio)
                    .into_iter()
                    .collect::<mlua::Variadic<_>>())
            })?,
        )?;
        let bit = lua.create_table()?;
        for (name, op) in [
            ("band", 0),
            ("bor", 1),
            ("bxor", 2),
            ("bnot", 3),
            ("lshift", 4),
            ("rshift", 5),
            ("arshift", 6),
        ] {
            bit.set(
                name,
                lua.create_function(move |_, (n, rest): (i64, mlua::Variadic<i64>)| {
                    let n = n as u32;
                    let shift = rest.first().copied().unwrap_or_default() as u32;
                    Ok(match op {
                        0 => rest.iter().fold(n, |a, b| a & *b as u32),
                        1 => rest.iter().fold(n, |a, b| a | *b as u32),
                        2 => rest.iter().fold(n, |a, b| a ^ *b as u32),
                        3 => !n,
                        4 => n.wrapping_shl(shift),
                        5 => n.wrapping_shr(shift),
                        _ => (n as i32).wrapping_shr(shift) as u32,
                    })
                })?,
            )?;
        }
        g.set("bit", bit)?;
        install_encoding(&lua)?;
        let methods = api::install(&lua)?;
        let secure = host(&lua, "@secure.lua", include_str!("secure.lua"))?;
        let dispatch: Table =
            host(&lua, "@widgets.lua", include_str!("widgets.lua"))?.call((methods.clone(), secure))?;
        g.set("FIRE", dispatch.get::<Function>("event")?)?;
        g.set("TRIGGER", dispatch.get::<Function>("trigger")?)?;
        g.set(
            "GetMouseFocus",
            lua.create_function(|l, ()| Ok(l.app_data_ref::<Tree>().unwrap().world.hover))?,
        )?;
        g.set(
            "GetPhysicalScreenSize",
            lua.create_function(|l, ()| {
                let t = l.app_data_ref::<Tree>().unwrap();
                let [w, h] = t[t.root()].spec().size;
                Ok((w, h))
            })?,
        )?;
        // The one combat and taint model (security.lua): over the widgets at once, over the
        // Blizzard stand-ins once they exist (`guard`); boot arms it before the first addon.
        let protect: Function = methods.get("Protect")?;
        methods.raw_remove("Protect")?;
        let explicit = lua.create_function(|l, ()| {
            let t = l.app_data_ref::<Tree>().unwrap();
            Ok(t.nodes.iter().filter(|(_, n)| n.protected).map(|(id, _)| id).collect::<Vec<_>>())
        })?;
        let model: Table = host(&lua, "@security.lua", include_str!("security.lua"))?
            .call((methods, explicit, protect, api_rows(&lua)?))?;
        dispatch.set("secure", model.get::<Function>("arm")?)?;
        dispatch.set("combat", model.get::<Function>("combat")?)?;
        lua.set_named_registry_value("dispatch", dispatch)?;
        host(&lua, "@world.lua", include_str!("world.lua"))?.call::<()>(maps)?;
        host(&lua, "@inventory.lua", include_str!("inventory.lua"))?
            .call::<()>(lua.to_value(items)?)?;
        host(&lua, "@menu.lua", include_str!("menu.lua"))?.call::<()>(())?;
        model.get::<Function>("guard")?.call::<()>(())?;
        g.get::<Table>("C_Texture")?.set(
            "GetAtlasInfo",
            lua.create_function(|l, k: String| {
                let assets = l.app_data_ref::<Assets>().unwrap();
                let Some(p) = assets.get(&k) else {
                    return Ok(None);
                };
                let info = l.create_table()?;
                info.set("width", p.width())?;
                info.set("height", p.height())?;
                info.set("file", k)?;
                for (key, value) in [
                    ("leftTexCoord", 0),
                    ("rightTexCoord", 1),
                    ("topTexCoord", 0),
                    ("bottomTexCoord", 1),
                ] {
                    info.set(key, value)?
                }
                Ok(Some(info))
            })?,
        )?;
        Ok(Self { lua })
    }
    fn dispatch(&self, name: &str, args: impl IntoLuaMulti) -> Result<()> {
        self.lua
            .named_registry_value::<Table>("dispatch")?
            .get::<Function>(name)?
            .call(args)
    }
    pub fn event(&self, event: &str, args: impl IntoLuaMulti) -> Result<()> {
        self.dispatch("event", (event, args))
    }
    pub fn tick(&self, dt: f64) -> Result<()> {
        self.dispatch("tick", dt)?;
        self.lua.app_data_mut::<Tree>().unwrap().solve();
        Ok(())
    }
    pub fn combat(&self, active: bool) -> Result<()> {
        self.lua.app_data_mut::<Tree>().unwrap().world.combat = active;
        self.dispatch("combat", ())?;
        self.event(
            if active {
                "PLAYER_REGEN_DISABLED"
            } else {
                "PLAYER_REGEN_ENABLED"
            },
            (),
        )
    }
    pub fn pointer(&self, x: f32, y: f32) -> Result<Option<NodeId>> {
        let (old, id) = {
            let mut t = self.lua.app_data_mut::<Tree>().unwrap();
            let id = t.hit(x, y);
            t.world.cursor = [x, y];
            (std::mem::replace(&mut t.world.hover, id), id)
        };
        if old != id {
            if let Some(i) = old {
                self.dispatch("trigger", (i, "OnLeave"))?
            }
            if let Some(i) = id {
                self.dispatch("trigger", (i, "OnEnter"))?
            }
        }
        Ok(id)
    }

    fn hardware(&self, name: &str, args: impl IntoLuaMulti) -> Result<()> {
        self.lua.app_data_mut::<Tree>().unwrap().world.hardware = true;
        let result = self.dispatch(name, args);
        self.lua.app_data_mut::<Tree>().unwrap().world.hardware = false;
        result
    }
    pub fn mouse(&self, x: f32, y: f32, button: &str, action: &str, delta: i32) -> Result<()> {
        let id = self.pointer(x, y)?;
        self.hardware("mouse", (id, action, button, delta))
    }
    pub fn click(&self, x: f32, y: f32, button: &str) -> Result<()> {
        self.mouse(x, y, button, "down", 0)?;
        self.mouse(x, y, button, "up", 0)
    }
    pub fn key(&self, key: &str, text: &str) -> Result<()> {
        self.hardware("keyboard", (key.to_uppercase(), text))
    }
    pub fn pad(&self, button: &str, down: bool) -> Result<()> {
        let f = self.lua.globals().get::<NodeId>(button)?;
        self.hardware("click", (f, "LeftButton", down))
    }
}

fn install_encoding(l: &Lua) -> Result<()> {
    use base64::{Engine, engine::general_purpose::STANDARD};
    use flate2::{Compression, read::*};
    use std::io::Read;
    let api: Table = host(
        l,
        "@cbor.lua",
        concat!(
            include_str!("cbor.lua"),
            "\nreturn {SerializeCBOR=serialize,DeserializeCBOR=decode}"
        ),
    )?
    .call(())?;
    api.set(
        "EncodeBase64",
        l.create_function(|_, v: mlua::String| Ok(STANDARD.encode(v.as_bytes())))?,
    )?;
    api.set(
        "DecodeBase64",
        l.create_function(|l, v: mlua::String| {
            l.create_string(
                STANDARD
                    .decode(v.as_bytes())
                    .map_err(mlua::Error::external)?,
            )
        })?,
    )?;
    for encode in [true, false] {
        api.set(
            if encode {
                "CompressString"
            } else {
                "DecompressString"
            },
            l.create_function(move |l, (v, kind): (mlua::String, u8)| {
                let input = v.as_bytes();
                let bytes = &*input;
                let c = Compression::fast();
                let mut reader: Box<dyn Read> = match (encode, kind) {
                    (true, 0) => Box::new(DeflateEncoder::new(bytes, c)),
                    (true, 1) => Box::new(ZlibEncoder::new(bytes, c)),
                    (true, 2) => Box::new(GzEncoder::new(bytes, c)),
                    (false, 0) => Box::new(DeflateDecoder::new(bytes)),
                    (false, 1) => Box::new(ZlibDecoder::new(bytes)),
                    (false, 2) => Box::new(GzDecoder::new(bytes)),
                    _ => return Err(mlua::Error::runtime("unknown compression")),
                };
                let mut out = vec![];
                reader.read_to_end(&mut out)?;
                l.create_string(out)
            })?,
        )?;
    }
    l.globals().set("C_EncodingUtil", api)
}

/// docs/api-surface.tsv's rows in the tiers security.lua reads: protected and nocombat.
fn api_rows(lua: &Lua) -> Result<Table> {
    let rows = lua.create_table()?;
    for line in include_str!("../../../docs/api-surface.tsv").lines().skip(1) {
        let cols: Vec<&str> = line.split('\t').collect();
        if cols.len() > 7 && (cols[1] == "protected" || cols[1] == "nocombat") {
            let row = lua.create_table()?;
            row.set("name", cols[0])?;
            row.set("tier", cols[1])?;
            row.set("conditions", cols[3])?;
            row.set("ours", cols[7])?;
            rows.push(row)?;
        }
    }
    Ok(rows)
}

#[cfg(test)]
mod tests {
    use mlua::Lua;

    // What a workload allocates after a collection, with collection stopped, in a
    // VM that first made calls `deep` deep, a concatenation `long` characters
    // long, `strings` strings and `objects` tables, all dropped.
    fn grown(deep: u32, long: u32, strings: u32, objects: u32) -> f64 {
        let lua = Lua::new();
        lua.load(
            r#"
            function deep(n) local a, b, c, d, e, f, g, h if n > 0 then return 1 + deep(n - 1) end return 0 end
            local n, long, strings, objects = ...
            deep(n)
            local s = string.rep("x", long) .. "y"
            for i = 1, strings do s = "s" .. i end
            for i = 1, objects do s = {} end
            collectgarbage("collect")
            collectgarbage("stop")
            "#,
        )
        .call::<()>((deep, long, strings, objects))
        .unwrap();
        lua.load(
            r#"
            local was = collectgarbage("count")
            deep(200)
            local s = string.rep("z", 300) .. "y"
            for i = 1, 5000 do s = "t" .. i end
            return (collectgarbage("count") - was) * 1024
            "#,
        )
        .eval()
        .unwrap()
    }

    #[test]
    fn what_a_workload_allocates_does_not_depend_on_what_ran_before() {
        let fresh = grown(0, 0, 0, 0);
        for (deep, long, strings, objects) in [
            (50, 0, 0, 0),
            (2000, 0, 0, 0),
            (0, 200, 0, 0),
            (0, 5000, 0, 0),
            (0, 0, 100_000, 0),
            (0, 0, 0, 1000),
        ] {
            assert_eq!(
                grown(deep, long, strings, objects),
                fresh,
                "after calls {deep} deep, a concatenation {long} long, {strings} strings, {objects} tables"
            );
        }
    }

    // What a cache keyed by tables grows by at each key put in, when `gap(i)`
    // other tables are made before the i-th key: where the keys hash differs;
    // the keys put in and taken out do not.
    fn cache(gap: &str) -> String {
        Lua::new()
            .load(format!(
                r#"
                local function gap(i) return {gap} end
                collectgarbage("stop")
                local kept, steps, n = {{}}, {{}}, 0
                for round = 1, 300 do
                    local last
                    for _ = 1, round * 5 % 7 + 1 do
                        n = n + 1
                        for _ = 1, gap(n) do local _ = {{}} end
                        local key = {{}}
                        local was = collectgarbage("count")
                        kept[key] = round
                        steps[#steps + 1] = collectgarbage("count") - was
                        last = key
                    end
                    for key in pairs(kept) do
                        if key ~= last then kept[key] = nil end
                    end
                end
                return table.concat(steps, " ")
                "#
            ))
            .eval()
            .unwrap()
    }

    #[test]
    fn a_table_grows_by_the_keys_put_in_not_where_they_hash() {
        let none = cache("0");
        for gap in ["1", "i % 3", "i * 7 % 5", "i % 11 == 0 and 4 or 0"] {
            assert_eq!(cache(gap), none, "{gap} tables between keys");
        }
    }

    // `next` visits a table's keys in the order they were placed: a removed key is left out, and growing (a resize)
    // keeps the order, whatever the keys are and wherever they hash.
    #[test]
    fn next_visits_keys_in_the_order_they_were_placed() {
        Lua::new()
            .load(
                r#"
                local t, want = {}, {}
                for i = 1, 300 do
                    local k = i % 3 == 0 and {} or i % 3 == 1 and ("k" .. i) or (i + 0.5)
                    t[k] = true
                    want[#want + 1] = k
                    if i % 7 == 0 then t[want[#want - 3]] = nil table.remove(want, #want - 3) end
                end
                -- (clearing a field while traversing, as Lua allows)
                local seen = {}
                for k in pairs(t) do
                    seen[#seen + 1] = k
                    t[k] = nil
                end
                assert(#seen == #want, #seen .. " visited, " .. #want .. " held")
                for i = 1, #want do assert(seen[i] == want[i], "key " .. i .. " out of order") end
                assert(next(t) == nil)
                "#,
            )
            .exec()
            .unwrap();
    }

    // What putting ten keys into a table allocates, after it held 64 keys,
    // lost all but one, then had `churn` keys put in and taken out.
    fn refill(churn: u32) -> f64 {
        Lua::new()
            .load(
                r#"
                local churn = ...
                local t = {}
                for i = 1, 64 do t["k" .. i] = true end
                for i = 2, 64 do t["k" .. i] = nil end
                for j = 1, churn do t["c" .. j] = true t["c" .. j] = nil end
                local names = {}
                for i = 1, 10 do names[i] = "n" .. i end
                collectgarbage("collect")
                collectgarbage("stop")
                local was = collectgarbage("count")
                for i = 1, 10 do t[names[i]] = true end
                return (collectgarbage("count") - was) * 1024
                "#,
            )
            .call(churn)
            .unwrap()
    }

    #[test]
    fn a_tables_size_follows_the_most_keys_it_held_not_when_its_inserts_came() {
        let none = refill(0);
        for churn in [1, 3, 70, 200] {
            assert_eq!(refill(churn), none, "after {churn} keys put in and out");
        }
    }
}
