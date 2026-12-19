//! Every craft the client knows, priced at a house: facts in columns, for the reader to filter
//! and sort, served as both CLI (`wow-companion crafts ...`) and native MCP
//! (`economy_plan` mode `crafts`).

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    fs, io,
    path::Path,
};

use crate::{
    auctions::{self, DemandCell, DemandRow},
    harvest::{self, HarvestLists, TrainerOffer},
    items::{self, Census, gamedata},
    market::{self, money, py_float_str, py_round},
    market_report,
};

pub(crate) const HOURS: f64 = 48.0;
const GCD: i64 = 1500;

pub(crate) const SKILLS: &[(&str, &str)] = &[
    ("129", "First Aid"),
    ("164", "Blacksmithing"),
    ("165", "Leatherworking"),
    ("171", "Alchemy"),
    ("182", "Herbalism"),
    ("185", "Cooking"),
    ("186", "Mining"),
    ("197", "Tailoring"),
    ("202", "Engineering"),
    ("333", "Enchanting"),
    ("356", "Fishing"),
    ("393", "Skinning"),
];

pub(crate) const COLUMNS: &[&str] = &[
    "spell",
    "name",
    "skill",
    "learn",
    "yellow",
    "grey",
    "how",
    "cooldown_h",
    "shared",
    "makes",
    "makes_name",
    "qty",
    "out_floor_copper",
    "out_listed",
    "filled_day",
    "cheap_day",
    "dear_day",
    "alone_day",
    "bc_mean_copper",
    "bc_median_copper",
    "cost_copper",
    "priced_copper",
    "missing_units",
    "net_if_sold_copper",
    "margin_copper",
    "margin_bc_copper",
    "margin_day_copper",
    "known",
    "inputs",
];

pub(crate) fn skill_name(id: &str) -> Option<&'static str> {
    SKILLS.iter().find(|&&(k, _)| k == id).map(|&(_, v)| v)
}

/// Format a float with CPython `"%g"` semantics (precision `prec`, default 6).
pub(crate) fn py_fmt_g_prec(x: f64, prec: usize) -> String {
    if !x.is_finite() {
        return format!("{x}");
    }
    if x == 0.0 {
        return if x.is_sign_negative() { "-0".into() } else { "0".into() };
    }
    let sign = if x < 0.0 { "-" } else { "" };
    let abs = x.abs();
    let p = prec.max(1);
    let sci = format!("{abs:.w$e}", w = p - 1);
    let Some((mant, exp_s)) = sci.split_once('e') else {
        return format!("{x}");
    };
    let Ok(exp) = exp_s.parse::<i32>() else {
        return format!("{x}");
    };
    if exp >= -4 && exp < p as i32 {
        let frac = (p as i32 - 1 - exp).max(0) as usize;
        let mut s = format!("{abs:.frac$}");
        if s.contains('.') {
            while s.ends_with('0') {
                s.pop();
            }
            if s.ends_with('.') {
                s.pop();
            }
        }
        format!("{sign}{s}")
    } else {
        let mut m = mant.to_owned();
        if m.contains('.') {
            while m.ends_with('0') {
                m.pop();
            }
            if m.ends_with('.') {
                m.pop();
            }
        }
        let exp_sign = if exp < 0 { "-" } else { "+" };
        let exp_abs = exp.unsigned_abs();
        format!("{sign}{m}e{exp_sign}{exp_abs:02}")
    }
}

fn py_fmt_g(x: f64) -> String {
    py_fmt_g_prec(x, 6)
}

fn py_sig3(x: f64) -> f64 {
    py_fmt_g_prec(x, 3).parse::<f64>().unwrap_or(x)
}

#[derive(Clone, Debug, serde::Serialize)]
pub(crate) struct Craft {
    pub(crate) spell: String,
    pub(crate) name: String,
    pub(crate) skill: Option<String>,
    pub(crate) learn: Option<i64>,
    pub(crate) minimum: i64,
    pub(crate) yellow: Option<i64>,
    pub(crate) grey: Option<i64>,
    pub(crate) acquire: Option<String>,
    pub(crate) reagents: Vec<(String, f64)>,
    pub(crate) makes: Vec<(String, i64)>,
    pub(crate) cooldown: i64,
    pub(crate) shared: Option<String>,
    pub(crate) used: Option<String>,
    pub(crate) taught: Vec<String>,
}

fn read_db2_table(name: &str, build: &str) -> io::Result<(Vec<String>, Vec<Vec<String>>)> {
    let path = gamedata::table_path(name, None, build)?;
    let bytes = fs::read(&path)?;
    Ok(gamedata::parse_csv(&bytes))
}

fn col_index(headers: &[String], name: &str) -> io::Result<usize> {
    headers
        .iter()
        .position(|h| h == name)
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, format!("missing DB2 column {name}")))
}

fn get_col<'a>(row: &'a [String], idx: Option<usize>) -> &'a str {
    idx.and_then(|i| row.get(i)).map(String::as_str).unwrap_or("")
}

pub(crate) struct Cooldowns {
    categories: HashMap<String, String>,
    spells: HashMap<String, (i64, Option<String>)>,
}

impl Cooldowns {
    pub(crate) fn get(&self, spell: &str) -> Option<&(i64, Option<String>)> {
        self.spells.get(spell)
    }

    fn category(&self, id: Option<&str>) -> String {
        let id = id.unwrap_or("unknown");
        self.categories.get(id).cloned().unwrap_or_else(|| format!("category {id}"))
    }
}

pub(crate) fn cooldowns(build: &str) -> io::Result<Cooldowns> {
    cooldowns_from(|name| read_db2_table(name, build))
}

fn cooldowns_from(table: impl Fn(&str) -> io::Result<(Vec<String>, Vec<Vec<String>>)>) -> io::Result<Cooldowns> {
    // SpellCategory
    let (sc_h, sc_rows) = table("SpellCategory")?;
    let mut spell_cats: HashMap<String, String> = HashMap::new();
    if !sc_rows.is_empty() {
        let sc_id = col_index(&sc_h, "ID")?;
        let sc_name = col_index(&sc_h, "Name_lang")?;
        for r in &sc_rows {
            spell_cats
                .entry(get_col(r, Some(sc_id)).to_owned())
                .or_insert_with(|| get_col(r, Some(sc_name)).to_owned());
        }
    }
    let mut cooldowns = Cooldowns { categories: spell_cats, spells: HashMap::new() };

    // SpellCategories + SpellCooldowns
    let (sg_h, sg_rows) = table("SpellCategories")?;
    let mut cat_of: HashMap<String, String> = HashMap::new();
    if !sg_rows.is_empty() {
        let sg_spell = col_index(&sg_h, "SpellID")?;
        let sg_cat = col_index(&sg_h, "Category")?;
        let sg_diff = col_index(&sg_h, "DifficultyID")?;
        for r in &sg_rows {
            if get_col(r, Some(sg_diff)) == "0" {
                cat_of.insert(get_col(r, Some(sg_spell)).to_owned(), get_col(r, Some(sg_cat)).to_owned());
            }
        }
    }

    let (cd_h, cd_rows) = table("SpellCooldowns")?;
    if !cd_rows.is_empty() {
        let cd_spell = col_index(&cd_h, "SpellID")?;
        let cd_diff = col_index(&cd_h, "DifficultyID")?;
        let cd_own = col_index(&cd_h, "RecoveryTime")?;
        let cd_shared = col_index(&cd_h, "CategoryRecoveryTime")?;
        for r in &cd_rows {
            if get_col(r, Some(cd_diff)) != "0" {
                continue;
            }
            let own = get_col(r, Some(cd_own)).parse::<i64>().unwrap_or(0);
            let shared = get_col(r, Some(cd_shared)).parse::<i64>().unwrap_or(0);
            let spell = get_col(r, Some(cd_spell));
            if shared > own {
                let cname = cooldowns.category(cat_of.get(spell).map(String::as_str));
                cooldowns.spells.insert(spell.to_owned(), (shared, Some(cname)));
            } else if own != 0 {
                cooldowns.spells.insert(spell.to_owned(), (own, None));
            }
        }
    }

    Ok(cooldowns)
}

