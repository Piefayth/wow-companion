//! Verified view of a synthetic Harvest save and its offloaded chunks.
use serde_json::json;
use std::{collections::BTreeMap, io, path::Path};
use wowsim_core::pack::load_headless;

#[derive(Default)]
pub struct Journal {
    source: String,
    copies: BTreeMap<u32, String>,
    generation: String,
    chunks: BTreeMap<u32, String>,
}

impl Journal {
    pub fn chunks(&self) -> &BTreeMap<u32, String> {
        &self.chunks
    }
    pub fn generation(&self) -> &str {
        &self.generation
    }
    pub fn copied_through(&self) -> u32 {
        (1..).take_while(|n| self.copies.contains_key(n)).count() as u32
    }
    pub fn refresh(&mut self, save: &Path, dir: &Path) -> io::Result<bool> {
        let source = wowsim_core::record::read_to_string(save)?;
        let mut copies = BTreeMap::new();
        for file in wowsim_core::record::read_dir(dir)? {
            let p = file?.path();
            if p.extension().is_some_and(|ext| ext == "txt") {
                let stem = p.file_stem().unwrap().to_str().unwrap();
                let n = stem.parse::<u32>().map_err(io::Error::other)?;
                if stem != n.to_string() {
                    return Err(io::Error::other("invalid chunk number"));
                }
                copies.insert(n, wowsim_core::record::read_to_string(p)?);
            }
        }
        if self.source == source && self.copies == copies {
            return Ok(false);
        }
        let mut lua = load_headless(Default::default()).map_err(|e| io::Error::other(e.to_string()))?;
        let model = wowsim_core::record::read_to_string(
            &wowsim_core::offline::addon().join("Harvest/Model.lua"),
        )?;
        lua.exec(&model).unwrap();
        lua.exec(&source).map_err(io::Error::other)?;
        let verified = lua
            .eval_json(
                &format!(
                    r#"
            local d=HarvestDB
            if not next(d) then return end
            local copies={{}}
            for key,v in pairs(...) do
                local i=tonumber(key)
                assert(i<=d.seq and (not d.chunks[i] or d.chunks[i]==v),"archive conflict at "..key)
                copies[i]=v
            end
            local function verify(...) {} end
            local result=verify(d,copies,d.seq)
            local chunks={{}}
            for n,s in pairs(result.chunks) do chunks[tostring(n)]=s end
            return {{generation=result.manifest.generation,chunks=chunks}}
        "#,
                    include_str!("../../src/bin/archive/verify.lua")
                ),
                "@verify",
                &json!(copies),
            )
            .map_err(io::Error::other)?;
        *self = if verified.is_null() {
            Self::default()
        } else {
            Self {
                source,
                copies,
                generation: verified["generation"].as_str().unwrap().into(),
                chunks: serde_json::from_value::<BTreeMap<u32, String>>(verified["chunks"].clone())?,
            }
        };
        Ok(true)
    }
}
