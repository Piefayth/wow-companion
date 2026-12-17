//! What the client's spell tables tell of items: which equip spells are unconditional stat
//! bonuses, and which classes may use each armor and weapon subclass.
//!
//! An equip spell is a stat when every effect of it applies an aura to its wearer
//! (`SpellEffect.Effect` 6, `ImplicitTarget_0` 1) of a type below, and nothing conditions it: no
//! required area (`SpellCastingRequirements.RequiredAreasID`), shapeshift form
//! (`SpellShapeshift.ShapeshiftMask`) or aura state (`SpellAuraRestrictions`). Measured on
//! build 1.60.1.71427: the conditioned spells are the ones whose descriptions name an area or a form
//! ("in Wasteland areas" 1306632, "in Cat, Bear, and Dire Bear forms only" 26153), and every
//! unconditioned one reads as a plain bonus. Any other equip spell stays an effect.
//!
//! The professions are the client's `Profession` table's skill lines.
//!
//! A subclass's users are its proficiency spell's (`SpellEffect.Effect` 60, its subclass in
//! `SpellEquippedItems`, its classes `SkillLineAbility.ClassMask`, 0 every class).

use std::{collections::{BTreeSet, HashMap}, io, path::Path};

use super::{OrderedStats, bonus_stat_label, gamedata};

const TABLES: [&str; 7] = [
    "Profession",
    "SpellEffect",
    "SpellCastingRequirements",
    "SpellShapeshift",
    "SpellAuraRestrictions",
    "SpellEquippedItems",
    "SkillLineAbility",
];

/// `Enum.BonusStatIndex` of an aura's flat amount (`EffectAura`, `EffectMiscValue_0`), each read
/// from a client spell whose description states it: 135 "Increases healing done by spells and
/// effects by up to $s1" (18039); 13 on every magic school (126) "Increases damage ... done by
/// magical spells and effects by up to $s1" (1287561); 99 and 124 together "+$s1 Attack Power"
/// (1318000), 99 alone the same (26153); 85 on mana (0) "Restores $s1 Mana per 5 sec" (1316053);
/// 29 on a stat, Spirit 4 "+$s1 Spirit" (7499) and Strength 0 "Strength increased by $s1"
/// (1308764), the other indexes in `UnitStat` order.
fn aura_stat(aura: i64, misc: i64) -> Option<i64> {
    match (aura, misc) {
        (135, _) => Some(41),
        (13, 126) => Some(42),
        (99, _) => Some(38),
        (124, _) => Some(39),
        (85, 0) => Some(43),
        (29, 0) => Some(4),
        (29, 1) => Some(3),
        (29, 2) => Some(7),
        (29, 3) => Some(5),
        (29, 4) => Some(6),
        _ => None,
    }
}

#[derive(Debug, Default)]
pub(crate) struct SpellFacts {
    /// Equip spell -> the stats it gives.
    pub(crate) equip: HashMap<u32, OrderedStats>,
    /// (item class, subclass) -> `ChrClasses` bitmask of who may use it, -1 for every class.
    pub(crate) proficiency: HashMap<(i64, i64), i64>,
    /// The professions' skill lines.
    pub(crate) profession_lines: BTreeSet<u32>,
}

struct Table {
    headers: Vec<String>,
    rows: Vec<Vec<String>>,
}

impl Table {
    fn column(&self, name: &str) -> io::Result<usize> {
        self.headers.iter().position(|h| h == name)
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, format!("no column {name}")))
    }

    fn ints<'a>(&'a self, names: &[&str]) -> io::Result<impl Iterator<Item = Vec<i64>> + 'a> {
        let at = names.iter().map(|n| self.column(n)).collect::<io::Result<Vec<_>>>()?;
        Ok(self.rows.iter().map(move |r| at.iter().map(|&i| r.get(i).and_then(|v| v.parse().ok()).unwrap_or(0)).collect()))
    }
}

/// Read the build's tables (fetched once per build, `gamedata::table_path`).
pub(crate) fn load(build: &str) -> io::Result<SpellFacts> {
    let mut tables = HashMap::new();
    for name in TABLES {
        let path = gamedata::table_path(name, None, build)?;
        tables.insert(name, read(&path).map_err(|e| io::Error::new(e.kind(), format!("{name}: {e}")))?);
    }
    facts(&tables)
}

fn read(path: &Path) -> io::Result<Table> {
    let (headers, rows) = gamedata::parse_csv(&std::fs::read(path)?);
    Ok(Table { headers, rows })
}

