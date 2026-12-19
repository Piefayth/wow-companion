//! Research journal reads and edits share a per-conversation lock through replacement.
//! Only resolve persists scores. A replay never reads live trades.
use crate::{
    auctions::local_md_hm as when,
    market::{self, Good, ScanView},
    market_report::{buyer_pairs, buyer_rate, levels},
    savedvars::{self, Lua},
};
use regex::Regex;
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::{self, Error},
    sync::LazyLock,
};

struct Claim<'a> {
    kind: &'a str,
    item: &'a str,
    op: &'a str,
    target: f64,
}

impl<'a> Claim<'a> {
    fn parse(text: &'a str) -> io::Result<Self> {
        static CLAIM: LazyLock<Regex> = LazyLock::new(|| {
            Regex::new(r#"^(floor|listed|minfloor|maxfloor|buyers|sold)\s+("[^"]+"|[0-9]+)\s*(<=|>=|==|<|>)\s*(\S+)$"#).unwrap()
        });
        static COINS: LazyLock<Regex> =
            LazyLock::new(|| Regex::new(r"^(-?)(?:([0-9]+)g)?(?:([0-9]+)s)?(?:([0-9]+)c)?$").unwrap());
        static COUNT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[0-9]+(?:\.[0-9]+)?$").unwrap());
        let bad = || Error::other("Expected a claim such as floor 13760 <= 2s50c or listed 13760 >= 400");
        let (_, [kind, item, op, rhs]) = CLAIM.captures(text.trim()).ok_or_else(bad)?.extract();
        let target = if kind.ends_with("floor") {
            let c = COINS.captures(rhs).filter(|_| rhs != "-").ok_or_else(bad)?;
            let coin = |i: usize| c.get(i).map_or(0., |m| m.as_str().parse::<f64>().unwrap());
            (coin(2) * 10000. + coin(3) * 100. + coin(4)) * if &c[1] == "-" { -1. } else { 1. }
        } else if COUNT.is_match(rhs) {
            rhs.parse().map_err(Error::other)?
        } else {
            return Err(bad());
        };
        if !target.is_finite() {
            return Err(bad());
        }
        Ok(Self {
            kind,
            item: item.trim_matches('"'),
            op,
            target,
        })
    }

    fn id(&self) -> io::Result<u32> {
        if let Ok(id) = self.item.parse() {
            return Ok(id);
        }
        crate::items::load()?
            .named(self.item)
            .into_iter()
            .next()
            .ok_or_else(|| Error::other(format!("no item named {:?}", self.item)))
    }

    fn said(&self, value: f64) -> String {
        if self.kind.ends_with("floor") {
            market::money(value)
        } else {
            value.to_string()
        }
    }

    fn holds(&self, v: f64) -> bool {
        match self.op {
            "<" => v < self.target,
            "<=" => v <= self.target,
            ">" => v > self.target,
            ">=" => v >= self.target,
            "==" => v == self.target,
            _ => unreachable!(),
        }
    }

    fn measure(&self, item: u32, window: &[&ScanView], last: &ScanView) -> io::Result<Option<f64>> {
        let good = Good::Item(item);
        let prices = |scan: &ScanView| -> io::Result<_> { Ok(levels(scan.data()?.rows_of(&good))) };
        match self.kind {
            "buyers" => buyer_rate(&buyer_pairs(window), &good),
            "listed" => Ok(Some(prices(last)?.iter().map(|r| r.1).sum::<u64>() as f64)),
            "floor" => Ok(prices(last)?.first().map(|r| r.0 as f64)),
            "minfloor" | "maxfloor" => {
                let mut result: Option<i64> = None;
                for scan in window {
                    if let Some(&(p, _)) = prices(scan)?.first() {
                        result = Some(result.map_or(p, |v| if self.kind == "minfloor" { v.min(p) } else { v.max(p) }));
                    }
                }
                Ok(result.map(|n| n as f64))
            }
            _ => unreachable!(),
        }
    }
}

fn trades() -> io::Result<Vec<Lua>> {
    let Some(path) = crate::harvest::newest_save("WowCompanion_Market")? else {
        return Ok(vec![]);
    };
    let db =
        savedvars::global(&savedvars::read(&path)?, "WowCompanionMarketDB").ok_or_else(|| Error::other("invalid Market save"))?;
    Ok(db
        .get("trades")
        .into_iter()
        .flat_map(Lua::entries)
        .flat_map(|(_, who)| who.entries())
        .map(|(_, row)| row.clone())
        .collect())
}

fn sold(events: &[Lua], item: u32, made: i64, by: i64) -> f64 {
    let number = |row: &Lua, key: &str| row.get(key).and_then(Lua::number).unwrap_or_default() as i64;
    let matches = |t: &Lua| number(t, "id") == i64::from(item);
    let names: BTreeSet<_> = events
        .iter()
        .filter(|t| matches(t) && t.text_of("ev") == "posted")
        .map(|t| t.text_of("name"))
        .filter(|s| !s.is_empty())
        .collect();
    let (mut seen, mut paid) = (0, 0);
    for t in events {
        let at = number(t, "at");
        if made < at && at <= by {
            match t.text_of("ev").as_str() {
                "sold" if matches(t) => seen += number(t, "units"),
                "collected" if t.text_of("kind") == "seller" && names.contains(&t.text_of("name")) => paid += number(t, "count"),
                _ => {}
            }
        }
    }
    // A single sale may have multiple invoices.
    seen.max(paid) as f64
}

fn text(v: &Value) -> &str {
    v.as_str().unwrap_or_default()
}
fn num(v: &Value) -> f64 {
    v.as_f64().unwrap_or_default()
}
fn at(v: &Value) -> i64 {
    v.as_i64().unwrap_or_default()
}
fn rows(v: &Value) -> &[Value] {
    v.as_array().map_or(&[], Vec::as_slice)
}
fn pct(v: &Value) -> String {
    format!("{:.0}%", 100. * num(v))
}
fn open(p: &Value) -> bool {
    p["outcome"].is_null() && p["void"].is_null() && p["withdrawn"].is_null()
}

#[derive(serde::Serialize, serde::Deserialize)]
struct Journal {
    beliefs: BTreeMap<String, Value>,
    questions: BTreeMap<String, Value>,
    predictions: BTreeMap<String, Value>,
    brief: Value,
    next: BTreeMap<String, u64>,
}

pub(crate) fn brief(slot: &str) -> Option<String> {
    let base = crate::items::gamedata::home_dir().ok()?;
    let (j, _lock) = Journal::locked(slot, &base).ok()?;
    j.brief["text"].as_str().map(str::to_owned)
}

impl Journal {
    fn locked(slot: &str, base: &std::path::Path) -> io::Result<(Self, fs::File)> {
        let path = crate::data::journal(slot)?;
        fs::create_dir_all(base)?;
        let lock = wow_companion_settings::lock_file(&base.join(path.file_name().unwrap()).with_extension("lock"))?;
        let journal = match fs::read(path) {
            Ok(b) => serde_json::from_slice(&b)?,
            Err(e) if e.kind() == io::ErrorKind::NotFound => Self {
                beliefs: BTreeMap::new(),
                questions: BTreeMap::new(),
                predictions: BTreeMap::new(),
                brief: Value::Null,
                next: BTreeMap::from([("B".into(), 1), ("Q".into(), 1), ("P".into(), 1)]),
            },
            Err(e) => return Err(e),
        };
        Ok((journal, lock))
    }
    fn key(&mut self, prefix: &str) -> io::Result<String> {
        let next = self
            .next
            .get_mut(prefix)
            .ok_or_else(|| Error::other("missing journal counter"))?;
        let key = format!("{prefix}{next}");
        *next += 1;
        Ok(key)
    }