/// Profession recipes in client order, followed by item-use crafts.
pub(crate) fn load_crafts(census: &Census) -> io::Result<Vec<Craft>> {
    crafts_from(census, |name| read_db2_table(name, &census.source.client))
}

fn crafts_from(census: &Census, table: impl Fn(&str) -> io::Result<(Vec<String>, Vec<Vec<String>>)>) -> io::Result<Vec<Craft>> {
    let (sr_h, sr_rows) = table("SpellReagents")?;
    let mut reagents: HashMap<String, Vec<(String, f64)>> = HashMap::new();
    if !sr_rows.is_empty() {
        let sr_spell = col_index(&sr_h, "SpellID")?;
        let sr_reag: Vec<Option<usize>> = (0..8).map(|i| sr_h.iter().position(|h| h == &format!("Reagent_{i}"))).collect();
        let sr_cnt: Vec<Option<usize>> = (0..8)
            .map(|i| sr_h.iter().position(|h| h == &format!("ReagentCount_{i}")))
            .collect();
        for r in &sr_rows {
            let spell = get_col(r, Some(sr_spell));
            let mut list = Vec::new();
            for i in 0..8 {
                let item = get_col(r, sr_reag[i]);
                if item != "0" && !item.is_empty() {
                    let cnt = get_col(r, sr_cnt[i]).parse::<i64>().unwrap_or(0) as f64;
                    list.push((item.to_owned(), cnt));
                }
            }
            reagents.insert(spell.to_owned(), list);
        }
    }

    let (se_h, se_rows) = table("SpellEffect")?;
    let mut makes: HashMap<String, Vec<(String, i64)>> = HashMap::new();
    if !se_rows.is_empty() {
        let se_spell = col_index(&se_h, "SpellID")?;
        let se_eff = col_index(&se_h, "Effect")?;
        let se_item = col_index(&se_h, "EffectItemType")?;
        let se_diff = col_index(&se_h, "DifficultyID")?;
        let se_bp = col_index(&se_h, "EffectBasePointsF")?;
        for r in &se_rows {
            if get_col(r, Some(se_eff)) == "24"
                && get_col(r, Some(se_diff)) == "0"
                && !matches!(get_col(r, Some(se_item)), "0" | "")
            {
                let bp = get_col(r, Some(se_bp)).parse::<f64>().unwrap_or(0.0);
                let qty = py_round(bp).max(1);
                makes
                    .entry(get_col(r, Some(se_spell)).to_owned())
                    .or_default()
                    .push((get_col(r, Some(se_item)).to_owned(), qty));
            }
        }
    }

    let cooldowns = cooldowns_from(&table)?;

    // Item effects (`taught` and `used`)
    let mut taught: HashMap<String, Vec<String>> = HashMap::new();
    let mut used_seen: HashSet<String> = HashSet::new();
    let mut used: Vec<(String, String, &BTreeMap<String, String>)> = Vec::new();
    for eff in &census.raw_effects {
        let Some(item_id) = eff.item_id else { continue };
        let trig = eff.row.get("TriggerType").map(String::as_str).unwrap_or("");
        let spell_id = eff.row.get("SpellID").map(String::as_str).unwrap_or("");
        if trig == "6" {
            taught.entry(spell_id.to_owned()).or_default().push(item_id.to_string());
        } else if trig == "0" && makes.contains_key(spell_id) && used_seen.insert(spell_id.to_owned()) {
            used.push((spell_id.to_owned(), item_id.to_string(), &eff.row));
        }
    }

    let need = |ids: &[String]| -> Option<i64> {
        ids.iter()
            .filter_map(|s| s.parse::<u32>().ok())
            .filter_map(|id| census.get(id))
            .filter(|it| it.skill.is_some_and(|s| s != 0))
            .filter_map(|it| it.skill_rank)
            .min()
    };

    let make_craft = |spell: &str,
                      skill: Option<String>,
                      yellow: Option<i64>,
                      grey: Option<i64>,
                      acquire: Option<String>,
                      item: Option<String>|
     -> Craft {
        let (cd, shared) = cooldowns.get(spell).cloned().unwrap_or((0, None));
        let name = spell
            .parse::<u32>()
            .ok()
            .and_then(|id| census.spell_names.get(&id))
            .cloned()
            .unwrap_or_else(|| "?".to_owned());
        let taught_list = taught.get(spell).cloned().unwrap_or_default();
        let learn = match &item {
            Some(it) => need(std::slice::from_ref(it)),
            None => need(&taught_list),
        };
        Craft {
            spell: spell.to_owned(),
            name,
            skill,
            learn,
            minimum: 0,
            yellow,
            grey,
            acquire,
            reagents: reagents.get(spell).cloned().unwrap_or_default(),
            makes: makes.get(spell).cloned().unwrap_or_default(),
            cooldown: cd,
            shared,
            used: item,
            taught: taught_list,
        }
    };

    let (sla_h, sla_rows) = table("SkillLineAbility")?;
    let mut out: Vec<Craft> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    if !sla_rows.is_empty() {
        let sla_spell = col_index(&sla_h, "Spell")?;
        let sla_line = col_index(&sla_h, "SkillLine")?;
        let minimum = sla_h.iter().position(|h| h == "MinSkillLineRank");
        let sla_low = col_index(&sla_h, "TrivialSkillLineRankLow")?;
        let sla_high = col_index(&sla_h, "TrivialSkillLineRankHigh")?;
        let sla_acq = col_index(&sla_h, "AcquireMethod")?;
        for r in &sla_rows {
            let spell = get_col(r, Some(sla_spell));
            let line = get_col(r, Some(sla_line));
            if let Some(sname) = skill_name(line)
                && !seen.contains(spell)
                && (reagents.contains_key(spell) || makes.contains_key(spell))
            {
                seen.insert(spell.to_owned());
                let yellow = get_col(r, Some(sla_low)).parse::<i64>().ok();
                let grey = get_col(r, Some(sla_high)).parse::<i64>().ok();
                let acq = Some(get_col(r, Some(sla_acq)).to_owned());
                let mut craft = make_craft(spell, Some(sname.to_owned()), yellow, grey, acq, None);
                craft.minimum = get_col(r, minimum).parse().unwrap_or_default();
                out.push(craft);
            }
        }
    }

    for (spell, item, e) in used {
        if seen.contains(&spell) {
            continue;
        }
        seen.insert(spell.clone());
        let it = item.parse::<u32>().ok().and_then(|id| census.get(id));
        let skill = it
            .and_then(|i| i.skill)
            .and_then(|s| skill_name(&s.to_string()))
            .map(str::to_owned);
        let mut c = make_craft(&spell, skill, None, None, None, Some(item.clone()));
        let charges = e.get("Charges").and_then(|s| s.parse::<i64>().ok()).unwrap_or(0);
        if charges < 0 {
            let mut next = vec![(item, 1.0 / (-charges as f64))];
            next.extend(c.reagents);
            c.reagents = next;
        }
        let own = e.get("CoolDownMSec").and_then(|s| s.parse::<i64>().ok()).unwrap_or(0);
        let shared = e
            .get("CategoryCoolDownMSec")
            .and_then(|s| s.parse::<i64>().ok())
            .unwrap_or(0);
        if own.max(shared) > c.cooldown {
            c.cooldown = own.max(shared);
            c.shared = if shared > own {
                Some(cooldowns.category(e.get("SpellCategoryID").map(String::as_str)))
            } else {
                None
            };
        }
        out.push(c);
    }

    Ok(out)
}

