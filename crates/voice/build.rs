//! sherpa-onnx's DLLs beside every binary that links them. Its build script copies
//! them into the profile's folder (target/<profile>), beside the exe; the test binaries
//! are in deps/, where Windows would otherwise find System32's own, older
//! onnxruntime.dll before PATH and the test dies at load (0xc000007b). Cargo runs
//! this after sherpa-onnx-sys's build script (a direct dependency on a `links`
//! package), so the DLLs are there to copy.

use std::{env, fs, path::PathBuf};

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    // <profile>/build/<package>-<hash>/out, as sherpa-onnx-sys finds it
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let profile = out.ancestors().nth(3).unwrap().to_path_buf();
    let deps = profile.join("deps");
    fs::create_dir_all(&deps).unwrap();
    for entry in fs::read_dir(&profile).unwrap().flatten() {
        let path = entry.path();
        if path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("dll")) {
            println!("cargo:rerun-if-changed={}", path.display());
            fs::copy(&path, deps.join(entry.file_name())).unwrap();
        }
    }
}