    fn score(&mut self, base: &std::path::Path, now: i64) -> io::Result<bool> {
        let due: Vec<_> = self
            .predictions
            .iter_mut()
            .filter(|(_, p)| open(p) && at(&p["by"]) <= now)
            .collect();
        if due.is_empty() {
            println!("nothing due");
            return Ok(false);
        }
        let house = market::default_house(base)?;
        let all = market::research_scans(base, 0, market::as_of_env())?;
        let scans: Vec<_> = all.iter().filter(|s| s.house == house).collect();
        let mut record = None;
        let mut changed = false;
        for (key, p) in due {
            let (made, by) = (at(&p["made"]), at(&p["by"]));
            let raw = text(&p["claim"]);
            let claim = Claim::parse(raw)?;
            if claim.kind == "sold" && market::as_of_env().is_some() {
                println!("{key}: no trade record of this moment to settle it by");
                continue;
            }
            let Some(&last) = scans.iter().find(|s| s.taken >= by) else {
                println!("{key}: waiting for a scan after {}", when(by));
                continue;
            };
            let item = match p["item"].as_u64() {
                Some(id) => u32::try_from(id).map_err(Error::other)?,
                None => claim.id()?,
            };
            let value = if claim.kind == "sold" {
                if record.is_none() {
                    record = Some(trades()?)
                }
                Some(sold(record.as_ref().unwrap(), item, made, by))
            } else {
                let window: Vec<_> = scans
                    .iter()
                    .copied()
                    .filter(|s| made < s.taken && s.taken <= last.taken)
                    .collect();
                claim.measure(item, &window, last)?
            };
            if let Some(value) = value {
                let yes = claim.holds(value);
                let brier = ((num(&p["p"]) - f64::from(yes)).powi(2) * 10000.).round_ties_even() / 10000.;
                println!(
                    "{key} {raw}: {} -> {yes} (said {}, Brier {brier})",
                    claim.said(value),
                    pct(&p["p"])
                );
                p["outcome"] = yes.into();
                p["value"] = market::py_round_1(value).into();
                p["brier"] = brier.into();
            } else {
                println!("{key} {raw}: no value in the scans, void, not scored");
                p["void"] = "the scans give no value for it".into();
            }
            p["resolved"] = now.into();
            changed = true;
        }
        Ok(changed)
    }

