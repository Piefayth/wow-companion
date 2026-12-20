use crate::{addons::Parsed, lexer::Token};
use anyhow::{Context, Result, ensure};
use std::{collections::HashSet, path::PathBuf};

const CATALOG: &str = "addon/WowCompanion_Link/Catalog.lua";
pub(crate) const HANDLERS: [&str; 3] = ["addon/WowCompanion_Link", "addon/WowCompanion_Agent", "addon/WowCompanion_Panels"];

// Steps, dev_load and answers are themselves handler inputs. Walk the inline
// records of each kind, excluding carrier names, page definitions and the key dictionary.
fn fields<'a>(tokens: &[Token<'a>]) -> Result<HashSet<&'a str>> {
    let mut fields = HashSet::new();
    for (i, start) in tokens.windows(5).enumerate() {
        if !start.iter().map(|t| t.s).eq(["check", "=", "record", "(", "{"]) {
            continue;
        }
        let mut depth = 1;
        for w in tokens[i + start.len()..].windows(4) {
            match w[0].s {
                "{" => depth += 1,
                "}" => {
                    depth -= 1;
                    if depth == 0 {
                        break;
                    }
                }
                "kind" if w[1].s == "=" => {
                    fields.insert("kind");
                }
                "[" if w[2].s == "]" && w[3].s == "=" => fields.extend(w[1].literal()),
                _ => {}
            }
        }
        ensure!(depth == 0, "unclosed record in {CATALOG}:{}", start[0].line);
    }
    ensure!(fields.contains("kind"), "cannot read kind declarations in {CATALOG}");
    Ok(fields)
}

pub(super) fn check(code: &Parsed) -> Result<()> {
    let catalog = code.get(&PathBuf::from(CATALOG)).context("missing Link Catalog.lua")?;
    let fields = fields(&catalog.tokens)?;
    for (path, file) in code {
        if !HANDLERS.iter().any(|dir| path.starts_with(dir)) {
            continue;
        }
        for (i, w) in file.tokens.windows(3).enumerate() {
            if w[0].s != "inbox" || i > 0 && matches!(file.tokens[i - 1].s, "." | ":") {
                continue;
            }
            let field = match w[1].s {
                "." => Some(w[2].s),
                "[" if file.tokens.get(i + 3).is_some_and(|t| t.s == "]") => w[2].literal(),
                _ => None,
            };
            let Some(field) = field else { continue };
            ensure!(
                fields.contains(field),
                "{}:{}: no Catalog.lua kind declares inbox.{field}", path.display(), w[0].line
            );
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{addons::Sources, lexer::lex, source};
    use std::path::Path;

    #[test]
    fn catalog_covers_inbox_reads() -> Result<()> {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let mut files = Sources::new();
        for dir in HANDLERS {
            let paths = source::files(root.join(dir), "lua")?;
            ensure!(!paths.is_empty(), "no handlers in {dir}");
            for path in paths {
                files.insert(path.strip_prefix(&root)?.to_owned(), source::read(path)?);
            }
        }
        check(&files.iter().map(|(p, s)| (p, lex(s))).collect())
    }

    #[test]
    fn undeclared_inbox_read_is_rejected() {
        let catalog = PathBuf::from(CATALOG);
        let body = include_str!("../../../../addon/WowCompanion_Link/Catalog.lua");
        for dir in HANDLERS {
            let path = Path::new(dir).join("Probe.lua");
            for (read, field) in [("inbox . pending", "pending"), ("inbox['guide']", "guide")] {
                let probe = format!("-- inbox.comment\nlocal s = 'inbox.string'\nreturn {read}");
                let err = check(&Parsed::from([(&catalog, lex(body)), (&path, lex(&probe))])).unwrap_err();
                assert!(err.to_string().ends_with(&format!("Probe.lua:3: no Catalog.lua kind declares inbox.{field}")), "{err}");
            }
        }
    }
}
