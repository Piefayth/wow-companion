//! Rust integration tests for the tools that own the client world, workbench and UI design APIs.
use pyo3::{prelude::*, types::PyDict};
use serde_json::{Value as V, json};
use std::{
    fs,
    path::{Path, PathBuf},
};

type Obj<'a> = Bound<'a, PyAny>;
fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .to_owned()
}
fn client(f: impl FnOnce(Python) -> PyResult<()>) {
    // The warm-load checks replace module functions even while Lupa releases the GIL.
    static LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _guard = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    Python::attach(|py| {
        let run = || -> PyResult<()> {
            let paths = py.import("sys")?.getattr("path")?;
            let tools = root().join("tools").to_str().unwrap().to_owned();
            if !paths.contains(&tools)? {
                paths.call_method1("insert", (0, tools))?;
            }
            let env = py.import("os")?.getattr("environ")?;
            env.set_item("WC_WOWSIM_EXE", env!("CARGO_BIN_EXE_wowsim"))?;
            env.set_item(
                "WOW_COMPANION_EXE",
                root()
                    .join("target/debug/wow-companion.exe")
                    .to_str()
                    .unwrap(),
            )?;
            let clock = root().join("crates/wc-dev/target/release/examples/work_clock.dll");
            if clock.is_file() {
                env.set_item("WC_WORK_CLOCK", clock.to_str().unwrap())?;
            }
            let result = f(py);
            py.import("gc")?.call_method0("collect")?;
            result
        };
        if let Err(e) = run() {
            e.print(py);
            panic!("{e}")
        }
    });
}
#[test]
fn scenarios() {
    client(|py| {
        let m = py.import("wowsim.scenarios")?;
        assert_eq!(m.getattr("SCENARIOS")?.len()?, 6);
        for name in [
            "cold_warm_reload",
            "compendium_interactive",
            "counter_async_ah_mail",
            "errands_nav_combat",
            "agent_chat_live_panels",
            "dev_load_hot_reload",
        ] {
            let report = m.call_method1("run_scenario", (name,))?;
            for key in ["lua_errors", "wc_problems"] {
                assert!(report.get_item(key)?.is_empty()?, "{name}: {report}")
            }
            for key in ["taint_writes", "draw_loop_frames"] {
                assert!(report.get_item(key)?.eq(0)?, "{name}: {report}")
            }
            assert!(report.get_item("ok")?.is_truthy()?, "{name}: {report}");
        }
        Ok(())
    })
}
macro_rules! kw {
    ($py:expr,$($key:ident=$value:expr),+ $(,)?)=>{{
        let d=PyDict::new($py);
        $(d.set_item(stringify!($key),$value)?;)+
        Some(d)
    }}
}
fn path(py: Python, p: impl AsRef<Path>) -> PyResult<Obj> {
    py.import("pathlib")?.getattr("Path")?.call1((p.as_ref(),))
}
fn data(py: Python, v: V) -> PyResult<Obj> {
    py.import("json")?.call_method1("loads", (v.to_string(),))
}
struct Sim<'py>(Obj<'py>);
impl<'py> std::ops::Deref for Sim<'py> {
    type Target = Obj<'py>;
    fn deref(&self) -> &Self::Target {
        &self.0
    }
}
impl<'py> Sim<'py> {
    fn new(py: Python<'py>, kw: Option<Bound<'py, PyDict>>) -> PyResult<Self> {
        Ok(Self(
            py.import("wowsim")?
                .getattr("WoWSim")?
                .call((), kw.as_ref())?,
        ))
    }
    fn boot(&self) -> PyResult<Obj<'py>> {
        let r = self.call_method0("boot")?;
        assert!(r.getattr("lua_errors")?.is_empty()?, "{r}");
        Ok(r)
    }
    fn clean(&self) -> PyResult<()> {
        for k in ["lua_errors", "wc_problems"] {
            let problems = self.getattr(k)?;
            assert!(problems.is_empty()?, "{problems}");
        }
        Ok(())
    }
    fn world(&self) -> PyResult<Obj<'py>> {
        self.getattr("world")
    }
    fn exec(&self) -> PyResult<Obj<'py>> {
        self.getattr("lua")?.getattr("execute")
    }
    fn lua(&self, code: &str) -> PyResult<Obj<'py>> {
        self.exec()?.call1((code,))
    }
    fn hardware(&self, code: &str) -> PyResult<Obj<'py>> {
        self.call_method1("hardware_event", (self.exec()?, code))
    }
    fn tick(&self, dt: f64, n: u32) -> PyResult<()> {
        self.call_method1("tick", (dt, n))?;
        Ok(())
    }
    fn edge(&self, k: &str, down: bool) -> PyResult<()> {
        self.call_method1(
            "hardware_event",
            (
                self.exec()?,
                "local k,down=... BUTTON_EVENT(_G['WCWin'..k],'LeftButton',down,true)",
                k,
                down,
            ),
        )?;
        Ok(())
    }
    fn tap(&self, k: &str) -> PyResult<()> {
        self.edge(k, true)?;
        self.edge(k, false)
    }
    fn mode(&self, name: &str) -> PyResult<()> {
        self.call_method1("set_input_mode", (name,))?;
        Ok(())
    }
    fn open(&self, tab: &str) -> PyResult<()> {
        self.call_method1("open_companion", (tab,))?;
        Ok(())
    }
    fn money(&self, n: i64) -> PyResult<()> {
        self.call_method1("set_money", (n,))?;
        Ok(())
    }
}
fn inputs(py: Python) -> PyResult<Sim> {
    let s = Sim::new(py, None)?;
    s.getattr("link")?
        .call_method("connect", (), kw!(py, pump = false).as_ref())?;
    s.boot()?;
    s.lua(include_str!("controls.lua"))?;
    Ok(s)
}
mod chat;
mod design;
mod fidelity;
mod mail;
mod standalone;
mod transactions;
mod workbench;
mod world;