    fn display(&self, of: &str) -> io::Result<()> {
        if let Some(t) = market::as_of_env() {
            println!("A replay as of {} with scans up to then.", when(t))
        }
        println!("Journal ({of})");
        if !self.brief.is_null() {
            println!("Brief from {}: {}", when(at(&self.brief["at"])), text(&self.brief["text"]))
        }
        println!("Beliefs:");
        let mut done: Vec<_> = self.predictions.iter().filter(|(_, p)| p["outcome"].is_boolean()).collect();
        done.sort_by_key(|(_, p)| at(&p["resolved"]));
        for (k, b) in &self.beliefs {
            if !b["retired"].is_null() {
                continue;
            }
            let tested = self.predictions.values().filter(|p| p["belief"] == *k).count();
            let scored: Vec<_> = done.iter().filter(|(_, p)| p["belief"] == *k).collect();
            let yes = scored.iter().filter(|(_, p)| p["outcome"] == true).count();
            println!(
                "  {k} {} (since {}, {tested} predictions, {} scored, {yes} came true)",
                text(&b["about"]),
                when(at(&b["at"])),
                scored.len()
            );
            for a in rows(&b["alternatives"]) {
                println!("     {} {}", pct(&a["p"]), text(&a["text"]))
            }
            let evidence = rows(&b["evidence"]);
            let older = evidence.len().saturating_sub(4);
            for e in &evidence[older..] {
                println!("     evidence: {}", text(e))
            }
            if older > 0 {
                println!("     ({older} older: journal_query evidence, subject {k})")
            }
            if let Some(h) = rows(&b["history"]).last() {
                println!("     last changed {}: {}", when(at(&h["at"])), text(&h["why"]))
            }
        }
        println!("Open questions:");
        for (k, q) in &self.questions {
            match text(&q["status"]) {
                "open" => println!(
                    "  {k} {}{}, open since {}",
                    text(&q["text"]),
                    q["belief"].as_str().map(|s| format!(" ({s})")).unwrap_or_default(),
                    when(at(&q["at"]))
                ),
                "deferred" => println!(
                    "  {k} {}: deferred, {}{}",
                    text(&q["text"]),
                    text(&q["reason"]),
                    q["until"]
                        .as_i64()
                        .map(|t| format!(" (until {})", when(t)))
                        .unwrap_or_default()
                ),
                _ => {}
            }
        }
        println!("Predictions open:");
        for (k, p) in &self.predictions {
            let label = format!("{k} ({}) {}", text(&p["belief"]), text(&p["claim"]));
            if open(p) {
                println!("  {label} by {}: {}", when(at(&p["by"])), pct(&p["p"]))
            } else if let Some(v) = p["void"].as_str() {
                println!("  {label}: void, {v}")
            }
        }
        println!("Recently scored:");
        for (k, p) in &done[done.len().saturating_sub(6)..] {
            let raw = text(&p["claim"]);
            println!(
                "  {k} ({}) {raw}: was {}, {} at {} (Brier {})",
                text(&p["belief"]),
                Claim::parse(raw)?.said(num(&p["value"])),
                p["outcome"],
                pct(&p["p"]),
                p["brier"]
            );
        }
        let mut groups: BTreeMap<_, Vec<_>> = BTreeMap::new();
        for (_, p) in done {
            groups.entry(text(&p["author"])).or_default().push(p)
        }
        if groups.is_empty() {
            println!("Predictions scored: none yet.")
        }
        for (author, entries) in &groups {
            let by = if groups.len() == 1 {
                String::new()
            } else if author.is_empty() {
                " before their makers were recorded".into()
            } else {
                format!(" by the {author}")
            };
            let n = entries.len();
            let rate = entries.iter().filter(|p| p["outcome"] == true).count() as f64 / n as f64;
            let mean = entries.iter().map(|p| num(&p["brier"])).sum::<f64>() / n as f64;
            println!(
                "Predictions scored{by}: {n}, mean Brier {mean:.3} (0 perfect), {:.0}% happened, constant forecast scores {:.3}",
                100. * rate,
                rate * (1. - rate)
            );
            for i in 0..5 {
                let band: Vec<_> = entries
                    .iter()
                    .filter(|p| ((num(&p["p"]) * 5.) as usize).min(4) == i)
                    .collect();
                if !band.is_empty() {
                    println!(
                        "  {}%-{}%: {} said, {} happened",
                        i * 20,
                        i * 20 + 20,
                        band.len(),
                        band.iter().filter(|p| p["outcome"] == true).count()
                    )
                }
            }
        }
        Ok(())
    }

