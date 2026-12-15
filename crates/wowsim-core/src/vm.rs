use crate::{
    api,
    assets::Assets,
    tree::{NodeId, Tree},
};
use mlua::{Function, IntoLuaMulti, Lua, LuaOptions, Result, StdLib, Table};
use std::time::Instant;

pub struct Simulator {
    pub lua: Lua,
}
impl Simulator {
    /// Only run trusted local addon code. The Lua 5.1 debug library exposes VM internals.
    pub fn new(tree: Tree, assets: Assets) -> Result<Self> {
        // SAFETY: this simulator runs trusted scripts and never loads native modules.
        let lua = unsafe {
            Lua::unsafe_new_with(
                StdLib::TABLE | StdLib::MATH | StdLib::STRING | StdLib::DEBUG | StdLib::OS,
                LuaOptions::default(),
            )
        };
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
        g.set(
            "debugprofilestop",
            lua.create_function(move |_, ()| Ok(start.elapsed().as_secs_f64() * 1000.))?,
        )?;
        g.set(
            "GetTime",
            lua.create_function(|l, ()| Ok(l.app_data_ref::<Tree>().unwrap().world.time))?,
        )?;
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
                let [x, y] = l.app_data_ref::<Tree>().unwrap().world.cursor;
                Ok((x, y))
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
        let methods = api::install(&lua)?;
        let dispatch: Table = lua
            .load(include_str!("widgets.lua"))
            .set_name("@widgets.lua")
            .call(methods)?;
        lua.set_named_registry_value("dispatch", dispatch)?;
        lua.load(include_str!("world.lua"))
            .set_name("@world.lua")
            .call::<()>(maps)?;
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
        self.lua.app_data_mut::<Tree>().unwrap().world.time += dt;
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
    pub fn click(&self, x: f32, y: f32, button: &str) -> Result<()> {
        if let Some(i) = self.pointer(x, y)? {
            self.lua.app_data_mut::<Tree>().unwrap().world.hardware = true;
            let result = self.dispatch("click", (i, button));
            self.lua.app_data_mut::<Tree>().unwrap().world.hardware = false;
            result?;
        }
        Ok(())
    }
}
