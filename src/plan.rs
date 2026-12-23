//! Live profession planning. Reserve the complete material bill before emitting any errands.
//! Yellow and green skill advances use the client's yellow and grey thresholds.
use crate::{
    crafts::{self, Craft, VendorShopOffer},
    harvest::{self, HarvestLists},
    items::{self, Census},
    market::{self, ScanData, money},
    market_report::levels,
};
use std::{
    collections::{BTreeMap as Map, BTreeSet as Set},
    io::{self, Error},
};

const FAVOR: i64 = 3402;
const LIVE: &str = r#"
local L, spells, items, crates, npcs = LINE, {SPELLS}, {ITEMS}, {CRATES}, {NPCS}
local o = {}
for _, i in pairs({GetProfessions()}) do
  local _, _, rank, _, _, _, line = GetProfessionInfo(i)
  if line == L then o[#o+1] = 'skill ' .. rank end
end
local k = {}
for _, s in ipairs(spells) do
  if (IsPlayerSpell and IsPlayerSpell(s)) or C_SpellBook.IsSpellKnown(s) then
    k[#k+1] = s
    local ok, req = pcall(C_TradeSkillUI.GetRecipeRequirements, s)
    assert(ok, 'recipe requirements unavailable')
    for _, r in ipairs(req or {}) do o[#o+1] = 'station ' .. s .. ' ' .. tostring(r.name) end
  end
end
o[#o+1] = 'known ' .. table.concat(k, ' ')
for _, i in ipairs(items) do
  -- this character's bags and bank; with an alts addon (WC.Alts) installed, its mail and
  -- the other characters' too (to mail over)
  local b = C_Item.GetItemCount(i)
  local k, m = C_Item.GetItemCount(i, true) - b, 0
  if WC.Alts then
    local _, rows = WC.Alts.Count(i)
    for _, r in ipairs(rows or {}) do
      if r.me then m = r.mail
      elseif r.total > 0 and r.faction == UnitFactionGroup('player') then
        o[#o+1] = 'alt ' .. i .. ' ' .. r.total .. ' ' .. r.name
      end
    end
  end
  if C_Item.IsEquippedItem(i) then o[#o+1] = 'equipped ' .. i end
  if b + k + m > 0 then o[#o+1] = 'have ' .. i .. ' ' .. b .. ' ' .. k .. ' ' .. m end
end
local src = WC.Use('itemSource')
for _, id in ipairs(npcs) do
  local name = src and src.npcName and src.npcName(id)
  if name then o[#o+1] = 'npcname ' .. id .. ' ' .. name end
end
for _, c in ipairs(crates) do
  local d = C_TooltipInfo.GetItemByID(c)
  for _, l in ipairs(d and d.lines or {}) do
    for n, what in tostring(l.leftText):gmatch('%- (%d+) ([^\n|]+)') do o[#o+1] = 'bundle ' .. c .. ' ' .. n .. ' ' .. what end
  end
end
-- Harvest's own name for this character: whom its journal's vendor lists were shown to
o[#o+1] = 'character ' .. (HarvestCharacterDB and HarvestCharacterDB.id or '')
local ci = C_CurrencyInfo.GetCurrencyInfo(3402)
o[#o+1] = 'favor ' .. assert(ci and ci.quantity, 'Favor unavailable')
o[#o+1] = 'gold ' .. GetMoney()
o[#o+1] = 'complete'
WCAnswer(true, table.concat(o, '\n'))
"#;

type Counts = Map<String, i64>;
fn number(s: &str) -> io::Result<i64> {
    s.parse().map_err(Error::other)
}
fn id(s: &str) -> io::Result<u32> {
    s.parse().map_err(Error::other)
}
fn quote(s: &str) -> String {
    format!(
        "\"{}\"",
        s.replace('\\', "\\\\")
            .replace('"', "\\\"")
            .replace('\n', "\\n")
            .replace('\r', "\\r")
    )
}
fn qty(items: &Counts, i: &str) -> i64 {
    items.get(i).copied().unwrap_or_default()
}
fn item_name(c: &Census, i: &str) -> String {
    i.parse()
        .ok()
        .and_then(|id| c.name(id))
        .map(str::to_owned)
        .unwrap_or_else(|| format!("item {i}"))
}
fn list(ids: impl IntoIterator<Item = String>) -> String {
    ids.into_iter().collect::<Vec<_>>().join(",")
}

#[derive(Default)]
struct Player {
    skill: i64,
    gold: i64,
    favor: i64,
    who: String,
    have: Counts,
    bank: Counts,
    mail: Counts,
    alts: Map<String, Vec<(String, i64)>>,
    known: Set<String>,
    equipped: Set<String>,
    station: Set<String>,
    bundles: Map<String, Vec<(i64, String)>>,
    npcs: Map<String, String>,
}

impl Player {
    fn parse(text: &str) -> io::Result<Self> {
        let mut p = Self::default();
        let mut fields = Set::new();
        for line in text.lines() {
            let words = line.split_whitespace().collect::<Vec<_>>();
            if let Some(&key) = words.first() {
                fields.insert(key);
            }
            match words.as_slice() {
                ["skill", rank] => p.skill = number(rank)?,
                ["favor", n] => p.favor = number(n)?,
                ["gold", n] => p.gold = number(n)?,
                ["character", who] => p.who = who.to_string(),
                ["known", ids @ ..] => p.known.extend(ids.iter().map(|s| s.to_string())),
                ["station", spell, ..] => {
                    p.station.insert(spell.to_string());
                }
                ["equipped", i] => {
                    p.equipped.insert(i.to_string());
                }
                ["have", i, a, b, m] => {
                    p.have.insert(i.to_string(), number(a)?);
                    p.bank.insert(i.to_string(), number(b)?);
                    p.mail.insert(i.to_string(), number(m)?);
                }
                ["alt", i, n, name @ ..] => p.alts.entry(i.to_string()).or_default().push((name.join(" "), number(n)?)),
                ["bundle", i, n, name @ ..] => p.bundles.entry(i.to_string()).or_default().push((number(n)?, name.join(" "))),
                ["npcname", i, name @ ..] => {
                    p.npcs.insert(i.to_string(), name.join(" "));
                }
                ["complete"] | [] => {}
                _ => return Err(Error::other(format!("unexpected character data: {line}"))),
            }
        }
        if p.who.is_empty()
            || !["skill", "known", "gold", "favor", "complete"]
                .iter()
                .all(|k| fields.contains(k))
        {
            return Err(Error::other("Incomplete character data. Refresh before planning."));
        }
        Ok(p)
    }
    fn held(&self, item: &str) -> i64 {
        qty(&self.have, item) + qty(&self.bank, item) + qty(&self.mail, item)
    }
}

#[derive(Default)]
struct Book {
    house: String,
    levels: Map<String, Vec<(i64, u64)>>,
    vendors: Map<String, Vec<VendorShopOffer>>,
    favor: Map<String, Vec<(i64, VendorShopOffer)>>,
}
impl Book {
    fn load(house: String, data: &ScanData, shops: &HarvestLists, who: &str) -> io::Result<Self> {
        let mut book = Self {
            house,
            ..Self::default()
        };
        for entry in data.iter() {
            let (i, listed) = entry?;
            book.levels.insert(i.to_string(), levels(&listed.rows));
        }
        for (npc, rows) in &shops.vendors {
            for (i, v) in rows {
                let (Some(price), Some(stack), Some(stock)) = (shops.price(who, *npc, v), v.stack, v.stock) else {
                    continue;
                };
                if v.requires_items() || v.currencies.keys().any(|&k| k != FAVOR) || stack <= 0 || stock != -1 && stock < stack {
                    continue;
                }
                let offer = VendorShopOffer {
                    price,
                    stack: stack as usize,
                    seller: npc.to_string(),
                    limit: Some(stock),
                };
                if let Some(&favor) = v.currencies.get(&FAVOR) {
                    book.favor.entry(i.to_string()).or_default().push((favor, offer));
                } else {
                    book.vendors.entry(i.to_string()).or_default().push(offer)
                }
            }
        }
        for offers in book.vendors.values_mut() {
            offers.sort_by(|a, b| (a.price, a.stack, &a.seller, a.limit).cmp(&(b.price, b.stack, &b.seller, b.limit)))
        }
        Ok(book)
    }
    fn buy(&self, p: &Player, item: &str, n: i64) -> io::Result<(i64, Vec<(String, usize, i64)>, usize)> {
        let owned = p.held(item) + p.alts.get(item).into_iter().flatten().map(|a| a.1).sum::<i64>();
        crafts::purchase(
            (n - owned).max(0) as usize,
            self.levels.get(item).map_or(&[], Vec::as_slice),
            self.vendors.get(item).map_or(&[], Vec::as_slice),
        )
    }
    fn cost(&self, p: &Player, item: &str, n: i64) -> io::Result<Option<i64>> {
        let (cost, _, short) = self.buy(p, item, n)?;
        Ok((short == 0).then_some(cost))
    }
}

struct Step {
    text: String,
    fields: String,
    needs: Set<usize>,
    cost: i64,
}

#[derive(Default)]
struct Plan {
    steps: Vec<Step>,
    last: Map<String, usize>,
    action: Option<usize>,
    missing: bool,
}

fn have(item: &str, n: i64) -> String {
    format!("done={{have={{item={item},count={n}}}}}")
}
impl Plan {
    fn add(&mut self, text: String, fields: String, cost: i64, items: &[&str], action: bool) {
        let mut needs: Set<_> = items.iter().filter_map(|&i| self.last.get(i).copied()).collect();
        let index = self.steps.len() + 1;
        if action {
            needs.extend(self.action.replace(index));
        } else {
            self.last.insert(items[0].into(), index);
        }
        self.steps.push(Step {
            text,
            fields,
            needs,
            cost,
        });
    }
    fn acquire(&mut self, wanted: &Counts, p: &Player, book: &Book, name: impl Fn(&str) -> String) -> io::Result<()> {
        for (i, &n) in wanted {
            let mut held = qty(&p.have, i);
            let item = name(i);
            let sources = [
                ("bank", qty(&p.bank, i), "out of the bank"),
                ("mailbox", qty(&p.mail, i), "from the mailbox"),
            ];
            for (where_, count, what) in sources {
                let take = count.min(n - held);
                if take > 0 {
                    held += take;
                    self.add(
                        format!("Take {take} {item} {what}"),
                        format!("place={{nearest='{where_}'}},{}", have(i, held)),
                        0,
                        &[i],
                        false,
                    );
                }
            }
            for (who, count) in p.alts.get(i).into_iter().flatten() {
                let take = (*count).min(n - held);
                if take > 0 {
                    held += take;
                    self.add(
                        format!("Mail {take} {item} from {who}, then collect it"),
                        format!("place={{nearest='mailbox'}},{}", have(i, held)),
                        0,
                        &[i],
                        false,
                    );
                }
            }
            let (_, lots, short) = book.buy(p, i, n)?;
            let mut purchases = Vec::<(String, i64, i64)>::new();
            for (seller, count, cost) in lots {
                if let Some(row) = purchases.iter_mut().find(|r| r.0 == seller) {
                    row.1 += count as i64;
                    row.2 += cost
                } else {
                    purchases.push((seller, count as i64, cost))
                }
            }
            for (seller, count, cost) in purchases {
                held += count;
                if seller == "house" {
                    let note = format!(
                        "{} quote {}. Review live terms before buying.",
                        book.house,
                        money(cost as f64)
                    );
                    self.add(
                        format!("Buy {count} {item} at the auction house"),
                        format!(
                            "place={{nearest='auction'}},note={},done={{bought={{item={i},count={count},house={}}}}}",
                            quote(&note),
                            quote(&book.house)
                        ),
                        cost,
                        &[i],
                        false,
                    );
                    self.add(
                        format!("Take {count} {item} from the mailbox"),
                        format!("place={{nearest='mailbox'}},{}", have(i, held)),
                        0,
                        &[i],
                        false,
                    );
                } else {
                    let npc = p.npcs.get(&seller).unwrap_or(&seller);
                    self.add(
                        format!("Buy {count} {item} from {npc}"),
                        format!("place={{npc={seller}}},{}", have(i, held)),
                        cost,
                        &[i],
                        false,
                    );
                }
            }
            if short > 0 {
                self.missing = true;
                self.add(
                    format!("Short {short} {item} after available stock"),
                    String::new(),
                    0,
                    &[i],
                    false,
                )
            }
        }
        Ok(())
    }
    fn total(&self) -> i64 {
        self.steps.iter().map(|s| s.cost).sum()
    }
    fn errands(&self, name: &str, after: Option<&str>, gold: i64) -> io::Result<String> {
        if self.steps.is_empty() || name.is_empty() || after == Some(name) {
            return Err(Error::other("empty or circular plan"));
        }
        if self.missing || self.total() > gold {
            return Err(Error::other("Missing supplies or insufficient gold. Errands unchanged."));
        }
        let mut rows = vec![];
        let name = quote(name);
        for (index, row) in self.steps.iter().enumerate() {
            let mut fields = vec![
                format!("plan={name}"),
                format!("step={}", index + 1),
                format!("text={}", quote(&row.text)),
                row.fields.clone(),
            ];
            if let Some(s) = after {
                fields.push(format!("after={}", quote(s)))
            }
            if !row.needs.is_empty() {
                fields.push(format!("wait={{{}}}", list(row.needs.iter().map(usize::to_string))))
            }
            rows.push(format!("{{{}}}", fields.join(",")));
        }
        Ok(format!(
            "local E, name = WC.Errands, {name}{}",
            r#"
local old, ids = E.Plan(name), {}
local ok, why = pcall(function()
  for i, e in ipairs({
%s
  }) do
    if e.wait then
      e.needs = {}
      for j, k in ipairs(e.wait) do e.needs[j] = assert(ids[k], "missing prerequisite") end
      e.wait = nil
    end
    ids[i] = assert(E.Add(e))
  end
end)
if not ok then
  for i = #ids, 1, -1 do E.Remove(ids[i]) end
  return WCAnswer(false, tostring(why))
end
for _, e in ipairs(old) do if not e.everyone then E.Remove(e.id) end end
local routed, reason = E.Route(name)
WCAnswer(routed ~= nil, tostring(routed or reason))
"#
            .replace("%s", &rows.join(",\n"))
        ))
    }
}

fn chance(r: &Craft, rank: i64) -> f64 {
    let (Some(yellow), Some(grey)) = (r.yellow, r.grey) else {
        return 0.;
    };
    if rank >= grey || rank < r.minimum {
        0.
    } else if rank <= yellow {
        1.
    } else {
        (grey - rank) as f64 / (grey - yellow) as f64
    }
}
fn reserve(wanted: &mut Counts, r: &Craft, tries: i64) {
    for (i, q) in &r.reagents {
        *wanted.entry(i.clone()).or_default() += *q as i64 * tries
    }
}

struct Goal<'a> {
    craft: &'a Craft,
    need: i64,
    pattern: Option<String>,
    vendor: Option<(i64, VendorShopOffer)>,
}

fn goal<'a>(r: &'a Craft, p: &Player, book: &Book, c: &Census) -> io::Result<Option<Goal<'a>>> {
    let [(output, _)] = r.makes.as_slice() else {
        return Err(Error::other(format!("No single output for {}", r.name)));
    };
    if p.held(output) > 0 || p.equipped.contains(output) {
        println!("{} already owned", r.name);
        return Ok(None);
    }
    let mut g = Goal {
        craft: r,
        need: r.minimum,
        pattern: None,
        vendor: None,
    };
    if !p.known.contains(&r.spell) {
        let mut choices = vec![];
        for i in &r.taught {
            if let Some(cost) = book.cost(p, i, 1)? {
                choices.push((0, cost, i, None))
            }
            for (favor, offer) in book.favor.get(i).into_iter().flatten() {
                choices.push((*favor, offer.price, i, Some((*favor, offer.clone()))));
            }
        }
        let Some((_, _, i, vendor)) = choices.into_iter().min_by_key(|(f, c, i, _)| (*f, *c, *i)) else {
            return Err(Error::other(format!(
                "No source for the pattern for {}. Check harvest_query trainers for spell {}.",
                r.name, r.spell
            )));
        };
        g.need = g.need.max(c.get(id(i)?).and_then(|it| it.skill_rank).unwrap_or_default());
        g.pattern = Some(i.clone());
        g.vendor = vendor;
    }
    Ok(Some(g))
}

struct Delivery {
    crate_id: String,
    bundle: String,
    per: i64,
    sealed: String,
    count: i64,
    remaining: i64,
    npc: String,
    need: i64,
}

fn delivery(
    p: &Player,
    c: &Census,
    shops: &HarvestLists,
    book: &Book,
    goals: &[Goal],
    wanted: &mut Counts,
) -> io::Result<Option<Delivery>> {
    let need: i64 = goals.iter().filter_map(|g| Some(g.vendor.as_ref()?.0)).sum();
    if need <= p.favor {
        return Ok(None);
    }
    let npc = goals.iter().find_map(|g| Some(g.vendor.as_ref()?.1.seller.clone())).unwrap();
    let mut options = vec![];
    for i in 248682..248714 {
        let Some(it) = c.get(i) else { continue };
        let Some(tier) = ["Apprentice", "Journeyman", "Expert", "Artisan", "Elite"]
            .iter()
            .position(|&t| it.name.as_ref().is_some_and(|s| s.contains(t)))
        else {
            continue;
        };
        let Some(quality) = it.quality else { continue };
        let sealed = 248765 + 5 * (quality - 1) + tier as i64;
        let Some(reward) = shops.reward(sealed, FAVOR) else { continue };
        let count = (need - p.favor + reward - 1) / reward;
        let sealed = sealed.to_string();
        let remaining = (count - p.held(&sealed)).max(0);
        if remaining == 0 {
            options.push((0, i, i, 0, count, sealed, remaining));
            continue;
        }
        let Some(price) = book.cost(p, &i.to_string(), remaining)? else {
            continue;
        };
        for (n, what) in p.bundles.get(&i.to_string()).into_iter().flatten() {
            if let [item] = c.named(what).as_slice()
                && let Some(fill) = book.cost(p, &item.to_string(), n * remaining)?
            {
                options.push((price + fill, i, *item, *n, count, sealed.clone(), remaining))
            }
        }
    }
    let Some((_, i, item, per, count, sealed, remaining)) = options.into_iter().min() else {
        return Err(Error::other("No complete crate source with measured Favor rewards"));
    };
    *wanted.entry(sealed.clone()).or_default() += count - remaining;
    *wanted.entry(i.to_string()).or_default() += remaining;
    *wanted.entry(item.to_string()).or_default() += per * remaining;
    Ok(Some(Delivery {
        crate_id: i.to_string(),
        bundle: item.to_string(),
        per,
        sealed,
        count,
        remaining,
        npc,
        need,
    }))
}

enum Action<'a> {
    Level(&'a Craft, i64, i64, i64),
    Goal(Goal<'a>),
}

fn schedule<'a>(
    p: &Player,
    c: &Census,
    book: &Book,
    goals: Vec<Goal<'a>>,
    target: i64,
    recipes: &'a [Craft],
    wanted: &mut Counts,
) -> io::Result<Vec<Action<'a>>> {
    let fillers: Vec<_> = recipes
        .iter()
        .filter(|r| {
            p.known.contains(&r.spell)
                && !p.station.contains(&r.spell)
                && !r.reagents.is_empty()
                && r.makes.len() == 1
                && !goals.iter().any(|g| g.craft.spell == r.spell)
        })
        .collect();
    let mut rank = p.skill;
    let risk = 0.1 / (target - rank).max(1) as f64;
    let mut actions = vec![];
    for goal in goals.into_iter().map(Some).chain([None]) {
        let mark = goal.as_ref().map_or(target, |g| g.need);
        while rank < mark {
            let mut best = None;
            'choice: for &r in &fillers {
                let prob = chance(r, rank);
                if prob <= 0. {
                    continue;
                }
                let tries = if prob == 1. {
                    1
                } else {
                    (risk.ln() / (-prob).ln_1p()).ceil() as i64
                };
                let (out, n) = &r.makes[0];
                let Some(credit) = c.get(id(out)?).and_then(|it| it.sell) else {
                    continue;
                };
                let mut delta = -credit * n * tries;
                for (i, q) in &r.reagents {
                    let have = qty(wanted, i);
                    let Some(cost) = book.cost(p, i, have + *q as i64 * tries)? else {
                        continue 'choice;
                    };
                    delta += cost - book.cost(p, i, have)?.unwrap();
                }
                if best.is_none_or(|(d, old, _): (i64, &Craft, i64)| (delta, &r.spell) < (d, &old.spell)) {
                    best = Some((delta, r, tries))
                }
            }
            let (_, r, tries) =
                best.ok_or_else(|| Error::other(format!("No completely sourced levelling recipe at skill {rank}")))?;
            reserve(wanted, r, tries);
            if let Some(Action::Level(prev, _, to, n)) = actions.last_mut()
                && prev.spell == r.spell
            {
                *to += 1;
                *n += tries;
            } else {
                actions.push(Action::Level(r, rank, rank + 1, tries))
            }
            rank += 1;
        }
        if let Some(g) = goal {
            if chance(g.craft, rank) == 1. {
                rank += 1
            }
            actions.push(Action::Goal(g))
        }
    }
    Ok(actions)
}

fn build(
    c: &Census,
    p: &Player,
    shops: &HarvestLists,
    book: &Book,
    recipes: &[Craft],
    goals: Vec<Goal>,
    target: i64,
    skill: &str,
) -> io::Result<Plan> {
    let mut wanted = Counts::new();
    let delivery = delivery(p, c, shops, book, &goals, &mut wanted)?;
    for g in &goals {
        reserve(&mut wanted, g.craft, 1);
        if let Some(i) = &g.pattern
            && g.vendor.is_none()
        {
            *wanted.entry(i.clone()).or_default() += 1
        }
    }
    let actions = schedule(p, c, book, goals, target, recipes, &mut wanted)?;
    let name = |i: &str| item_name(c, i);
    let mut plan = Plan::default();
    plan.acquire(&wanted, p, book, name)?;
    if let Some(Delivery {
        crate_id,
        bundle,
        per,
        sealed,
        count,
        remaining,
        npc,
        need,
    }) = delivery
    {
        if remaining > 0 {
            plan.add(
                format!("Fill {remaining} {} with {per} {} each", name(&crate_id), name(&bundle)),
                have(&sealed, count),
                0,
                &[&crate_id, &bundle],
                true,
            );
        }
        plan.add(
            format!(
                "Hand in {count} {} to {} for Favor",
                name(&sealed),
                p.npcs.get(&npc).unwrap_or(&npc)
            ),
            format!("place={{npc={npc}}},done={{currency={{id={FAVOR},count={need}}}}}"),
            0,
            &[&sealed],
            true,
        );
    }
    for a in actions {
        match a {
            Action::Level(r, from, to, n) => {
                let deps = r.reagents.iter().map(|(i, _)| i.as_str()).collect::<Vec<_>>();
                plan.add(
                    format!("Craft {} from {from} until {skill} {to} (reserve up to {n} attempts)", r.name),
                    format!("done={{skill={{name={},rank={to}}}}}", quote(skill)),
                    0,
                    &deps,
                    true,
                );
            }
            Action::Goal(g) => {
                let r = g.craft;
                if let Some(i) = g.pattern {
                    if let Some((favor, offer)) = g.vendor {
                        let npc = offer.seller;
                        plan.add(
                            format!(
                                "Buy {} {} from {} ({favor} Favor)",
                                offer.stack,
                                name(&i),
                                p.npcs.get(&npc).unwrap_or(&npc)
                            ),
                            format!("place={{npc={npc}}},{}", have(&i, offer.stack as i64)),
                            offer.price,
                            &[&i],
                            true,
                        );
                    }
                    plan.add(
                        format!("Learn {}", name(&i)),
                        format!("done={{known={{spell={}}}}}", r.spell),
                        0,
                        &[&i],
                        true,
                    );
                }
                let deps = r.reagents.iter().map(|(i, _)| i.as_str()).collect::<Vec<_>>();
                let (out, n) = &r.makes[0];
                plan.add(format!("Craft {}", r.name), have(out, *n), 0, &deps, true);
            }
        }
    }
    Ok(plan)
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let mut args = args.iter().map(String::as_str);
    let mut words = vec![];
    let mut opts = Map::new();
    while let Some(s) = args.next() {
        if matches!(s, "--errands" | "--plan" | "--after") {
            opts.insert(s, args.next().ok_or_else(|| Error::other(format!("{s} needs a value")))?);
        } else {
            words.push(s)
        }
    }
    let [line, target, wants @ ..] = words.as_slice() else {
        return Err(Error::other(
            "plan PROFESSION TARGET [CRAFT ...] [--errands FILE] [--plan NAME] [--after PLAN]",
        ));
    };
    let &(line, skill) = crafts::SKILLS
        .iter()
        .find(|(i, n)| i == line || n == line)
        .ok_or_else(|| Error::other("unknown profession"))?;
    let mut target = number(target)?;
    let base = wow_companion_settings::resolve_dir()?;
    let house = market::default_house(&base)?;
    let scan = market::research_scans(&base, 0, market::as_of_env())?
        .into_iter()
        .rev()
        .find(|s| s.house == house)
        .ok_or_else(|| Error::other(format!("no {house} scan archived")))?;
    let c = items::load()?;
    let recipes: Vec<_> = crafts::load_crafts(&c)?
        .into_iter()
        .filter(|r| r.skill.as_deref() == Some(skill) && r.used.is_none())
        .collect();
    let mut goals = vec![];
    let mut seen = Set::new();
    let mut items = Set::new();
    for what in wants {
        let hits: Vec<_> = recipes
            .iter()
            .filter(|r| r.spell == *what || r.name.eq_ignore_ascii_case(what))
            .collect();
        let &[r] = hits.as_slice() else {
            return Err(Error::other(format!("no single {skill} recipe named {what}")));
        };
        if seen.insert(&r.spell) {
            items.extend(r.taught.iter().cloned());
            items.extend(r.makes.iter().map(|(i, _)| i.clone()));
            goals.push(r);
        }
    }
    let shops = harvest::vendors_and_trainers()?;
    let crates: Vec<_> = (248682..248714)
        .filter(|&i| c.name(i).is_some())
        .map(|i| i.to_string())
        .collect();
    items.extend(recipes.iter().flat_map(|r| r.reagents.iter().map(|(i, _)| i.clone())));
    items.extend(crates.iter().cloned());
    items.extend((248765..248780).map(|i| i.to_string()));
    let npcs = shops
        .vendors
        .iter()
        .filter(|(_, rows)| rows.keys().any(|i| items.contains(&i.to_string())))
        .map(|(n, _)| n.to_string());
    let lua = LIVE
        .replace("LINE", line)
        .replace("SPELLS", &list(recipes.iter().map(|r| r.spell.clone())))
        .replace("NPCS", &list(npcs))
        .replace("ITEMS", &list(items))
        .replace("CRATES", &list(crates));
    let read = |code| crate::strip::ask(crate::wire::Ask::Lua(code), 30.0, None);
    read(lua.clone())?; // Prime crate tooltips before reading their contents.
    let p = Player::parse(&read(lua)?)?;
    let book = Book::load(house, scan.whole()?, &shops, &p.who)?;
    let mut goals = goals
        .into_iter()
        .filter_map(|r| goal(r, &p, &book, &c).transpose())
        .collect::<io::Result<Vec<_>>>()?;
    goals.sort_by_key(|g| g.need);
    if let Some(g) = goals.last() {
        target = target.max(g.need)
    }
    let need: i64 = goals.iter().filter_map(|g| g.vendor.as_ref().map(|v| v.0)).sum();
    let plan = build(&c, &p, &shops, &book, &recipes, goals, target, skill)?;
    println!(
        "skill {} -> {target}, gold {}, Favor {} held, {need} needed, {} scan {:.1} h old",
        p.skill,
        money(p.gold as f64),
        p.favor,
        book.house,
        (market::now_as_of() - scan.taken) as f64 / 3600.
    );
    for (i, row) in plan.steps.iter().enumerate() {
        let cost = if row.cost > 0 {
            format!(", {}", money(row.cost as f64))
        } else {
            String::new()
        };
        println!("{}. {}{cost}", i + 1, row.text);
    }
    println!(
        "{} {} of {} held",
        if plan.missing {
            "incomplete, known subtotal"
        } else {
            "estimated spend"
        },
        money(plan.total() as f64),
        money(p.gold as f64)
    );
    if let Some(path) = opts.get("--errands") {
        let lua = plan.errands(
            opts.get("--plan").copied().unwrap_or("Plan"),
            opts.get("--after").copied(),
            p.gold,
        )?;
        wow_companion_settings::replace_file(path, lua)?;
        println!("errands: {path}");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn purchases_dependencies_and_rollback() {
        let mut p = Player::parse("character c1\nskill 1\nknown 1\ngold 11\nfavor 0\ncomplete").unwrap();
        let book = Book {
            house: "Horde".into(),
            levels: Map::from([("10".into(), vec![(1, 1), (100, 5)])]),
            vendors: Map::from([(
                "10".into(),
                vec![VendorShopOffer {
                    price: 10,
                    stack: 5,
                    seller: "3".into(),
                    limit: Some(5),
                }],
            )]),
            ..Book::default()
        };
        let wanted = Map::from([("10".into(), 6), ("11".into(), 2)]);
        let make = |p: &Player| {
            let mut plan = Plan::default();
            plan.acquire(&wanted, p, &book, str::to_string).unwrap();
            plan.add("Craft Hide".into(), have("12", 1), 0, &["10", "11"], true);
            plan
        };
        let short = make(&p);
        assert_eq!(short.total(), 11);
        assert!(short.errands("P", None, 11).is_err());
        p.bank.insert("11".into(), 2);
        let plan = make(&p);
        assert!(plan.errands("P", None, 10).is_err());
        assert_eq!(
            plan.steps
                .iter()
                .map(|r| r.needs.iter().copied().collect::<Vec<_>>())
                .collect::<Vec<_>>(),
            [vec![], vec![1], vec![2], vec![], vec![3, 4]]
        );
        let lua = mlua::Lua::new();
        lua.load(
            r#"
          WC={Errands={}}
          local E=WC.Errands
          function WCAnswer(ok, text) success, answer = ok, text end
          function E.Plan() return {{id=99}} end
          function E.Add(e)
            assert(not e.press)
            if e.step==fail then return nil, "rejected" end
            if e.step==1 then assert(e.done.bought.house=="Horde") end
            if e.step==5 then assert(e.needs[1]==103 and e.needs[2]==104) end
            list[100+e.step]=e
            return 100+e.step
          end
          function E.Remove(id) list[id]=nil end
          function E.Route() routed=true return true end
          list={[99]=true}
          fail=4
        "#,
        )
        .exec()
        .unwrap();
        let script = plan.errands("P", None, p.gold).unwrap();
        lua.load(&script).exec().unwrap();
        lua.load(
            r#"
            assert(success == false and answer:find('rejected'))
            assert(list[99] and not list[101] and not list[103] and not routed)
            fail=nil
            "#,
        )
        .exec()
        .unwrap();
        lua.load(&script).exec().unwrap();
        lua.load("assert(success and answer == 'true' and not list[99] and list[105] and routed)")
            .exec()
            .unwrap();
        lua.load("function WC.Errands.Route() return nil, 'no route' end").exec().unwrap();
        lua.load(&script).exec().unwrap();
        lua.load("assert(success == false and answer == 'no route')").exec().unwrap();
    }

    #[test]
    fn favor_and_character_prices() {
        let shops = harvest::parse_vendors_and_trainers(&[
            "0 session character=c1 schema=33\n1 vendor 31 1 2 3 0 10/50/1/-1/1/./3402*5 6 0\n2 handin 1 n31 248765:2 3402:40\n3 session character=c2 schema=33\n4 vendor 31 1 2 3 0 10/60/1/-1/1/./3402*5 4 0",
        ]);
        assert_eq!(shops.reward(248765, FAVOR), Some(20));
        let b = Book::load("Horde".into(), &ScanData::default(), &shops, "c1").unwrap();
        assert_eq!(b.favor["10"][0].0, 5);
        assert_eq!(b.favor["10"][0].1.price, 50);
        assert!(b.vendors.is_empty());
    }
}