#[derive(Clone, Debug)]
pub(crate) struct VendorShopOffer {
    pub(crate) price: i64,
    pub(crate) stack: usize,
    pub(crate) seller: String,
    pub(crate) limit: Option<i64>,
}

pub(crate) fn vendor_shops(lists: &HarvestLists) -> HashMap<String, Vec<VendorShopOffer>> {
    let mut out: HashMap<String, Vec<VendorShopOffer>> = HashMap::new();
    for (npc, rows) in &lists.vendors {
        for (&item, r) in rows {
            if r.stock == Some(-1)
                && !r.requires_items()
                && r.currencies.is_empty()
                && let (Some(price), Some(stack)) = (r.price, r.stack)
                && price > 0
                && stack > 0
            {
                out.entry(item.to_string()).or_default().push(VendorShopOffer {
                    price,
                    stack: stack as usize,
                    seller: format!("vendor npc {npc}"),
                    limit: None,
                });
            }
        }
    }
    out
}

/// Least cost for at least `n` units. Each house unit can be used only once.
/// The least cost of `n` units from the house's levels and the vendors' offers.
pub(crate) fn purchase(
    n: usize,
    levels: &[(i64, u64)],
    offers: &[VendorShopOffer],
) -> io::Result<(i64, Vec<(String, usize, i64)>, usize)> {
    let mut costs: HashMap<usize, (i64, Vec<(String, usize, i64)>)> = HashMap::new();
    costs.insert(0, (0, Vec::new()));
    let mut bought = 0usize;
    let mut total = 0i64;
    for &(each, units) in levels {
        let take = (n - bought).min(units as usize);
        for _ in 0..take {
            bought += 1;
            total += each;
            costs.insert(bought, (total, vec![("house".to_owned(), bought, total)]));
        }
        if bought == n {
            break;
        }
    }
    for offer in offers {
        if offer.stack == 0 || offer.price < 0 {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "invalid vendor offer"));
        }
        let available = offer.limit.unwrap_or(-1);
        let unlimited = available == -1;
        let reps = if unlimited {
            1
        } else {
            let max_lots = (available.max(0) as usize) / offer.stack;
            let need_lots = n.div_ceil(offer.stack);
            max_lots.min(need_lots)
        };
        for _ in 0..reps {
            if unlimited {
                for have in 0..n {
                    let Some((cost, plan)) = costs.get(&have).cloned() else { continue };
                    let count = n.min(have + offer.stack);
                    let next_cost = cost + offer.price;
                    let replace = costs.get(&count).is_none_or(|&(cur, _)| next_cost < cur);
                    if replace {
                        let mut next_plan = plan;
                        next_plan.push((offer.seller.clone(), offer.stack, offer.price));
                        costs.insert(count, (next_cost, next_plan));
                    }
                }
            } else {
                for have in (0..n).rev() {
                    let Some((cost, plan)) = costs.get(&have).cloned() else { continue };
                    let count = n.min(have + offer.stack);
                    let next_cost = cost + offer.price;
                    let replace = costs.get(&count).is_none_or(|&(cur, _)| next_cost < cur);
                    if replace {
                        let mut next_plan = plan;
                        next_plan.push((offer.seller.clone(), offer.stack, offer.price));
                        costs.insert(count, (next_cost, next_plan));
                    }
                }
            }
        }
    }
    let got = costs.keys().copied().max().unwrap_or(0);
    let (cost, plan) = costs.remove(&got).unwrap_or((0, Vec::new()));
    Ok((cost, plan, n - got))
}

fn reagent_cost(
    reagents: &[(String, f64)],
    book: &HashMap<u32, Vec<(i64, u64)>>,
    shops: &HashMap<String, Vec<VendorShopOffer>>,
    item_name: impl Fn(&str) -> Option<String>,
) -> io::Result<(Option<i64>, usize, String)> {
    let mut counts: Vec<(String, f64)> = Vec::new();
    for (item, n) in reagents {
        if let Some((_, cur)) = counts.iter_mut().find(|(k, _)| k == item) {
            *cur += n;
        } else {
            counts.push((item.clone(), *n));
        }
    }
    let mut total = 0i64;
    let mut missing = 0usize;
    let mut parts = Vec::new();
    for (item, n) in &counts {
        let lv = item
            .parse::<u32>()
            .ok()
            .and_then(|id| book.get(&id))
            .map(Vec::as_slice)
            .unwrap_or(&[]);
        let offers = shops.get(item).map(Vec::as_slice).unwrap_or(&[]);
        let (cost, plan, short) = purchase(*n as usize, lv, offers)?;
        missing += short;
        total += cost;
        let mut detail = plan
            .iter()
            .map(|(seller, count, _)| format!("{seller} x{count}"))
            .collect::<Vec<_>>()
            .join(", ");
        if !plan.is_empty() {
            detail.push(' ');
            detail.push_str(&money(cost as f64));
        }
        if short > 0 {
            detail.push_str(&format!(" short {short}"));
        }
        let label = item_name(item).unwrap_or_else(|| item.clone());
        parts.push(format!("{label} x{} {}", py_fmt_g(*n), detail.trim()));
    }
    let any_nonzero = counts.iter().any(|(_, v)| *v != 0.0);
    let sum_counts: f64 = counts.iter().map(|(_, v)| *v).sum();
    let priced = if any_nonzero && (missing as f64) < sum_counts {
        Some(total)
    } else {
        None
    };
    Ok((priced, missing, parts.join("; ")))
}

