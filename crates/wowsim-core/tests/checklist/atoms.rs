//! Enumerate every packed field, part and slot. Keep Lua's record order for
//! perturbations and count each record once even when several rows match.
use super::*;
use std::collections::BTreeMap;

#[derive(Default, serde::Serialize)]
struct Sample {
    n: usize,
    more: Vec<Value>,
    #[serde(skip)]
    last: usize,
}
impl Sample {
    fn add(&mut self, serial: usize, id: &Value) {
        if self.last != serial {
            self.last = serial;
            self.n += 1;
            if self.more.len() < 40 {
                self.more.push(id.clone())
            }
        }
    }
}
#[derive(Default)]
struct Part<'a> {
    sample: Sample,
    slots: BTreeMap<usize, Sample>,
    forms: BTreeMap<&'a str, Sample>,
    marker: Option<char>,
}
impl<'a> Part<'a> {
    fn add(&mut self, serial: usize, id: &Value, part: &'a str) {
        self.sample.add(serial, id);
        if part.contains('/') {
            for (k, slot) in part.split('/').enumerate() {
                if !slot.is_empty() {
                    self.slots.entry(k + 1).or_default().add(serial, id)
                }
            }
        }
        // A column is categorical only if every value is a word, or every
        // value is a letter prefix followed by digits.
        if self.marker == Some('!') {
            return;
        }
        let n = part.bytes().take_while(u8::is_ascii_alphabetic).count();
        let marker = if n == part.len() {
            '='
        } else if n > 0 && part.as_bytes()[n..].iter().all(u8::is_ascii_digit) {
            '~'
        } else {
            '!'
        };
        if marker == '!' || *self.marker.get_or_insert(marker) != marker {
            self.marker = Some('!');
            self.forms.clear();
        } else {
            self.forms.entry(&part[..n]).or_default().add(serial, id)
        }
    }
}
#[derive(Default)]
struct Field<'a> {
    sample: Sample,
    parts: BTreeMap<usize, Part<'a>>,
}
pub(super) fn enumerate(g: &mut Game) {
    let tables = g.eval(
        r#"
        local out={}
        for source,pack in pairs({eglink=CompendiumEGLink,droptables=CompendiumDropTables}) do
            for name,rows in pairs(pack) do
                if type(rows)=="table" then
                    local list={}
                    for id,row in pairs(rows) do
                        if type(row)=="string" then list[#list+1],list[#list+2]=id,row end
                    end
                    if #list>0 then out[source..":"..name]=list end
                end
            end
        end
        return out"#,
    );
    let mut out = BTreeMap::<String, Sample>::new();
    for (name, list) in tables.as_object().unwrap() {
        let mut fields = BTreeMap::<usize, Field>::new();
        for (ix, pair) in list.as_array().unwrap().chunks_exact(2).enumerate() {
            let id = &pair[0];
            for (i, f) in pair[1].as_str().unwrap().split('\t').enumerate() {
                if f.is_empty() {
                    continue;
                }
                let field = fields.entry(i + 1).or_default();
                field.sample.add(ix + 1, id);
                for row in f.split(';') {
                    for (j, p) in row.split(',').enumerate() {
                        if !p.is_empty() {
                            field.parts.entry(j + 1).or_default().add(ix + 1, id, p)
                        }
                    }
                }
            }
        }
        for (i, field) in fields {
            let base = format!("{name}.f{i}");
            for (j, part) in field.parts {
                let path = format!("{base}.p{j}");
                for (k, s) in part.slots {
                    out.insert(format!("{path}.s{k}"), s);
                }
                for (form, s) in part.forms {
                    out.insert(format!("{path}{}{form}", part.marker.unwrap()), s);
                }
                out.insert(path, part.sample);
            }
            out.insert(base, field.sample);
        }
    }
    let digits = Regex::new("[0-9]+").unwrap();
    let loot =
        g.eval("local t={} for id in pairs(CompendiumEGLink.loot) do t[#t+1]=id end return t");
    for (i, id) in loot.as_array().unwrap().iter().enumerate() {
        let shape = digits.replace_all(id.as_str().unwrap(), "N");
        out.entry(format!("eglink:loot[{shape}]"))
            .or_default()
            .add(i + 1, id)
    }
    g.set("ATOMS", &json!(out))
}
