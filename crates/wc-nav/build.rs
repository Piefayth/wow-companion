use std::path::PathBuf;

fn main() {
    let manifest = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let recast_inc = manifest.join("recast").join("Include");
    let recast_src = manifest.join("recast").join("Source");
    let wrapper = manifest.join("cpp").join("rcbake_lib.cpp");

    let mut cpp_files = vec![wrapper];
    let mut entries: Vec<_> = std::fs::read_dir(&recast_src)
        .expect("read recast/Source")
        .map(|e| e.unwrap().path())
        .filter(|p| p.extension().is_some_and(|ext| ext == "cpp"))
        .collect();
    entries.sort();
    cpp_files.extend(entries);

    // The folders too: their listing is an input, so a file added to either rebuilds.
    println!("cargo:rerun-if-changed={}", recast_src.display());
    println!("cargo:rerun-if-changed={}", recast_inc.display());
    for f in &cpp_files {
        println!("cargo:rerun-if-changed={}", f.display());
    }
    let mut headers: Vec<_> = std::fs::read_dir(&recast_inc)
        .expect("read recast/Include")
        .map(|e| e.unwrap().path())
        .collect();
    headers.sort();
    for p in &headers {
        println!("cargo:rerun-if-changed={}", p.display());
    }

    // bake.rs's SOURCES
    let sources: Vec<u8> = cpp_files.iter().chain(&headers).flat_map(|p| std::fs::read(p).expect("read a bake source")).collect();
    let out = PathBuf::from(std::env::var("OUT_DIR").unwrap());
    std::fs::write(out.join("bake_sources"), sources).expect("write bake_sources");

    let mut build = cc::Build::new();
    build
        .cpp(true)
        .include(&recast_inc)
        .files(&cpp_files);

    if cfg!(target_env = "msvc") {
        // MSVC flags matching the standalone Recast bake: "/nologo /O2 /EHsc /MD /std:c++17"
        build
            .flag("/O2")
            .flag("/EHsc")
            .flag("/std:c++17")
            .flag("/nologo")
            .warnings(false);
    } else {
        build.flag("-O2").flag("-std=c++17").warnings(false);
    }

    build.compile("rcbake_recast");
}