#[derive(Clone, Debug)]
pub(crate) struct CraftRow {
    pub(crate) spell: String,
    pub(crate) name: String,
    pub(crate) skill: String,
    pub(crate) used: Option<String>,
    pub(crate) learn: Option<i64>,
    pub(crate) yellow: Option<i64>,
    pub(crate) grey: Option<i64>,
    pub(crate) how: String,
    pub(crate) cooldown_h: Option<f64>,
    pub(crate) shared: Option<String>,
    pub(crate) makes: Option<String>,
    pub(crate) makes_name: Option<String>,
    pub(crate) qty: Option<i64>,
    pub(crate) out_floor_copper: Option<i64>,
    pub(crate) out_listed: Option<i64>,
    pub(crate) filled_day: Option<f64>,
    pub(crate) cheap_day: Option<f64>,
    pub(crate) dear_day: Option<f64>,
    pub(crate) alone_day: Option<f64>,
    pub(crate) bc_mean_copper: Option<i64>,
    pub(crate) bc_median_copper: Option<i64>,
    pub(crate) cost_copper: Option<i64>,
    pub(crate) priced_copper: Option<i64>,
    pub(crate) missing_units: usize,
    pub(crate) net_if_sold_copper: Option<i64>,
    pub(crate) margin_copper: Option<i64>,
    pub(crate) margin_bc_copper: Option<i64>,
    pub(crate) margin_day_copper: Option<i64>,
    pub(crate) known: Option<i64>,
    pub(crate) inputs: String,
}

impl CraftRow {
    fn rank_key(&self) -> i64 {
        self.learn
            .filter(|&v| v != 0)
            .or_else(|| self.yellow.filter(|&v| v != 0))
            .unwrap_or(0)
    }

    fn tsv_cell(&self, col: &str) -> String {
        match col {
            "spell" => self.spell.clone(),
            "name" => self.name.clone(),
            "skill" => self.skill.clone(),
            "learn" => self.learn.map(|v| v.to_string()).unwrap_or_default(),
            "yellow" => self.yellow.map(|v| v.to_string()).unwrap_or_default(),
            "grey" => self.grey.map(|v| v.to_string()).unwrap_or_default(),
            "how" => self.how.clone(),
            "cooldown_h" => self.cooldown_h.map(py_float_str).unwrap_or_default(),
            "shared" => self.shared.clone().unwrap_or_default(),
            "makes" => self.makes.clone().unwrap_or_default(),
            "makes_name" => self.makes_name.clone().unwrap_or_default(),
            "qty" => self.qty.map(|v| v.to_string()).unwrap_or_default(),
            "out_floor_copper" => self.out_floor_copper.map(|v| v.to_string()).unwrap_or_default(),
            "out_listed" => self.out_listed.map(|v| v.to_string()).unwrap_or_default(),
            "filled_day" => self.filled_day.map(py_float_str).unwrap_or_default(),
            "cheap_day" => self.cheap_day.map(py_float_str).unwrap_or_default(),
            "dear_day" => self.dear_day.map(py_float_str).unwrap_or_default(),
            "alone_day" => self.alone_day.map(py_float_str).unwrap_or_default(),
            "bc_mean_copper" => self.bc_mean_copper.map(|v| v.to_string()).unwrap_or_default(),
            "bc_median_copper" => self.bc_median_copper.map(|v| v.to_string()).unwrap_or_default(),
            "cost_copper" => self.cost_copper.map(|v| v.to_string()).unwrap_or_default(),
            "priced_copper" => self.priced_copper.map(|v| v.to_string()).unwrap_or_default(),
            "missing_units" => self.missing_units.to_string(),
            "net_if_sold_copper" => self.net_if_sold_copper.map(|v| v.to_string()).unwrap_or_default(),
            "margin_copper" => self.margin_copper.map(|v| v.to_string()).unwrap_or_default(),
            "margin_bc_copper" => self.margin_bc_copper.map(|v| v.to_string()).unwrap_or_default(),
            "margin_day_copper" => self.margin_day_copper.map(|v| v.to_string()).unwrap_or_default(),
            "known" => self.known.map(|v| v.to_string()).unwrap_or_default(),
            "inputs" => self.inputs.clone(),
            _ => String::new(),
        }
    }

    fn sort_num(&self, col: &str) -> Option<f64> {
        match col {
            "learn" => self.learn.map(|v| v as f64),
            "yellow" => self.yellow.map(|v| v as f64),
            "grey" => self.grey.map(|v| v as f64),
            "cooldown_h" => self.cooldown_h,
            "qty" => self.qty.map(|v| v as f64),
            "out_floor_copper" => self.out_floor_copper.map(|v| v as f64),
            "out_listed" => self.out_listed.map(|v| v as f64),
            "filled_day" => self.filled_day,
            "cheap_day" => self.cheap_day,
            "dear_day" => self.dear_day,
            "alone_day" => self.alone_day,
            "bc_mean_copper" => self.bc_mean_copper.map(|v| v as f64),
            "bc_median_copper" => self.bc_median_copper.map(|v| v as f64),
            "cost_copper" => self.cost_copper.map(|v| v as f64),
            "priced_copper" => self.priced_copper.map(|v| v as f64),
            "missing_units" => Some(self.missing_units as f64),
            "net_if_sold_copper" => self.net_if_sold_copper.map(|v| v as f64),
            "margin_copper" => self.margin_copper.map(|v| v as f64),
            "margin_bc_copper" => self.margin_bc_copper.map(|v| v as f64),
            "margin_day_copper" => self.margin_day_copper.map(|v| v as f64),
            "known" => self.known.map(|v| v as f64),
            _ => None,
        }
    }

