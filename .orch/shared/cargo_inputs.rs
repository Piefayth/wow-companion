//! What Cargo builds a binary from: the files its dep-info lists, and the manifests it leaves out.
use std::{collections::BTreeSet, fs, io, path::{Component, Path, PathBuf}};

/// A Makefile rule as Cargo writes dep-info: `targets: inputs`, spaces in paths escaped.
pub fn parse_dep_info(text: &str) -> io::Result<(Vec<PathBuf>, Vec<PathBuf>)> {
    let line = text.lines().next().unwrap_or_default();
    let (targets, inputs) = line.split_once(": ").ok_or_else(|| io::Error::other("malformed dep-info"))?;
    let words = |s: &str| -> Vec<PathBuf> {
        let mut out = Vec::new();
        let mut word = String::new();
        let mut chars = s.chars().peekable();
        while let Some(c) = chars.next() {
            match c {
                '\\' if chars.peek() == Some(&' ') => word.push(chars.next().unwrap()),
                ' ' => out.extend((!word.is_empty()).then(|| PathBuf::from(std::mem::take(&mut word)))),
                _ => word.push(c),
            }
        }
        out.extend((!word.is_empty()).then(|| PathBuf::from(word)));
        out
    };
    Ok((words(targets), words(inputs)))
}

/// The files that shape a build of the package in `dir` but that its dep-info never lists.
/// Some may not exist: adding one changes the build too.
pub fn unlisted(dir: &Path) -> io::Result<Vec<PathBuf>> {
    let mut files: Vec<_> = ["Cargo.lock", "rust-toolchain.toml", ".cargo/config.toml"].map(|f| dir.join(f)).into();
    for root in crate_roots(&dir.join("Cargo.toml"), false)? {
        files.extend(["Cargo.toml", "build.rs"].map(|f| Path::new(&root).join(f)));
    }
    Ok(files)
}

/// The folder of `manifest` and those of its transitive `path` dependencies.
/// `dev` also follows `[dev-dependencies]`, for test binaries.
pub fn crate_roots(manifest: &Path, dev: bool) -> io::Result<BTreeSet<String>> {
    let mut out = BTreeSet::new();
    let mut queue = vec![manifest.to_path_buf()];
    while let Some(manifest) = queue.pop() {
        let dir = manifest.parent().unwrap_or(Path::new(""));
        if !out.insert(normalize(dir)) { continue }
        let text = match fs::read_to_string(&manifest) {
            Err(err) if err.kind() == io::ErrorKind::NotFound => continue,
            text => text?,
        };
        let table: toml::Table = text.parse()
            .map_err(|err| io::Error::other(format!("{}: {err}", manifest.display())))?;
        let targets = table.get("target").and_then(toml::Value::as_table).into_iter()
            .flat_map(|targets| targets.values().filter_map(toml::Value::as_table));
        for section in std::iter::once(&table).chain(targets) {
            for (kind, wanted) in [("dependencies", true), ("build-dependencies", true), ("dev-dependencies", dev)] {
                let deps = section.get(kind).filter(|_| wanted).and_then(toml::Value::as_table);
                queue.extend(deps.into_iter().flat_map(|deps| deps.values())
                    .filter_map(|dep| dep.get("path")?.as_str())
                    .map(|path| dir.join(path).join("Cargo.toml")));
            }
        }
    }
    Ok(out)
}

/// `path` with forward slashes and without `.` and `..`.
pub fn normalize(path: &Path) -> String {
    let mut prefix = String::new();
    let mut parts = Vec::new();
    for part in path.components() {
        match part {
            Component::Prefix(p) => prefix = p.as_os_str().to_string_lossy().replace('\\', "/"),
            Component::RootDir => prefix.push('/'),
            Component::CurDir => {}
            Component::ParentDir => { parts.pop(); }
            Component::Normal(part) => parts.push(part.to_string_lossy()),
        }
    }
    prefix + &parts.join("/")
}