    fn update(&mut self, action: &str, s: &str, opts: &BTreeMap<&str, Vec<&str>>, now: i64) -> io::Result<()> {
        let get = |key: &str| opts.get(key).and_then(|v| v.first()).copied();
        let need = |key: &str| {
            get(key)
                .filter(|v| !v.is_empty())
                .ok_or_else(|| Error::other(format!("--{key} required")))
        };
        let deadline = || -> io::Result<i64> {
            let hours = need("hours")?.parse::<f64>().map_err(Error::other)?;
            if !hours.is_finite() || hours <= 0. {
                return Err(Error::other("expected positive hours"));
            }
            Ok((now as f64 + hours * 3600.) as i64)
        };
        if s.is_empty() {
            return Err(Error::other("journal action requires a subject"));
        }
        let msg = match action {
            "belief" => {
                let mut alts = vec![];
                let mut sum = 0.;
                for a in opts.get("alt").into_iter().flatten() {
                    let (label, p) = a
                        .rsplit_once('=')
                        .ok_or_else(|| Error::other("expected explanation=probability"))?;
                    let p = probability(p)?;
                    sum += p;
                    alts.push(json!({"text":label.trim(),"p":p}));
                }
                if !alts.is_empty() && (sum - 1.).abs() > 0.02 {
                    return Err(Error::other(format!(
                        "the explanations' probabilities sum to {sum:.2}, not 1"
                    )));
                }
                let evidence: Vec<_> = opts.get("evidence").into_iter().flatten().map(|s| json!(s)).collect();
                if let Some(b) = self.beliefs.get_mut(s) {
                    let mut change = json!({"at":now,"why":need("why")?});
                    if !alts.is_empty() {
                        change["from"] = b["alternatives"].take();
                        b["alternatives"] = alts.into()
                    }
                    b["evidence"]
                        .as_array_mut()
                        .ok_or_else(|| Error::other("invalid evidence"))?
                        .extend(evidence);
                    b["history"]
                        .as_array_mut()
                        .ok_or_else(|| Error::other("invalid history"))?
                        .push(change);
                    format!("{s} changed")
                } else {
                    if alts.is_empty() {
                        return Err(Error::other("a new belief requires --alt explanation=probability"));
                    }
                    let k = self.key("B")?;
                    self.beliefs.insert(
                        k.clone(),
                        json!({"about":s,"alternatives":alts,"evidence":evidence,"at":now,"history":[],"why":get("why")}),
                    );
                    k
                }
            }
            "retire" => {
                let b = self
                    .beliefs
                    .get_mut(s)
                    .ok_or_else(|| Error::other(format!("no belief {s}")))?;
                b["retired"] = json!({"at":now,"why":need("why")?});
                format!("{s} retired")
            }
            "question" => {
                let k = self.key("Q")?;
                self.questions
                    .insert(k.clone(), json!({"text":s,"belief":get("belief"),"status":"open","at":now}));
                k
            }
            "close" | "defer" => {
                let q = self
                    .questions
                    .get_mut(s)
                    .ok_or_else(|| Error::other(format!("no question {s}")))?;
                if action == "close" {
                    q["answer"] = need("answer")?.into();
                    q["closed"] = now.into();
                    q["status"] = "closed".into();
                } else {
                    q["reason"] = need("reason")?.into();
                    q["until"] = get("hours").map(|_| deadline()).transpose()?.into();
                    q["status"] = "deferred".into();
                }
                format!("{s} {}", text(&q["status"]))
            }
            "predict" => {
                if !self.beliefs.contains_key(s) {
                    return Err(Error::other("a prediction tests a belief"));
                }
                let raw = need("claim")?.trim();
                let item = Claim::parse(raw)?.id()?;
                let mut p = json!({"belief":s,"claim":raw,"item":item,"p":probability(need("p")?)?,"made":now,"by":deadline()?,"why":get("why")});
                if let Ok(author) = std::env::var("WOW_COMPANION_ROUND")
                    && !author.is_empty()
                {
                    p["author"] = author.into()
                }
                let k = self.key("P")?;
                self.predictions.insert(k.clone(), p);
                k
            }
            "withdraw" => {
                let p = self
                    .predictions
                    .get_mut(s)
                    .ok_or_else(|| Error::other(format!("no prediction {s}")))?;
                if !open(p) || at(&p["by"]) <= now {
                    return Err(Error::other(format!("{s} is due or scored: it stands")));
                }
                p["withdrawn"] = json!({"at":now,"why":need("why")?});
                format!("{s} withdrawn")
            }
            "brief" => {
                self.brief = json!({"at":now,"text":s});
                "brief kept".into()
            }
            _ => return Err(Error::other(format!("unknown journal action {action}"))),
        };
        println!("{msg}");
        Ok(())
    }
}

fn probability(word: &str) -> io::Result<f64> {
    word.parse()
        .ok()
        .filter(|p| (0.0..=1.0).contains(p))
        .ok_or_else(|| Error::other("expected probability from 0 to 1"))
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let mut opts: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    let mut words = vec![];
    let mut args = args.iter().map(String::as_str);
    while let Some(arg) = args.next() {
        if arg == "--" {
            words.extend(args);
            break;
        }
        if let Some(flag) = arg.strip_prefix("--") {
            let (k, v) = match flag.split_once('=') {
                Some(pair) => pair,
                None => (flag, args.next().ok_or_else(|| Error::other(format!("missing {arg} value")))?),
            };
            if !matches!(
                k,
                "of" | "alt" | "evidence" | "claim" | "why" | "answer" | "reason" | "hours" | "p" | "belief"
            ) {
                return Err(Error::other(format!("unknown option --{k}")));
            }
            opts.entry(k).or_default().push(v);
        } else {
            words.push(arg)
        }
    }
    let (action, s) = match words.as_slice() {
        [a] => (*a, ""),
        [a, s] => (*a, *s),
        _ => return Err(Error::other("journal ACTION [SUBJECT] [--of NAME]")),
    };
    let slot = std::env::var(wow_companion_settings::AGENT_SLOT).ok();
    let of = opts
        .get("of")
        .map(|v| v[0])
        .or_else(|| slot.as_deref().map(wow_companion_voice::Slot::named))
        .ok_or_else(|| Error::other("Specify --of outside a conversation"))?;
    if of.is_empty() || of.starts_with('-') || !of.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-')) {
        return Err(Error::other("invalid journal name"));
    }
    let base = crate::items::gamedata::home_dir()?;
    let (mut j, _lock) = Journal::locked(of, &base)?;
    let now = market::now_as_of();
    let write = match action {
        "show" | "resolve" => {
            let changed = j.score(&base, now)?;
            j.display(of)?;
            action == "resolve" && changed
        }
        "evidence" => {
            let b = j.beliefs.get(s).ok_or_else(|| Error::other(format!("no belief {s}")))?;
            println!("{s} {} (since {})", text(&b["about"]), when(at(&b["at"])));
            for (i, e) in rows(&b["evidence"]).iter().enumerate() {
                println!("  evidence {}: {}", i + 1, text(e))
            }
            for h in rows(&b["history"]) {
                let was = rows(&h["from"])
                    .iter()
                    .map(|a| format!("{} {}", pct(&a["p"]), text(&a["text"]).chars().take(60).collect::<String>()))
                    .collect::<Vec<_>>()
                    .join("; ");
                println!(
                    "  changed {}: {}{}",
                    when(at(&h["at"])),
                    text(&h["why"]),
                    if was.is_empty() {
                        String::new()
                    } else {
                        format!(" (was {was})")
                    }
                )
            }
            false
        }
        _ => {
            j.update(action, s, &opts, now)?;
            true
        }
    };
    if write {
        wow_companion_settings::replace_file(crate::data::journal(of)?, serde_json::to_vec_pretty(&j)?)?
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn claims_and_trade_invoices() {
        for bad in ["floor 1 < 310", "listed 1 >= 1s", "floor 1 > -", "sold 1 > NaN"] {
            assert!(Claim::parse(bad).is_err())
        }
        let c = Claim::parse("floor 13760<=3s10c").unwrap();
        assert!(c.holds(310.) && !c.holds(311.));
        assert_eq!(c.said(310.), "3s10c");
        let (record, _) = Lua::parse(
            r#"{
            {["ev"]="posted",["name"]="Cloth",["id"]=7},
            {["ev"]="sold",["id"]=7,["at"]=2,["units"]=1},
            {["ev"]="collected",["kind"]="seller",["name"]="Cloth",["at"]=3,["count"]=4}
        }"#,
        )
        .unwrap();
        let events: Vec<_> = record.entries().iter().map(|(_, e)| e.clone()).collect();
        assert_eq!(sold(&events, 7, 1, 2), 1.);
        assert_eq!(sold(&events, 7, 1, 3), 4.);
        assert_eq!(sold(&events, 7, 3, 4), 0.);
    }
}