    fn sort_str(&self, col: &str) -> String {
        let raw = self.tsv_cell(col);
        if raw.is_empty() { "~".to_owned() } else { raw }
    }
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn row_of(
    c: &Craft,
    book: &HashMap<u32, Vec<(i64, u64)>>,
    dem: &BTreeMap<u32, DemandCell>,
    covered: f64,
    shops: &HashMap<String, Vec<VendorShopOffer>>,
    trainers: &BTreeMap<i64, BTreeMap<i64, TrainerOffer>>,
    cut: f64,
    item_name: impl Fn(&str) -> Option<String>,
) -> io::Result<CraftRow> {
    let mut how: Vec<String> = c
        .taught
        .iter()
        .map(|i| format!("item {i} ({})", item_name(i).unwrap_or_else(|| "?".into())))
        .collect();
    let spell_i64 = c.spell.parse::<i64>().unwrap_or(-1);
    let mut taught_by: Vec<(i64, Option<i64>)> = Vec::new();
    for (&npc, t) in trainers {
        if let Some(offer) = t.get(&spell_i64) {
            taught_by.push((npc, offer.rank));
        }
    }
    for &(npc, rank) in &taught_by {
        let rank_s = rank.map(|r| r.to_string()).unwrap_or_else(|| "None".into());
        how.push(format!("trainer npc {npc} (rank {rank_s})"));
    }
    let ranks_min = taught_by.iter().filter_map(|&(_, r)| r).min();
    if c.acquire.as_deref() == Some("1") {
        how.push("with the profession".into());
    }
    if let Some(used) = &c.used {
        how.push(format!("using item {used} ({})", item_name(used).unwrap_or_else(|| "?".into())));
    }
    let (priced, missing, inputs) = reagent_cost(&c.reagents, book, shops, &item_name)?;
    let cost = if missing > 0 { None } else { priced };
    let skill = match &c.skill {
        Some(s) if !s.is_empty() => s.clone(),
        _ => {
            if c.used.is_some() {
                "item".to_owned()
            } else {
                String::new()
            }
        }
    };
    let how_str = if how.is_empty() { "none seen".to_owned() } else { how.join("; ") };
    let cooldown_h = if c.cooldown != 0 {
        Some(py_sig3(c.cooldown as f64 / 3.6e6))
    } else {
        None
    };

    let mut row = CraftRow {
        spell: c.spell.clone(),
        name: c.name.clone(),
        skill,
        used: c.used.clone(),
        learn: c.learn.or(ranks_min),
        yellow: c.yellow,
        grey: c.grey,
        how: how_str,
        cooldown_h,
        shared: c.shared.clone(),
        makes: None,
        makes_name: None,
        qty: None,
        out_floor_copper: None,
        out_listed: None,
        filled_day: None,
        cheap_day: None,
        dear_day: None,
        alone_day: None,
        bc_mean_copper: None,
        bc_median_copper: None,
        cost_copper: cost,
        priced_copper: priced,
        missing_units: missing,
        net_if_sold_copper: None,
        margin_copper: None,
        margin_bc_copper: None,
        margin_day_copper: None,
        known: None,
        inputs,
    };

    if c.makes.len() == 1 && c.makes[0].1 > 0 {
        let (item, qty) = &c.makes[0];
        let qty = *qty;
        let item_id = item.parse::<u32>().unwrap_or(0);
        let lv = book.get(&item_id).map(Vec::as_slice).unwrap_or(&[]);
        row.makes = Some(item.clone());
        row.makes_name = Some(item_name(item).unwrap_or_else(|| "?".into()));
        row.qty = Some(qty);
        row.out_floor_copper = lv.first().map(|&(each, _)| each);
        row.out_listed = Some(lv.iter().map(|&(_, n)| n as i64).sum());
        let DemandRow {
            filled_day,
            cheap_day,
            dear_day,
            alone_day,
            bc_mean_copper,
            bc_median_copper,
        } = auctions::demand_row(dem.get(&item_id), covered);
        row.filled_day = filled_day;
        row.cheap_day = cheap_day;
        row.dear_day = dear_day;
        row.alone_day = alone_day;
        row.bc_mean_copper = bc_mean_copper;
        row.bc_median_copper = bc_median_copper.map(|v| v as i64);
        if let Some(&(floor, _)) = lv.first() {
            let net = (qty as f64 * floor as f64 * (1.0 - cut)) as i64;
            row.net_if_sold_copper = Some(net);
            if let Some(cost_val) = cost {
                let margin = net - cost_val;
                row.margin_copper = Some(margin);
                if c.cooldown > GCD {
                    row.margin_day_copper = Some(py_round(margin as f64 * 86_400_000.0 / c.cooldown as f64));
                }
            }
        }
        if let (Some(cost_val), Some(bc_mean)) = (cost, row.bc_mean_copper)
            && bc_mean != 0
        {
            row.margin_bc_copper = Some(py_round(qty as f64 * bc_mean as f64 * (1.0 - cut) - cost_val as f64));
        }
    }
    Ok(row)
}

pub(crate) fn line(r: &CraftRow) -> String {
    let m = |v: Option<i64>| match v {
        None => "-".to_owned(),
        Some(c) => money(c as f64),
    };
    let n_i64 = |v: Option<i64>| match v {
        None => "-".to_owned(),
        Some(x) => py_fmt_g(x as f64),
    };
    let n_f64 = |v: Option<f64>| match v {
        None => "-".to_owned(),
        Some(x) => py_fmt_g(x),
    };
    let rank = if r.yellow.is_some() {
        format!("learn {}, yellow {}", n_i64(r.learn), n_i64(r.yellow))
    } else {
        format!("learn {}", n_i64(r.learn))
    };
    let skill_s = if r.skill.is_empty() { "-" } else { r.skill.as_str() };
    let head = format!("{} {} ({skill_s} {rank}; {})", r.spell, r.name, r.how);
    let cd = match r.cooldown_h {
        Some(ch) if ch != 0.0 => {
            let shared_s = match &r.shared {
                Some(s) if !s.is_empty() => format!(" ({s})"),
                _ => String::new(),
            };
            format!("; cooldown {} h{shared_s}, margin a day {}", py_fmt_g(ch), m(r.margin_day_copper))
        }
        _ => String::new(),
    };
    if r.makes.as_deref().is_none_or(str::is_empty) {
        return format!("{head}: makes nothing; cost {} [{}]{cd}", m(r.cost_copper), r.inputs);
    }
    format!(
        "{head}: makes {} x {}, floor {}, {} listed; a day: filled {}, cheap {}, dear {}, alone {}, bc mean {}; estimated cost {} [{}]; projected margin {}, at bc mean {}{cd}",
        r.qty.unwrap_or(0),
        r.makes_name.as_deref().unwrap_or("?"),
        m(r.out_floor_copper),
        r.out_listed.unwrap_or(0),
        n_f64(r.filled_day),
        n_f64(r.cheap_day),
        n_f64(r.dear_day),
        n_f64(r.alone_day),
        m(r.bc_mean_copper),
        m(r.cost_copper),
        r.inputs,
        m(r.margin_copper),
        m(r.margin_bc_copper),
    )
}

fn known_live(spells: &[String], items: &[String]) -> io::Result<(String, HashSet<String>)> {
    let mut s_sorted: Vec<&str> = spells.iter().map(String::as_str).collect();
    s_sorted.sort_by_key(|s| s.parse::<i64>().unwrap_or(0));
    let mut i_sorted: Vec<&str> = items.iter().map(String::as_str).collect();
    i_sorted.sort_by_key(|s| s.parse::<i64>().unwrap_or(0));
    let lua = format!(
        "local o = {{}}\n\
         for _, i in pairs({{GetProfessions()}}) do\n\
           local name, _, rank = GetProfessionInfo(i)\n\
           o[#o+1] = 'skill ' .. rank .. ' ' .. name\n\
         end\n\
         local k = {{}}\n\
         for _, s in ipairs({{{}}}) do\n\
           if (IsPlayerSpell and IsPlayerSpell(s)) or C_SpellBook.IsSpellKnown(s) then k[#k+1] = s end\n\
         end\n\
         for _, i in ipairs({{{}}}) do\n\
           if C_Item.GetItemCount(i, true) > 0 then k[#k+1] = 'i' .. i end\n\
         end\n\
         o[#o+1] = 'known ' .. table.concat(k, ' ')\n\
         WCAnswer(true, UnitName('player') .. '\\n' .. table.concat(o, '\\n'))\n",
        s_sorted.join(","),
        i_sorted.join(","),
    );
    let out = crate::strip::ask(crate::wire::Ask::Lua(lua), 30.0, None)?;
    let lines: Vec<&str> = out.trim().lines().collect();
    let Some(known_line) = lines.iter().find(|l| l.starts_with("known")) else {
        return Err(io::Error::other(format!(
            "the game did not answer (is the companion running and the game out of a fight?):\n{out}"
        )));
    };
    let got: HashSet<String> = known_line.split_whitespace().skip(1).map(str::to_owned).collect();
    let who: Vec<&str> = lines.into_iter().filter(|l| !l.starts_with("known")).collect();
    Ok((who.join(", "), got))
}

#[derive(Default)]
pub(crate) struct Options {
    pub(crate) house: Option<String>,
    pub(crate) skill: Option<String>,
    pub(crate) rank: Option<(i64, i64)>,
    pub(crate) min_demand: Option<f64>,
    pub(crate) sort: Option<String>,
    pub(crate) known: bool,
    pub(crate) stdout: bool,
}

pub(crate) fn run_text(base: &Path, opts: &Options) -> io::Result<String> {
    let house = match &opts.house {
        Some(h) => market::capitalize(h),
        None => market::capitalize(&market::default_house(base)?),
    };
    let as_of = market::now_as_of();
    let since = as_of - 3 * 86400;
    let scans = market::research_scans(base, since, Some(as_of))?;
    let newest = scans
        .iter()
        .rev()
        .find(|s| s.house == house && s.taken >= since && s.taken <= as_of)
        .ok_or_else(|| io::Error::other(format!("{house}: no scan in the last 3 days")))?;

    let newest_data = newest.data()?;
    let mut book: HashMap<u32, Vec<(i64, u64)>> = HashMap::new();
    for (&item, rows) in &newest_data.items {
        book.insert(item, market_report::levels(rows));
    }
    let hid = market::house_id(base, &house)?;
    let (dem, covered) = match hid {
        Some(h) => auctions::demand(base, h, HOURS, Some(as_of)),
        None => (BTreeMap::new(), 0.0),
    };
    let lists = harvest::vendors_and_trainers()?;
    let shops = vendor_shops(&lists);
    let cut = market::house_cut(&house);
    let census = items::load()?;
    let all_crafts = load_crafts(&census)?;
    let item_name = |s: &str| s.parse::<u32>().ok().and_then(|id| census.name(id)).map(str::to_owned);

    let mut table = Vec::with_capacity(all_crafts.len());
    for c in &all_crafts {
        table.push(row_of(c, &book, &dem, covered, &shops, &lists.trainers, cut, item_name)?);
    }

    let mut lines: Vec<String> = Vec::new();
    if opts.known {
        let spells: Vec<String> = table.iter().filter(|r| r.used.is_none()).map(|r| r.spell.clone()).collect();
        let items_set: HashSet<String> = table.iter().filter_map(|r| r.used.clone()).collect();
        let items_vec: Vec<String> = items_set.into_iter().collect();
        let (who, have) = known_live(&spells, &items_vec)?;
        lines.push(format!("in game: {who}"));
        for r in &mut table {
            let key = match &r.used {
                Some(u) => format!("i{u}"),
                None => r.spell.clone(),
            };
            r.known = Some(i64::from(have.contains(&key)));
        }
    }

    lines.push(format!(
        "{house}: newest scan {:.1} h old; demand from {:.1} h of Blizzard's snapshot pairs (the last {} h); cut {}%",
        (as_of - newest.taken) as f64 / 3600.0,
        covered,
        HOURS as i64,
        py_round(cut * 100.0),
    ));
    lines.push("Historical replacement costs. Projected margins assume all output sells, before deposit losses.".into());

    if !opts.stdout {
        let path = base.join(format!("crafts-{}-{}.tsv", house.to_lowercase(), newest.taken));
        let mut tsv = String::new();
        tsv.push_str(&COLUMNS.join("\t"));
        tsv.push('\n');
        for r in &table {
            let cells: Vec<String> = COLUMNS.iter().map(|c| r.tsv_cell(c)).collect();
            tsv.push_str(&cells.join("\t"));
            tsv.push('\n');
        }
        fs::write(&path, tsv)?;
        lines.push(format!("   {} crafts, one row each: {}", table.len(), path.display()));
        lines.push(format!("   columns: {}", COLUMNS.join(", ")));
    }

    let mut filtered = false;
    let mut keep: Vec<&CraftRow> = table.iter().collect();
    if let Some(sk) = &opts.skill {
        filtered = true;
        let want = skill_name(sk).unwrap_or(sk.as_str()).to_lowercase();
        keep.retain(|r| r.skill.to_lowercase() == want);
    }
    if let Some((lo, hi)) = opts.rank {
        filtered = true;
        keep.retain(|r| {
            let rk = r.rank_key();
            rk >= lo && rk <= hi
        });
    }
    if let Some(min_d) = opts.min_demand {
        filtered = true;
        keep.retain(|r| {
            matches!((r.filled_day, r.cheap_day), (Some(f), Some(c)) if f + c >= min_d)
        });
    }
    if opts.known {
        filtered = true;
        keep.retain(|r| r.known.is_some_and(|v| v != 0));
    }

    if !filtered && opts.sort.is_none() && !opts.stdout {
        return Ok(lines.join("\n"));
    }

    if let Some(col) = &opts.sort {
        if !COLUMNS.contains(&col.as_str()) {
            return Err(io::Error::other(format!("no column {col}: {}", COLUMNS.join(", "))));
        }
        let mut nums: Vec<&CraftRow> = Vec::new();
        let mut rest: Vec<&CraftRow> = Vec::new();
        for r in keep {
            if r.sort_num(col).is_some() {
                nums.push(r);
            } else {
                rest.push(r);
            }
        }
        nums.sort_by(|a, b| {
            let av = -a.sort_num(col).unwrap();
            let bv = -b.sort_num(col).unwrap();
            av.total_cmp(&bv)
        });
        rest.sort_by(|a, b| a.sort_str(col).cmp(&b.sort_str(col)));
        nums.extend(rest);
        keep = nums;
    } else {
        keep.sort_by(|a, b| {
            a.skill
                .cmp(&b.skill)
                .then_with(|| a.rank_key().cmp(&b.rank_key()))
                .then_with(|| a.name.cmp(&b.name))
        });
    }

    lines.push(format!("{} rows; demand units a day of the product:", keep.len()));
    for r in keep {
        lines.push(line(r));
    }
    Ok(lines.join("\n"))
}

pub(crate) fn parse_args(args: &[String]) -> io::Result<Options> {
    let mut opts = Options::default();
    let mut pos = Vec::new();
    let mut i = 0usize;
    while i < args.len() {
        let a = args[i].as_str();
        match a {
            "--known" => opts.known = true,
            "--stdout" => opts.stdout = true,
            "--skill" => {
                i += 1;
                opts.skill = args.get(i).cloned();
            }
            "--rank" => {
                i += 1;
                if let Some(v) = args.get(i) {
                    let (lo_s, hi_s) = v
                        .split_once('-')
                        .ok_or_else(|| io::Error::other(format!("bad --rank {v:?}")))?;
                    let lo = lo_s.parse::<i64>().map_err(|_| io::Error::other(format!("bad --rank {v:?}")))?;
                    let hi = hi_s.parse::<i64>().map_err(|_| io::Error::other(format!("bad --rank {v:?}")))?;
                    opts.rank = Some((lo, hi));
                }
            }
            "--min-demand" => {
                i += 1;
                if let Some(v) = args.get(i) {
                    let d = v.parse::<f64>().map_err(|_| io::Error::other(format!("bad --min-demand {v:?}")))?;
                    opts.min_demand = Some(d);
                }
            }
            "--sort" => {
                i += 1;
                opts.sort = args.get(i).cloned();
            }
            other if other.starts_with("--") => {
                i += 1;
            }
            other => pos.push(other.to_owned()),
        }
        i += 1;
    }
    if let Some(h) = pos.first() {
        opts.house = Some(h.clone());
    }
    Ok(opts)
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let base = wow_companion_settings::resolve_dir()?;
    let opts = parse_args(args)?;
    let out = run_text(&base, &opts)?;
    if !out.is_empty() {
        println!("{out}");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn market_crafts() {
        let tables = BTreeMap::from([
            (
                "SpellName",
                "ID,Name_lang\n19047,Cured Rugged Hide\n19566,Salt Shaker\n18560,Mooncloth\n17187,Transmute: Arcanite\n20040,Lesser Eternal Essence",
            ),
            (
                "SpellReagents",
                "SpellID,Reagent_0,ReagentCount_0,Reagent_1,ReagentCount_1\n19047,8171,1,15409,1\n19566,8150,1\n18560,14256,2\n17187,12359,1,12363,1",
            ),
            (
                "SpellEffect",
                "SpellID,Effect,EffectItemType,DifficultyID,EffectBasePointsF\n19047,24,15407,0,2\n19566,24,15409,0,\n18560,24,14342,0,1\n17187,24,12360,0,1\n20040,24,16202,0,3",
            ),
            (
                "SpellCooldowns",
                "SpellID,DifficultyID,RecoveryTime,CategoryRecoveryTime\n18560,0,342000000,0\n17187,0,0,169200000\n19566,0,0,255600000",
            ),
            (
                "SpellCategories",
                "SpellID,Category,DifficultyID\n17187,310,0\n19566,791,0",
            ),
            (
                "SpellCategory",
                "ID,Name_lang\n310,Transmute - Alchemy\n791,Item - Salt Shaker\n1951,Enchanting",
            ),
            (
                "SkillLineAbility",
                "Spell,SkillLine,TrivialSkillLineRankLow,TrivialSkillLineRankHigh,AcquireMethod\n19047,165,225,235,0\n18560,197,270,300,0\n17187,171,275,290,0",
            ),
        ]);
        let mut census = crate::items::test_synthetic_census(15846, "Salt Shaker");
        let census = &mut census;
        let template = census.rows[&15846].clone();
        for (id, name, skill, rank) in [
            (15846, "Salt Shaker", 165, 250),
            (16203, "Greater Eternal Essence", 0, 0),
            (14526, "Pattern: Mooncloth", 197, 230),
            (15407, "Cured Rugged Hide", 0, 0),
            (8171, "Rugged Hide", 0, 0),
            (15409, "Refined Deeprock Salt", 0, 0),
            (14256, "Felcloth", 0, 0),
            (14342, "Mooncloth", 0, 0),
        ] {
            census.rows.insert(
                id,
                crate::items::Item {
                    id,
                    name: Some(name.into()),
                    skill: Some(skill),
                    skill_rank: Some(rank),
                    ..template.clone()
                },
            );
        }
        census.raw_effects = [
            (15846, "0,19566,0,0,255600000,791"),
            (16203, "0,20040,-1,-1,500,1951"),
            (14526, "6,18560,0,-1,-1,0"),
        ]
        .map(|(id, row)| crate::items::RawItemEffect {
            item_id: Some(id),
            row: "TriggerType,SpellID,Charges,CoolDownMSec,CategoryCoolDownMSec,SpellCategoryID"
                .split(',')
                .zip(row.split(','))
                .map(|(k, v)| (k.into(), v.into()))
                .collect(),
        })
        .into();

        for row in gamedata::parse_csv(tables["SpellName"].as_bytes()).1 {
            census.spell_names.insert(row[0].parse().unwrap(), row[1].clone());
        }
        let mut crafts =
            crafts_from(census, |name| Ok(gamedata::parse_csv(tables[name].as_bytes()))).unwrap();
        crafts.sort_by_key(|c| (c.name.clone(), c.spell.parse::<u32>().unwrap()));
        let craft = |spell: &str| crafts.iter().find(|c| c.spell == spell).unwrap();
        let hide = craft("19047");
        assert_eq!(hide.makes, [("15407".into(), 2)]);
        assert_eq!(
            (hide.skill.as_deref(), hide.learn),
            (Some("Leatherworking"), None)
        );
        let salt = craft("19566");
        assert_eq!(salt.makes, [("15409".into(), 1)]);
        assert_eq!(salt.reagents, [("8150".into(), 1.)]);
        assert_eq!(
            (salt.used.as_deref(), salt.skill.as_deref(), salt.learn),
            (Some("15846"), Some("Leatherworking"), Some(250))
        );
        assert_eq!(
            (salt.cooldown, salt.shared.as_deref()),
            (255600000, Some("Item - Salt Shaker"))
        );
        let moon = craft("18560");
        assert_eq!(
            (moon.cooldown, &moon.shared, moon.learn),
            (342000000, &None, Some(230))
        );
        assert_eq!(moon.taught, ["14526"]);
        let transmute = craft("17187");
        assert_eq!(
            (transmute.cooldown, transmute.shared.as_deref()),
            (169200000, Some("Transmute - Alchemy"))
        );
        let essence = craft("20040");
        assert_eq!(essence.reagents, [("16203".into(), 1.)]);
        assert_eq!(essence.makes, [("16202".into(), 3)]);

        let duration = |ms: u32| match ms {
            0..60000 => format!("{} s", py_fmt_g(ms as f64 / 1000.)),
            60000..3600000 => format!("{} min", market::py_round_1(ms as f64 / 60000.)),
            _ => format!("{} h", market::py_round_1(ms as f64 / 3600000.)),
        };
        for (ms, words) in [(255600000, "71 h"), (500, "0.5 s"), (600000, "10 min")] {
            assert_eq!(duration(ms), words);
        }
        let lines = BTreeMap::from([(19047, vec![165]), (18560, vec![197, 165])]);
        let index = |keys: &dyn Fn(&Craft) -> Vec<u32>| {
            let mut out = BTreeMap::<u32, Vec<u32>>::new();
            for c in &crafts {
                for key in keys(c).into_iter().collect::<std::collections::BTreeSet<_>>() {
                    out.entry(key).or_default().push(c.spell.parse().unwrap());
                }
            }
            out
        };
        let making = index(&|c| c.makes.iter().map(|(i, _)| i.parse().unwrap()).collect());
        let using = index(&|c| c.reagents.iter().map(|(i, _)| i.parse().unwrap()).collect());
        let by_line = index(&|c| {
            lines
                .get(&c.spell.parse::<u32>().unwrap())
                .cloned()
                .unwrap_or_default()
        });
        for c in &crafts {
            let spell = c.spell.parse().unwrap();
            for (item, _) in &c.makes {
                assert!(making[&item.parse::<u32>().unwrap()].contains(&spell))
            }
            for (item, _) in &c.reagents {
                assert!(using[&item.parse::<u32>().unwrap()].contains(&spell))
            }
        }
        assert_eq!(making[&15409], [19566]);
        assert_eq!(using[&16203], [20040]);
        assert_eq!(
            by_line,
            BTreeMap::from([(165, vec![19047, 18560]), (197, vec![18560])])
        );
    }

    #[test]
    fn purchase_picks_cheapest_combination_and_respects_lot_limits() {
        let levels = vec![(10, 2), (25, 3)];
        let vendor = vec![VendorShopOffer {
            price: 60,
            stack: 5,
            seller: "vendor npc 1".into(),
            limit: None,
        }];
        let (cost, plan, short) = purchase(5, &levels, &vendor).unwrap();
        assert_eq!(cost, 60);
        assert_eq!(short, 0);
        assert_eq!(plan, vec![("vendor npc 1".into(), 5, 60)]);

        let (cost2, _, short2) = purchase(3, &levels, &vendor).unwrap();
        assert_eq!(cost2, 45);
        assert_eq!(short2, 0);

        let limited = vec![VendorShopOffer {
            price: 15,
            stack: 2,
            seller: "vendor npc 2".into(),
            limit: Some(2),
        }];
        let (cost3, plan3, short3) = purchase(4, &[(10, 10)], &limited).unwrap();
        assert_eq!(cost3, 35);
        assert_eq!(short3, 0);
        assert_eq!(plan3.len(), 2);
    }

    #[test]
    fn py_fmt_g_matches_cpython() {
        assert_eq!(py_fmt_g(0.0), "0");
        assert_eq!(py_fmt_g(1.0), "1");
        assert_eq!(py_fmt_g(1.5), "1.5");
        assert_eq!(py_fmt_g(24.0), "24");
        assert_eq!(py_fmt_g(1.0 / 3.0), "0.333333");
        assert_eq!(py_sig3(3600000.0 / 3.6e6), 1.0);
        assert_eq!(py_sig3(86400000.0 / 3.6e6), 24.0);
        assert_eq!(py_sig3(172800000.0 / 3.6e6), 48.0);
        assert_eq!(py_sig3(1500.0 / 3.6e6), 0.000417);
    }

    #[test]
    fn row_of_computes_cost_margin_demand_cooldown_and_money_scale_invariance() {
        let hide = Craft {
            minimum: 0,
            spell: "19047".into(),
            name: "Cured Rugged Hide".into(),
            skill: Some("Leatherworking".into()),
            learn: None,
            yellow: Some(225),
            grey: Some(235),
            acquire: Some("0".into()),
            reagents: vec![("8171".into(), 1.0), ("15409".into(), 1.0)],
            makes: vec![("15407".into(), 2)],
            cooldown: 0,
            shared: None,
            used: None,
            taught: vec![],
        };
        let moon = Craft {
            minimum: 0,
            spell: "18560".into(),
            name: "Mooncloth".into(),
            skill: Some("Tailoring".into()),
            learn: Some(230),
            yellow: Some(270),
            grey: Some(300),
            acquire: Some("0".into()),
            reagents: vec![("14256".into(), 2.0)],
            makes: vec![("14342".into(), 1)],
            cooldown: 342_000_000,
            shared: None,
            used: None,
            taught: vec!["14526".into()],
        };
        let book: HashMap<u32, Vec<(i64, u64)>> = HashMap::from([
            (8171, vec![(500, 10)]),
            (15409, vec![(399900, 1), (400000, 5)]),
            (15407, vec![(213500, 117)]),
            (14256, vec![(8000, 1), (9000, 5)]),
            (14342, vec![(630000, 80)]),
        ]);
        let dem = BTreeMap::from([(
            15407u32,
            DemandCell {
                filled: 10,
                cheap: 20,
                dear: 5,
                alone: 1,
                clearing_copper: None,
                bc_mean_copper: Some(211333),
                bc_median_copper: Some(212000),
            },
        )]);
        let no_names = |_: &str| -> Option<String> { None };
        let r = row_of(&hide, &book, &dem, 24.0, &HashMap::new(), &BTreeMap::new(), 0.05, no_names).unwrap();
        assert_eq!(r.cost_copper, Some(400_400));
        assert_eq!(r.margin_copper, Some(py_round(2.0 * 213500.0 * 0.95 - 400_400.0)));
        assert_eq!(r.filled_day, Some(10.0));
        assert_eq!(r.cheap_day, Some(20.0));
        assert_eq!(r.bc_mean_copper, Some(211_333));
        assert_eq!(r.margin_bc_copper, Some(py_round(2.0 * 211_333.0 * 0.95 - 400_400.0)));
        assert!(r.margin_day_copper.is_none());

        let m = row_of(&moon, &book, &BTreeMap::new(), 24.0, &HashMap::new(), &BTreeMap::new(), 0.05, no_names).unwrap();
        assert_eq!(m.cost_copper, Some(17_000));
        assert_eq!(m.margin_copper, Some(py_round(630_000.0 * 0.95 - 17_000.0)));
        assert_eq!(m.margin_day_copper, Some(py_round(m.margin_copper.unwrap() as f64 * 24.0 / 95.0)));
        assert_eq!(m.cheap_day, Some(0.0));

        // Vendor cheaper than book wins.
        let cheap_shop = HashMap::from([(
            "14256".to_owned(),
            vec![VendorShopOffer { price: 100, stack: 1, seller: "vendor npc 1".into(), limit: None }],
        )]);
        let c = row_of(&moon, &book, &BTreeMap::new(), 24.0, &cheap_shop, &BTreeMap::new(), 0.05, no_names).unwrap();
        assert_eq!(c.cost_copper, Some(200));
        assert!(c.inputs.contains("vendor npc 1"));

        // Money-words scale invariance: scaling all prices by 37x changes ONLY coin-named words and `_copper` columns.
        let coin_re = regex::Regex::new(r"-?\b(?:\d+g(?:\d+s)?(?:\d+c)?|\d+s(?:\d+c)?|\d+c)\b").unwrap();
        let make_scaled = |k: i64| {
            let b = HashMap::from([(100u32, vec![(137 * k, 30u64)]), (200u32, vec![(8011 * k, 1u64)])]);
            let d = BTreeMap::from([(
                200u32,
                DemandCell {
                    filled: 4,
                    cheap: 2,
                    dear: 1,
                    alone: 0,
                    clearing_copper: None,
                    bc_mean_copper: Some(8100 * k),
                    bc_median_copper: Some((8011 * k) as u64),
                },
            )]);
            let cr = Craft {
                minimum: 0,
                spell: "1".into(),
                name: "Make".into(),
                skill: Some("Cooking".into()),
                learn: Some(1),
                yellow: Some(5),
                grey: Some(10),
                acquire: Some("1".into()),
                reagents: vec![("100".into(), 2.0)],
                makes: vec![("200".into(), 1)],
                cooldown: 86_400_000,
                shared: None,
                used: None,
                taught: vec![],
            };
            row_of(&cr, &b, &d, 24.0, &HashMap::new(), &BTreeMap::new(), 0.05, no_names).unwrap()
        };
        let r1 = make_scaled(1);
        let r37 = make_scaled(37);
        let s1 = line(&r1);
        let s37 = line(&r37);
        let l1 = coin_re.replace_all(&s1, "<coins>");
        let l37 = coin_re.replace_all(&s37, "<coins>");
        assert!(l1.contains("<coins>"));
        assert_eq!(l1, l37, "money said bare in crafts line");
        for &col in COLUMNS {
            let raw1 = r1.tsv_cell(col);
            let raw37 = r37.tsv_cell(col);
            let c1 = coin_re.replace_all(&raw1, "<coins>");
            let c37 = coin_re.replace_all(&raw37, "<coins>");
            if c1 != c37 {
                assert!(col.contains("copper"), "column {col} moved with price without saying copper: {c1} -> {c37}");
            }
        }
    }
}