fn facts(t: &HashMap<&str, Table>) -> io::Result<SpellFacts> {
    let conditioned: std::collections::HashSet<i64> = t["SpellCastingRequirements"].ints(&["SpellID", "RequiredAreasID"])?
        .filter(|r| r[1] != 0).map(|r| r[0])
        .chain(t["SpellShapeshift"].ints(&["SpellID", "ShapeshiftMask_0", "ShapeshiftMask_1"])?
            .filter(|r| r[1] != 0 || r[2] != 0).map(|r| r[0]))
        .chain(t["SpellAuraRestrictions"].ints(&["SpellID"])?.map(|r| r[0]))
        .collect();
    let mut equip: HashMap<u32, Option<OrderedStats>> = HashMap::new();
    let mut proficient = std::collections::HashSet::new();
    for r in t["SpellEffect"].ints(&["SpellID", "Effect", "EffectAura", "EffectMiscValue_0", "ImplicitTarget_0", "EffectBasePointsF", "DifficultyID"])? {
        let (spell, effect, aura, misc, target, amount, difficulty) = (r[0], r[1], r[2], r[3], r[4], r[5], r[6]);
        if effect == 60 {
            proficient.insert(spell);
        }
        if difficulty != 0 || conditioned.contains(&spell) {
            continue;
        }
        let Ok(spell) = u32::try_from(spell) else { continue };
        let entry = equip.entry(spell).or_insert_with(|| Some(OrderedStats::default()));
        match (effect, target, aura_stat(aura, misc), entry.as_mut()) {
            (6, 1, Some(stat), Some(stats)) => stats.add(&bonus_stat_label(stat), amount),
            _ => *entry = None,
        }
    }
    let union = |a: i64, b: i64| if a == -1 || b == -1 { -1 } else { a | b };
    let mut masks: HashMap<i64, i64> = HashMap::new();
    for r in t["SkillLineAbility"].ints(&["Spell", "ClassMask"])? {
        let mask = if r[1] == 0 { -1 } else { r[1] };
        let held = masks.entry(r[0]).or_insert(0);
        *held = union(*held, mask);
    }
    let mut proficiency: HashMap<(i64, i64), i64> = HashMap::new();
    for r in t["SpellEquippedItems"].ints(&["SpellID", "EquippedItemClass", "EquippedItemSubclass"])? {
        let (spell, class, subclasses) = (r[0], r[1], r[2]);
        let Some(&mask) = masks.get(&spell).filter(|_| proficient.contains(&spell)) else { continue };
        for sub in (0..32).filter(|b| subclasses & (1 << b) != 0) {
            let held = proficiency.entry((class, sub)).or_insert(0);
            *held = union(*held, mask);
        }
    }
    Ok(SpellFacts {
        equip: equip.into_iter().filter_map(|(s, stats)| Some((s, stats?))).filter(|(_, s)| !s.is_empty()).collect(),
        proficiency,
        profession_lines: t["Profession"].ints(&["SkillLineID"])?.filter_map(|r| u32::try_from(r[0]).ok()).collect(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn table(text: &str) -> Table {
        let (headers, rows) = gamedata::parse_csv(text.as_bytes());
        Table { headers, rows }
    }

    #[test]
    fn unconditioned_self_auras_are_stats_and_proficiencies_name_their_classes() {
        let t = HashMap::from([
            ("SpellEffect", table("SpellID,Effect,EffectAura,EffectMiscValue_0,ImplicitTarget_0,EffectBasePointsF,DifficultyID\n\
                1306158,6,135,126,1,22,0\n1306158,6,13,126,1,7,0\n\
                1306632,6,85,0,1,10,0\n26153,6,99,0,1,140,0\n1300890,6,42,0,1,100,0\n\
                1330916,6,124,0,6,-60,0\n7499,6,29,4,1,5,0\n9077,60,0,0,1,0,0\n2382,60,0,0,1,0,0\n")),
            ("SpellCastingRequirements", table("SpellID,RequiredAreasID\n1306632,9163\n")),
            ("SpellShapeshift", table("SpellID,ShapeshiftMask_0,ShapeshiftMask_1\n26153,145,0\n")),
            ("SpellAuraRestrictions", table("SpellID\n")),
            ("SpellEquippedItems", table("SpellID,EquippedItemClass,EquippedItemSubclass\n9077,4,4\n2382,2,16384\n198,2,16\n")),
            ("SkillLineAbility", table("Spell,ClassMask\n9077,1103\n2382,0\n198,1115\n")),
            ("Profession", table("ID,SkillLineID\n3,165\n12,393\n")),
        ]);
        let f = facts(&t).unwrap();
        assert_eq!(f.equip[&1306158].0, vec![("Healing Power".into(), 22), ("Spell Damage".into(), 7)]);
        assert_eq!(f.equip[&7499].0, vec![("Spirit".into(), 5)]);
        for conditional in [1306632, 26153, 1300890, 1330916] {
            assert!(!f.equip.contains_key(&conditional), "{conditional}");
        }
        assert_eq!(f.proficiency[&(4, 2)], 1103);
        assert_eq!(f.proficiency[&(2, 14)], -1);
        assert!(!f.proficiency.contains_key(&(2, 4)), "198 has no proficiency effect here");
        assert_eq!(f.profession_lines, BTreeSet::from([165, 393]));
    }
}
