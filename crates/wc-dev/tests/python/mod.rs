//! Call the tools under test directly. Keep interpreter state local to this test process.
use pyo3::prelude::*;
use std::{
    path::{Path, PathBuf},
    sync::{Mutex, OnceLock},
};

pub fn root() -> &'static Path {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
}
pub fn path<'py>(py: Python<'py>, p: &Path) -> PyResult<Bound<'py, PyAny>> {
    py.import("pathlib")?.getattr("Path")?.call1((p,))
}

pub fn tools(test: impl FnOnce(Python<'_>) -> PyResult<()>) -> PyResult<()> {
    static LOCK: Mutex<()> = Mutex::new(());
    static INIT: OnceLock<()> = OnceLock::new();
    let _guard = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    Python::with_gil(|py| {
        if INIT.get().is_none() {
            let sys = py.import("sys")?;
            sys.setattr("executable", which::which("python").unwrap().to_str().unwrap())?;
            let paths = sys.getattr("path")?;
            paths.call_method1("insert", (0, root().join("tools").to_str().unwrap()))?;
            paths.call_method1("append", (py.import("guard")?.call_method0("packages")?,))?;
            let env = py.import("os")?.getattr("environ")?;
            let clock = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("target/release/examples/work_clock.dll");
            if clock.is_file() {
                env.call_method1("setdefault", ("WC_WORK_CLOCK", clock.to_str().unwrap()))?;
            }
            INIT.set(()).unwrap();
        }
        let result = test(py);
        if let Err(e) = &result {
            e.print(py);
        }
        result
    })
}
