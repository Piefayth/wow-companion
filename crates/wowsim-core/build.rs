#[cfg(feature = "lua")]
include!("metadata.rs");

#[cfg(not(feature = "lua"))]
fn main() {}

#[cfg(feature = "lua")]
fn main() {
    use proc_macro2::{TokenStream, TokenTree as Token};
    use std::{collections::BTreeSet, fs, path::Path};

    // Includes can be nested in other macros. Require a literal path so a new
    // input can never be silently skipped when Cargo builds the pack reader.
    fn includes(tokens: TokenStream, dir: &Path, hash: &mut blake3::Hasher) {
        let mut tokens = tokens.into_iter().peekable();
        while let Some(token) = tokens.next() {
            match token {
                Token::Group(g) => includes(g.stream(), dir, hash),
                Token::Ident(name)
                    if (name == "include_str" || name == "include_bytes" || name == "include")
                        && matches!(tokens.peek(), Some(Token::Punct(p)) if p.as_char() == '!') =>
                {
                    tokens.next();
                    let Some(Token::Group(args)) = tokens.next() else {
                        panic!("missing {name}! argument");
                    };
                    let file = syn::parse2::<syn::LitStr>(args.stream()).unwrap_or_else(|_| {
                        panic!("{name}! requires a literal path in {}", dir.display())
                    });
                    let path = dir.join(file.value());
                    println!("cargo:rerun-if-changed={}", path.display());
                    hash_file(&path, name == "include", hash);
                }
                _ => {}
            }
        }
    }

    fn hash_file(path: &Path, rust: bool, hash: &mut blake3::Hasher) {
        let bytes = fs::read(path).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
        hash.update(blake3::hash(&bytes).as_bytes());
        if rust {
            let source = std::str::from_utf8(&bytes).unwrap();
            includes(source.parse().unwrap(), path.parent().unwrap(), hash);
        }
    }

    fn hash_tree(path: &Path, hash: &mut blake3::Hasher) {
        hash.update(blake3::hash(path.file_name().unwrap().as_encoded_bytes()).as_bytes());
        if path.is_dir() {
            let mut entries: Vec<_> = fs::read_dir(path)
                .unwrap()
                .map(|e| e.unwrap().path())
                .collect();
            entries.sort();
            for entry in entries {
                hash_tree(&entry, hash);
            }
        } else {
            hash_file(path, path.extension().is_some_and(|e| e == "rs"), hash);
        }
    }

    // Cargo.lock covers registry packages. Follow the local production graph.
    let graph = cargo_metadata();
    let packages = graph["packages"].as_array().unwrap();
    let mut pending = vec![Path::new(env!("CARGO_MANIFEST_DIR"))];
    let mut sources = BTreeSet::new();
    while let Some(root) = pending.pop() {
        if !sources.insert(root) {
            continue;
        }
        let manifest = root.join("Cargo.toml");
        let pkg = packages
            .iter()
            .find(|p| p["manifest_path"] == manifest.to_str().unwrap())
            .unwrap();
        for dep in pkg["dependencies"].as_array().unwrap() {
            if dep["kind"] != "dev"
                && let Some(path) = dep["path"].as_str()
            {
                pending.push(Path::new(path));
            }
        }
    }
    let mut hash = blake3::Hasher::new();
    println!("cargo:rerun-if-changed=Cargo.lock");
    hash_tree(Path::new("Cargo.lock"), &mut hash);
    for root in sources {
        for path in [
            root.join("Cargo.toml"),
            root.join("src"),
            root.join("build.rs"),
        ] {
            if path.try_exists().unwrap() {
                println!("cargo:rerun-if-changed={}", path.display());
                hash_tree(&path, &mut hash);
            }
        }
    }
    println!("cargo:rustc-env=WOWSIM_PACK_SOURCE={}", hash.finalize());
}
