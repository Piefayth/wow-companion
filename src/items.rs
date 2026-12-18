//! Single owner of Forever item facts: shipped DB2 tables (ItemSparse, Item, ItemEffect,
//! ItemXItemEffect), local client CASC WDC5 stat/armor/damage/set tables, DBCache.bin
//! server hotfixes (decoded by WoWDBDefs layouts), ItemProbe SavedVariables, and
//! Availability.lua evidence.

mod cache;
mod casc;
mod dbd;
mod gamedata;
mod probe;
#[cfg(test)]
mod profession_spells;
mod spells;

use std::{
    collections::{BTreeMap, BTreeSet, HashMap},
    fs,
    io::{self, Read},
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::UNIX_EPOCH,
};

use serde::{Deserialize, Serialize};
use wow_companion_settings as settings;

use casc::{CascRangeStamp, CascTables, ITEMSET_HASH, ITEMSETSPELL_HASH};
use dbd::{FieldValue, REFUSED, REMOVED, SERVED};

const ITEMSPARSE_HASH: u32 = 0x919B_E54E;
const ITEM_HASH: u32 = 0x5023_8EC2;
// Schema 7 admitted incomplete WDC5 tables and names outside their section.
const SCHEMA: u32 = 8;
const CASTER_WEAPON_FLAG4: i64 = 0x100;

/// Closed allowlist of non-item client DB2 tables actually consumed by Python tools.
/// Every Item* table and any unconsumed table is refused case-insensitively.
const ALLOWED_NON_ITEM_TABLES: &[&str] = &[
    "AreaPOI",
    "AreaTable",
    "ChrClasses",
    "ChrRaces",
    "CreatureType",
    "DungeonEncounter",
    "LiquidMaterial",
    "LiquidObject",
    "LiquidType",
    "Map",
    "Profession",
    "QuestFactionReward",
    "QuestXP",
    "SkillLine",
    "SkillLineAbility",
    "SkillLineXTraitTree",
    "SkillRaceClassInfo",
    "Spell",
    "SpellAuraOptions",
    "SpellCategories",
    "SpellAuraRestrictions",
    "SpellCastingRequirements",
    "SpellCategory",
    "SpellCooldowns",
    "SpellEffect",
    "SpellEquippedItems",
    "SpellMisc",
    "SpellName",
    "SpellReagents",
    "SpellShapeshift",
    "Talent",
    "TalentTab",
    "TaxiNodes",
    "TaxiPath",
    "TaxiPathNode",
    "TradeSkillCategory",
    "TraitDefinition",
    "TraitNode",
    "TraitNodeEntry",
    "TraitNodeXTraitNodeEntry",
    "TransportAnimation",
    "UiMap",
    "UiMapArt",
    "UiMapArtStyleLayer",
    "UiMapAssignment",
    "UiMapXMapArt",
    "WorldMapOverlay",
    "WorldMapOverlayTile",
];

pub(crate) fn allowed_non_item_tables_json() -> io::Result<String> {
    serde_json::to_string(ALLOWED_NON_ITEM_TABLES).map_err(io::Error::other)
}

fn canonical_non_item_table(name: &str) -> io::Result<&'static str> {
    if name.to_ascii_lowercase().starts_with("item") {
        return Err(io::Error::new(
            io::ErrorKind::PermissionDenied,
            format!("{name} is an item table: ask wow-companion items"),
        ));
    }
    ALLOWED_NON_ITEM_TABLES
        .iter()
        .copied()
        .find(|allowed| allowed.eq_ignore_ascii_case(name))
        .ok_or_else(|| {
            io::Error::new(
                io::ErrorKind::PermissionDenied,
                format!("{name} is not an allowed non-item table"),
            )
        })
}

/// Ordered map stored as `Vec<(String, i64)>` preserving insertion order (matches Python `dict`).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(crate) struct OrderedStats(pub(crate) Vec<(String, i64)>);

impl OrderedStats {
    fn add(&mut self, label: &str, delta: i64) {
        if let Some((_, val)) = self.0.iter_mut().find(|(k, _)| k == label) {
            *val += delta;
        } else {
            self.0.push((label.to_owned(), delta));
        }
    }

    pub(crate) fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub(crate) fn iter(&self) -> impl Iterator<Item = (&str, i64)> {
        self.0.iter().map(|(k, v)| (k.as_str(), *v))
    }

    #[cfg(test)]
    pub(crate) fn to_btree(&self) -> BTreeMap<String, i64> {
        self.0.iter().map(|(k, v)| (k.clone(), *v)).collect()
    }
}

impl Serialize for OrderedStats {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        use serde::ser::SerializeMap;
        let mut map = serializer.serialize_map(Some(self.0.len()))?;
        for (k, v) in &self.0 {
            map.serialize_entry(k, v)?;
        }
        map.end()
    }
}

impl<'de> Deserialize<'de> for OrderedStats {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct Vis;
        impl<'de> serde::de::Visitor<'de> for Vis {
            type Value = OrderedStats;
            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("a map of stat names to integers")
            }
            fn visit_map<A: serde::de::MapAccess<'de>>(self, mut access: A) -> Result<Self::Value, A::Error> {
                let mut out = Vec::new();
                while let Some((k, v)) = access.next_entry::<String, i64>()? {
                    out.push((k, v));
                }
                Ok(OrderedStats(out))
            }
        }
        deserializer.deserialize_map(Vis)
    }
}

/// Enum.BonusStatIndex -> readable label: every value of the client's enum
/// (ItemConstantsDocumentation.lua), named from its enum name where no label of ours was set.
const BONUS_STATS: [(i64, &str); 130] = [
    (0, "Mana"), (1, "Health"), (2, "Endurance"), (3, "Agility"), (4, "Strength"), (5, "Intellect"),
    (6, "Spirit"), (7, "Stamina"), (8, "Energy"), (9, "Rage"), (10, "Focus"),
    (11, "Weapon Skill Rating"), (12, "Defense"), (13, "Dodge"), (14, "Parry"), (15, "Block"),
    (16, "Melee Hit"), (17, "Ranged Hit"), (18, "Spell Hit"), (19, "Melee Crit"),
    (20, "Ranged Crit"), (21, "Spell Crit"), (22, "Corruption"), (23, "Corruption Resistance"),
    (26, "Crit Taken Ranged Rating Obsolete"), (27, "Crit Taken Spell Rating Obsolete"),
    (28, "Haste Melee Rating Obsolete"), (29, "Haste Ranged Rating Obsolete"),
    (30, "Haste Spell Rating Obsolete"), (31, "Hit"), (32, "Crit"),
    (33, "Hit Taken Rating Obsolete"), (34, "Crit Taken Rating Obsolete"), (35, "Resilience"),
    (36, "Haste"), (37, "Expertise"), (38, "Attack Power"), (39, "Ranged Attack Power"),
    (40, "Versatility"), (41, "Healing Power"), (42, "Spell Damage"), (43, "Mana per 5 sec"),
    (44, "Armor Penetration"), (45, "Spell Power"), (46, "Health per 5 sec"),
    (47, "Spell Penetration"), (48, "Block Value"), (49, "Mastery"), (50, "Bonus Armor"),
    (51, "Fire Resistance"), (52, "Frost Resistance"), (53, "Holy Resistance"),
    (54, "Shadow Resistance"), (55, "Nature Resistance"), (56, "Arcane Resistance"),
    (57, "PvPPower"), (61, "Combat Rating Speed"), (62, "Combat Rating Lifesteal"),
    (63, "Combat Rating Avoidance"), (64, "Combat Rating Sturdiness"),
    (71, "Agility Or Strength Or Intellect"), (72, "Agility Or Strength"),
    (73, "Agility Or Intellect"), (74, "Strength Or Intellect"), (75, "Profession Inspiration"),
    (76, "Profession Resourcefulness"), (77, "Profession Finesse"), (78, "Profession Deftness"),
    (79, "Profession Perception"), (80, "Profession Crafting Speed"), (81, "Profession Multicraft"),
    (82, "Profession Ingenuity"), (83, "Physical Damage"), (84, "Holy Damage"), (85, "Fire Damage"),
    (86, "Nature Damage"), (87, "Frost Damage"), (88, "Shadow Damage"), (89, "Arcane Damage"),
    (90, "Two-Handed Axes Skill"), (91, "Two-Handed Maces Skill"), (92, "Two-Handed Swords Skill"),
    (93, "Axes Skill"), (94, "Bows Skill"), (95, "Crossbows Skill"), (96, "Daggers Skill"),
    (97, "Dual Wield Skill"), (98, "Fist Weapons Skill"), (99, "Guns Skill"), (100, "Maces Skill"),
    (101, "Polearms Skill"), (102, "Staves Skill"), (103, "Swords Skill"), (104, "Thrown Skill"),
    (105, "Wands Skill"), (106, "Alchemy Skill"), (107, "Blacksmithing Skill"),
    (108, "Enchanting Skill"), (109, "Engineering Skill"), (110, "Jewelcrafting Skill"),
    (111, "Leatherworking Skill"), (112, "Herbalism Skill"), (113, "Mining Skill"),
    (114, "Skinning Skill"), (115, "Cooking Skill"), (116, "First Aid Skill"),
    (117, "Fishing Skill"), (118, "Tailoring Skill"), (119, "Fire Penetration"),
    (120, "Nature Penetration"), (121, "Frost Penetration"), (122, "Shadow Penetration"),
    (123, "Arcane Penetration"), (124, "All Resistances"), (125, "Attack Power vs Humanoid"),
    (126, "Attack Power vs Elemental"), (127, "Attack Power vs Demon"),
    (128, "Attack Power vs Undead"), (129, "Attack Power vs Dragonkin"),
    (130, "Attack Power vs Giant"), (131, "Attack Power vs Beast"),
    (132, "Attack Power vs Mechanical"), (133, "Spell Damage vs Humanoid"),
    (134, "Spell Damage vs Elemental"), (135, "Spell Damage vs Demon"),
    (136, "Spell Damage vs Undead"), (137, "Spell Damage vs Dragonkin"),
    (138, "Spell Damage vs Giant"), (139, "Spell Damage vs Beast"),
    (140, "Spell Damage vs Mechanical"),
];

fn bonus_stat_label(stat_id: i64) -> String {
    BONUS_STATS.iter().find(|&&(id, _)| id == stat_id).map_or_else(|| format!("Stat {stat_id}"), |&(_, label)| label.to_owned())
}

/// Every stat label the reader gives.
pub(crate) fn stat_labels() -> impl Iterator<Item = &'static str> {
    BONUS_STATS.iter().map(|&(_, label)| label)
}

/// The stat label `name` names, ignoring case.
pub(crate) fn stat_label(name: &str) -> Option<&'static str> {
    stat_labels().find(|label| label.eq_ignore_ascii_case(name.trim()))
}

fn is_resistance_stat(stat_id: i64) -> bool {
    matches!(stat_id, 51 | 52 | 53 | 54 | 55 | 56 | 124)
}

fn rpp_slot_index(inv: i64) -> Option<usize> {
    match inv {
        1 | 5 | 7 | 17 | 20 => Some(0),
        3 | 6 | 8 | 10 | 12 => Some(1),
        2 | 9 | 11 | 14 | 16 | 23 => Some(2),
        13 | 21 | 22 => Some(3),
        15 | 25 | 26 | 28 => Some(4),
        _ => None,
    }
}

fn trigger_name(trig: i64) -> String {
    match trig {
        0 => "Use".into(),
        1 => "Equip".into(),
        2 => "Chance on hit".into(),
        4 => "Soulstone".into(),
        5 => "No delay".into(),
        6 => "Learn".into(),
        n => format!("Trigger {n}"),
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub(crate) struct Item {
    pub(crate) id: u32,
    pub(crate) state: String,
    pub(crate) name: Option<String>,
    pub(crate) quality: Option<i64>,
    pub(crate) level: Option<i64>,
    pub(crate) required_level: Option<i64>,
    pub(crate) inventory: Option<i64>,
    pub(crate) sell: Option<i64>,
    pub(crate) buy: Option<i64>,
    pub(crate) stack: Option<i64>,
    pub(crate) bonding: Option<i64>,
    pub(crate) skill: Option<i64>,
    pub(crate) skill_rank: Option<i64>,
    pub(crate) cls: Option<i64>,
    pub(crate) sub: Option<i64>,
    pub(crate) icon: Option<i64>,
    pub(crate) why: String,
    pub(crate) name_from: Option<String>,
    pub(crate) delay: Option<i64>,
    pub(crate) dmg_variance: Option<f64>,
    pub(crate) dmg_type: Option<i64>,
    pub(crate) item_set: Option<i64>,
    pub(crate) container_slots: Option<i64>,
    pub(crate) allowable_class: Option<i64>,
    pub(crate) min_faction: Option<i64>,
    pub(crate) min_reputation: Option<i64>,
    pub(crate) start_quest: Option<i64>,
    pub(crate) lock_id: Option<i64>,
    pub(crate) max_count: Option<i64>,
    pub(crate) limit_category: Option<i64>,
    pub(crate) description: Option<String>,
    pub(crate) stat_allocs: Option<Vec<(i64, i64, f64)>>,
    pub(crate) sockets: Option<Vec<i64>>,
    pub(crate) flags: Option<[i64; 5]>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub(crate) struct SourceInfo {
    pub(crate) client: String,
    pub(crate) cache_build: Option<u32>,
    pub(crate) cache_time: Option<String>,
    pub(crate) cache_unread: Option<String>,
    pub(crate) probe_done: Option<String>,
    pub(crate) casc_version: Option<String>,
    pub(crate) casc_unread: Option<String>,
    pub(crate) casc_tables: usize,
    pub(crate) item_set_hotfixes: usize,
    pub(crate) item_set_spell_hotfixes: usize,
}

impl SourceInfo {
    pub(crate) fn described(&self) -> String {
        if let Some(unread) = &self.cache_unread {
            return format!("client {}; {unread}", self.client);
        }
        let Some(build) = self.cache_build else {
            return format!("client {}; no cache of the server's rows", self.client);
        };
        format!(
            "client {}, its cache of the server's rows (build {build}) as of {}",
            self.client,
            self.cache_time.as_deref().unwrap_or("")
        )
    }

    pub(crate) fn head(&self) -> String {
        let casc_note = match &self.casc_version {
            Some(v) if !v.is_empty() => format!("; CASC {v} ({} tables)", self.casc_tables),
            _ => String::new(),
        };
        let probe_note = match &self.probe_done {
            Some(done) => format!("done {done}"),
            None => "not finished or not run".into(),
        };
        format!("{}{casc_note}; probe {probe_note}", self.described())
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub(crate) struct RawItemEffect {
    pub(crate) item_id: Option<u32>,
    pub(crate) row: BTreeMap<String, String>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub(crate) struct ItemEffectInfo {
    pub(crate) trigger: i64,
    pub(crate) trigger_name: String,
    pub(crate) spell_id: u32,
    pub(crate) spell_name: String,
    pub(crate) charges: i64,
    pub(crate) cooldown_ms: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub(crate) struct SetBonusInfo {
    pub(crate) threshold: u32,
    pub(crate) spell_id: u32,
    pub(crate) spell_name: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub(crate) struct ItemSetInfo {
    pub(crate) id: u32,
    pub(crate) name: String,
    pub(crate) items: Vec<u32>,
    pub(crate) bonuses: Vec<SetBonusInfo>,
    pub(crate) source: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub(crate) struct WeaponDamageInfo {
    pub(crate) min: i64,
    pub(crate) max: i64,
    pub(crate) speed: f64,
    pub(crate) dps: f64,
    pub(crate) variance: f64,
    pub(crate) damage_type: i64,
    pub(crate) caster_flagged: bool,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub(crate) struct ItemStats {
    pub(crate) item_id: u32,
    pub(crate) name: Option<String>,
    pub(crate) source: String,
    pub(crate) tables_source: Option<String>,
    pub(crate) armor: Option<i64>,
    pub(crate) base_armor: Option<i64>,
    pub(crate) bonus_armor: i64,
    pub(crate) stats: OrderedStats,
    pub(crate) resistances: OrderedStats,
    pub(crate) damage: Option<WeaponDamageInfo>,
    pub(crate) delay_ms: Option<i64>,
    pub(crate) set: Option<ItemSetInfo>,
    pub(crate) effects: Vec<ItemEffectInfo>,
    pub(crate) sockets: Vec<i64>,
    pub(crate) description: Option<String>,
    pub(crate) limits: Vec<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub(crate) struct FileStamp {
    pub(crate) path: String,
    pub(crate) size: Option<u64>,
    pub(crate) mtime_ns: Option<i128>,
    pub(crate) crc32: Option<u32>,
}

pub(crate) fn file_stamp_meta(path: Option<&Path>) -> FileStamp {
    let Some(p) = path else {
        return FileStamp {
            path: String::new(),
            size: None,
            mtime_ns: None,
            crc32: None,
        };
    };
    let path_str = p.to_string_lossy().into_owned();
    match fs::metadata(p) {
        Ok(m) => {
            let mtime_ns = m.modified().ok().and_then(|t| {
                t.duration_since(UNIX_EPOCH)
                    .ok()
                    .map(|d| d.as_nanos() as i128)
            });
            FileStamp {
                path: path_str,
                size: Some(m.len()),
                mtime_ns,
                crc32: None,
            }
        }
        Err(_) => FileStamp {
            path: path_str,
            size: None,
            mtime_ns: None,
            crc32: None,
        },
    }
}

/// Read `path` once and derive its `FileStamp` directly from the exact buffer read and its open handle.
pub(crate) fn read_and_stamp(path: &Path) -> io::Result<(Vec<u8>, FileStamp)> {
    let mut file = fs::File::open(path)?;
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes)?;
    let mtime_ns = file
        .metadata()
        .ok()
        .and_then(|m| m.modified().ok())
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_nanos() as i128);
    let stamp = FileStamp {
        path: path.to_string_lossy().into_owned(),
        size: Some(bytes.len() as u64),
        mtime_ns,
        crc32: Some(crc32fast::hash(&bytes)),
    };
    Ok((bytes, stamp))
}

fn file_stamp_hashed(path: Option<&Path>) -> FileStamp {
    let Some(p) = path else {
        return file_stamp_meta(None);
    };
    match read_and_stamp(p) {
        Ok((_, stamp)) => stamp,
        Err(_) => file_stamp_meta(Some(p)),
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub(crate) struct CacheKey {
    pub(crate) schema: u32,
    pub(crate) build: String,
    pub(crate) cache: FileStamp,
    pub(crate) probes: Vec<FileStamp>,
    pub(crate) dbd_item_sparse: FileStamp,
    pub(crate) dbd_item: FileStamp,
    pub(crate) build_info: FileStamp,
    pub(crate) casc_config: FileStamp,
    pub(crate) casc_indices: Vec<FileStamp>,
    pub(crate) casc_ranges: Vec<CascRangeStamp>,
    pub(crate) sparse_csv: FileStamp,
    pub(crate) item_csv: FileStamp,
    pub(crate) effect_csv: FileStamp,
    pub(crate) x_effect_csv: FileStamp,
    pub(crate) spell_name_csv: FileStamp,
}

impl CacheKey {
    /// Compare every non-archive input stamp (all content-hashed).
    pub(crate) fn matches_base(&self, other: &Self) -> bool {
        self.schema == other.schema
            && self.build == other.build
            && self.cache == other.cache
            && self.probes == other.probes
            && self.dbd_item_sparse == other.dbd_item_sparse
            && self.dbd_item == other.dbd_item
            && self.build_info == other.build_info
            && self.casc_config == other.casc_config
            && self.casc_indices == other.casc_indices
            && self.sparse_csv == other.sparse_csv
            && self.item_csv == other.item_csv
            && self.effect_csv == other.effect_csv
            && self.x_effect_csv == other.x_effect_csv
            && self.spell_name_csv == other.spell_name_csv
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub(crate) struct PersistedCensus {
    pub(crate) key: CacheKey,
    pub(crate) rows: BTreeMap<u32, Item>,
    pub(crate) tables: Option<CascTables>,
    pub(crate) source: SourceInfo,
    pub(crate) raw_effects: Vec<RawItemEffect>,
    pub(crate) spell_names: HashMap<u32, String>,
}

/// Unified validity decision for a loaded census generation, distinguishing absent optional
/// local client sources from corrupt/mismatched/moving inputs.
#[derive(Clone, Debug, PartialEq, Eq)]
enum GenerationState {
    /// Inputs stable; full local Forever client (all 14 CASC tables + valid or absent DBCache.bin)
    /// decoded cleanly. Eligible for `.bin` persistence and shared `.py.json` publication.
    Complete,
    /// Inputs stable and every present source valid, but no active local Forever client install
    /// (and no DBCache.bin) is present. Never published to shared caches; allowed as an ephemeral
    /// private projection for in-process consumers.
    NoLocalClient,
    /// One or more consumed inputs changed while the generation was being decoded.
    InputsChanged,
    /// A present source (`DBCache.bin`, `.build.info`, or CASC) failed integrity or layout checks.
    Corrupt(String),
}

pub(crate) struct Census {
    key: CacheKey,
    #[cfg(test)]
    serializations: std::sync::atomic::AtomicUsize,
    pub(crate) rows: BTreeMap<u32, Item>,
    pub(crate) tables: Option<CascTables>,
    pub(crate) source: SourceInfo,
    pub(crate) raw_effects: Vec<RawItemEffect>,
    pub(crate) effects_by_item: HashMap<u32, Vec<ItemEffectInfo>>,
    pub(crate) spell_names: HashMap<u32, String>,
    by_name: HashMap<String, Vec<u32>>,
    /// Derived from the census's build's spell tables at first use.
    spells: std::sync::OnceLock<Result<spells::SpellFacts, String>>,
    /// Derived from this census at first use.
    gear: std::sync::OnceLock<Result<Arc<GearCatalog>, String>>,
}

impl Census {
    fn from_persisted(p: PersistedCensus) -> Self {
        let mut effects_by_item: HashMap<u32, Vec<ItemEffectInfo>> = HashMap::new();
        for eff in &p.raw_effects {
            if let Some(iid) = eff.item_id {
                let trig = eff
                    .row
                    .get("TriggerType")
                    .and_then(|s| s.parse::<i64>().ok())
                    .unwrap_or(0);
                let sid = eff
                    .row
                    .get("SpellID")
                    .and_then(|s| s.parse::<u32>().ok())
                    .unwrap_or(0);
                let charges = eff
                    .row
                    .get("Charges")
                    .and_then(|s| s.parse::<i64>().ok())
                    .unwrap_or(0);
                let cooldown_ms = eff
                    .row
                    .get("CoolDownMSec")
                    .and_then(|s| s.parse::<i64>().ok())
                    .unwrap_or(0);
                let spell_name = p
                    .spell_names
                    .get(&sid)
                    .cloned()
                    .unwrap_or_else(|| format!("Spell {sid}"));
                effects_by_item.entry(iid).or_default().push(ItemEffectInfo {
                    trigger: trig,
                    trigger_name: trigger_name(trig),
                    spell_id: sid,
                    spell_name,
                    charges,
                    cooldown_ms,
                });
            }
        }
        let mut by_name: HashMap<String, Vec<u32>> = HashMap::new();
        for (&id, it) in &p.rows {
            if let Some(name) = &it.name {
                by_name.entry(name.to_lowercase()).or_default().push(id);
            }
        }
        for ids in by_name.values_mut() {
            ids.sort_by_key(|&id| (p.rows[&id].state != "live", id));
        }
        Self {
            key: p.key,
            #[cfg(test)]
            serializations: Default::default(),
            rows: p.rows,
            tables: p.tables,
            source: p.source,
            raw_effects: p.raw_effects,
            effects_by_item,
            spell_names: p.spell_names,
            by_name,
            spells: Default::default(),
            gear: Default::default(),
        }
    }

    fn spell_facts(&self) -> Result<&spells::SpellFacts, &str> {
        self.spells
            .get_or_init(|| spells::load(&self.source.client).map_err(|e| format!("spell tables of {}: {e}", self.source.client)))
            .as_ref()
            .map_err(String::as_str)
    }

    pub(crate) fn get(&self, id: u32) -> Option<&Item> {
        self.rows.get(&id)
    }

    pub(crate) fn name(&self, id: u32) -> Option<&str> {
        self.get(id).and_then(|it| it.name.as_deref())
    }

    pub(crate) fn named(&self, text: &str) -> Vec<u32> {
        let key = text.trim().to_lowercase();
        self.by_name.get(&key).cloned().unwrap_or_default()
    }

    /// Authoritative item query resolver: numeric ID, else exact case-insensitive name match
    /// (live items first), else up to 10 ID-sorted substring matches.
    pub(crate) fn resolve(&self, text: &str) -> Vec<u32> {
        let trimmed = text.trim();
        if !trimmed.is_empty() && trimmed.bytes().all(|b| b.is_ascii_digit()) {
            return trimmed.parse::<u32>().into_iter().collect();
        }
        let exact = self.named(trimmed);
        if !exact.is_empty() {
            return exact;
        }
        let want = trimmed.to_lowercase();
        if want.is_empty() {
            return Vec::new();
        }
        let mut hits: Vec<u32> = self
            .rows
            .iter()
            .filter_map(|(&id, it)| {
                it.name
                    .as_deref()
                    .filter(|n| n.to_lowercase().contains(&want))
                    .map(|_| id)
            })
            .collect();
        hits.sort_unstable();
        hits.truncate(10);
        hits
    }

    pub(crate) fn item_effects(&self, id: u32) -> Vec<ItemEffectInfo> {
        self.effects_by_item.get(&id).cloned().unwrap_or_default()
    }

    pub(crate) fn item_set(&self, set_id: i64) -> Option<ItemSetInfo> {
        if set_id == 0 {
            return None;
        }
        let tbls = self.tables.as_ref()?;
        let entry = tbls.item_sets.get(&set_id)?;
        let bonuses = entry
            .bonuses
            .iter()
            .map(|&(th, sp)| SetBonusInfo {
                threshold: th,
                spell_id: sp,
                spell_name: self
                    .spell_names
                    .get(&sp)
                    .cloned()
                    .unwrap_or_else(|| format!("Spell {sp}")),
            })
            .collect();
        Some(ItemSetInfo {
            id: set_id as u32,
            name: entry.name.clone(),
            items: entry.members.clone(),
            bonuses,
            source: "client CASC ItemSet/ItemSetSpell".into(),
        })
    }

    pub(crate) fn stats(&self, id: u32) -> Option<ItemStats> {
        let it = self.get(id)?;
        let mut st = compute_stats(
            it,
            self.tables.as_ref(),
            &self.source,
            self.item_effects(id),
            |sid| self.item_set(sid),
        );
        if st.effects.iter().any(|e| e.trigger == 1) {
            match self.spell_facts() {
                Ok(facts) => {
                    let ItemStats { effects, stats, .. } = &mut st;
                    effects.retain(|e| match facts.equip.get(&e.spell_id).filter(|_| e.trigger == 1) {
                        Some(gives) => {
                            gives.iter().for_each(|(k, v)| stats.add(k, v));
                            false
                        }
                        None => true,
                    });
                }
                Err(why) => st.limits.push(format!("equip spells unread ({why}): their bonuses stay effects, unseen by stat filters")),
            }
        }
        Some(st)
    }

    pub(crate) fn provenance(&self, ids: &[u32]) -> String {
        let mut server = 0usize;
        let mut client = 0usize;
        for &id in ids {
            if let Some(it) = self.get(id) {
                match it.name_from.as_deref() {
                    Some("server") => server += 1,
                    Some("client") => client += 1,
                    _ => {}
                }
            }
        }
        format!(
            "{}; {server} names from the server's rows, {client} from the client's tables",
            self.source.described()
        )
    }
}

/// Exact Python `round(x, ndigits)` using decimal half-to-even rounding via formatted decimal digits
/// (avoids binary scaling discrepancies like `round(41.435, 2)` vs `(41.435 * 100.0).round_ties_even()`).
fn py_round_f64(x: f64, ndigits: usize) -> f64 {
    if !x.is_finite() {
        return x;
    }
    let formatted = format!("{x:.ndigits$}");
    formatted.parse::<f64>().unwrap_or(x)
}

fn compute_stats(
    it: &Item,
    tbls: Option<&CascTables>,
    src: &SourceInfo,
    effects: Vec<ItemEffectInfo>,
    resolve_set: impl FnOnce(i64) -> Option<ItemSetInfo>,
) -> ItemStats {
    let mut limits = vec![
        "base item definition only (no enchants, gems, random suffixes or bonus-list variants)".to_owned(),
    ];
    let mut base_armor: Option<i64> = None;
    let mut bonus_armor: i64 = 0;
    let mut resolved_stats = OrderedStats::default();
    let mut resistances = OrderedStats::default();
    let mut damage: Option<WeaponDamageInfo> = None;

    let ilvl = it.level;
    let q = it.quality;
    let inv = it.inventory;
    let cls = it.cls;
    let sub = it.sub;
    let q_idx = q.unwrap_or(0).clamp(0, 6) as usize;

    if let (Some(tbls), Some(ilvl), Some(q)) = (tbls, ilvl, q) {
        if cls == Some(4) {
            if sub == Some(6) {
                if let Some(sh) = tbls.armor_shield.get(&ilvl) {
                    base_armor = Some(sh[q_idx].round_ties_even() as i64);
                }
            } else if let Some(s @ 1..=4) = sub {
                let s_idx = (s - 1) as usize;
                if let (Some(inv), Some(tot), Some(qmul)) =
                    (inv, tbls.armor_total.get(&ilvl), tbls.armor_quality.get(&ilvl))
                    && let Some(loc) = tbls.armor_location.get(&inv)
                {
                    base_armor = Some((tot[s_idx] * qmul[q_idx] * loc[s_idx]).round_ties_even() as i64);
                }
            }
        }

        if let (Some(inv), Some(rpp_row), Some(allocs)) =
            (inv, tbls.rand_prop_points.get(&ilvl), it.stat_allocs.as_ref())
            && !allocs.is_empty()
            && let Some(slot_idx) = rpp_slot_index(inv)
        {
            let tier = if q >= 4 {
                0
            } else if q == 3 {
                1
            } else {
                2
            };
            let budget = rpp_row[tier][slot_idx];
            for &(bt, pe, _) in allocs {
                let val = (budget * (pe as f64) / 10000.0).round_ties_even() as i64;
                if val == 0 {
                    continue;
                }
                if bt == 50 {
                    bonus_armor += val;
                } else {
                    let label = bonus_stat_label(bt);
                    if is_resistance_stat(bt) {
                        resistances.add(&label, val);
                    } else {
                        resolved_stats.add(&label, val);
                    }
                }
            }
        }

        if cls == Some(2)
            && let Some(delay) = it.delay
            && delay != 0
        {
            let caster = it.flags.is_some_and(|f| (f[4] & CASTER_WEAPON_FLAG4) != 0);
            let dt_key = match (inv, sub) {
                (Some(17), _) => Some(if caster { "2hc" } else { "2h" }),
                (Some(13 | 21 | 22), _) => Some(if caster { "1hc" } else { "1h" }),
                (Some(15), _) => Some("ranged"),
                (Some(26), Some(2 | 3 | 18)) => Some("ranged"),
                (Some(26), Some(19)) => Some("wand"),
                (Some(25), _) => Some("thrown"),
                _ => None,
            };
            if let Some(row) = dt_key
                .and_then(|k| tbls.damage.get(k))
                .and_then(|m| m.get(&ilvl))
            {
                let speed = (delay as f64) / 1000.0;
                let var = it.dmg_variance.unwrap_or(0.0);
                let dps_tbl = row[q_idx];
                let avg = dps_tbl * speed;
                let lo = ((avg * (1.0 - var / 2.0) + 0.5).floor() as i64).max(1);
                let hi = ((avg * (1.0 + var / 2.0) + 0.5).floor() as i64).max(1);
                damage = Some(WeaponDamageInfo {
                    min: lo,
                    max: hi,
                    speed: py_round_f64(speed, 2),
                    dps: py_round_f64(((lo + hi) as f64) / 2.0 / speed, 2),
                    variance: py_round_f64(var, 4),
                    damage_type: it.dmg_type.unwrap_or(0),
                    caster_flagged: caster,
                });
                if caster {
                    limits.push("caster-flagged weapon (Flags_4 & 0x100): Forever scales live weapon DPS below the melee table; read live tooltip for exact weapon damage".into());
                }
            }
        }
    } else if tbls.is_none() {
        limits.push(format!(
            "local client CASC tables unavailable ({}): stat allocations remain unscaled",
            src.casc_unread.as_deref().unwrap_or("absent")
        ));
    }

    let total_armor = if base_armor.is_some() || bonus_armor != 0 {
        Some(base_armor.unwrap_or(0) + bonus_armor)
    } else {
        None
    };

    let iset = it.item_set.filter(|&s| s != 0).and_then(resolve_set);
    if iset.is_some() && (src.item_set_hotfixes > 0 || src.item_set_spell_hotfixes > 0) {
        limits.push(format!(
            "ItemSet/ItemSetSpell come from client CASC ({}/{} server hotfix rows exist in DBCache without pinned layouts; confirm live tooltip)",
            src.item_set_hotfixes, src.item_set_spell_hotfixes
        ));
    }

    let tables_source = match (tbls, src.casc_version.as_deref()) {
        (Some(_), Some(v)) if !v.is_empty() => Some(format!("client CASC {v}")),
        _ => None,
    };

    ItemStats {
        item_id: it.id,
        name: it.name.clone(),
        source: it.name_from.clone().unwrap_or_else(|| "unknown".into()),
        tables_source,
        armor: total_armor,
        base_armor,
        bonus_armor,
        stats: resolved_stats,
        resistances,
        damage,
        delay_ms: it.delay.filter(|&d| d != 0),
        set: iset,
        effects,
        sockets: it.sockets.clone().unwrap_or_default(),
        description: it.description.clone(),
        limits,
    }
}

// --- Census construction (shipped CSV + DBCache.bin hotfixes + ItemProbe) --------------------

fn parse_csv_row_map(
    headers: &[String],
    rows: Vec<Vec<String>>,
    want_cols: &[&str],
    str_cols: &[&str],
    float_cols: &[&str],
) -> HashMap<u32, HashMap<String, FieldValue>> {
    let Some(i_id) = headers.iter().position(|h| h == "ID") else {
        return HashMap::new();
    };
    let col_specs: Vec<(usize, &str, bool, bool)> = want_cols
        .iter()
        .filter_map(|&c| {
            let idx = headers.iter().position(|h| h == c)?;
            let is_str = str_cols.contains(&c) || c.ends_with("_lang");
            let is_float = float_cols.contains(&c);
            Some((idx, c, is_str, is_float))
        })
        .collect();
    let mut out = HashMap::with_capacity(rows.len());
    for row in rows {
        let Some(id_s) = row.get(i_id) else { continue };
        let Ok(id) = id_s.parse::<u32>() else { continue };
        let mut map = HashMap::with_capacity(col_specs.len());
        for &(idx, col, is_str, is_float) in &col_specs {
            let Some(raw) = row.get(idx) else { continue };
            if raw.is_empty() {
                continue;
            }
            if is_str {
                map.insert(col.to_owned(), FieldValue::String(raw.clone()));
            } else if is_float {
                if let Ok(f) = raw.parse::<f64>() {
                    map.insert(col.to_owned(), FieldValue::Float(f));
                }
            } else if let Ok(v) = raw.parse::<i64>() {
                map.insert(col.to_owned(), FieldValue::Int(v));
            }
        }
        out.insert(id, map);
    }
    out
}

fn parse_raw_effects(effect_bytes: &[u8], x_effect_bytes: &[u8]) -> Vec<RawItemEffect> {
    let (eh, erows) = gamedata::parse_csv(effect_bytes);
    let mut by_id: HashMap<String, BTreeMap<String, String>> = HashMap::with_capacity(erows.len());
    let mut order: Vec<String> = Vec::with_capacity(erows.len());
    let i_eid = eh.iter().position(|h| h == "ID");
    if let Some(i_eid) = i_eid {
        for r in erows {
            let Some(id) = r.get(i_eid).cloned() else { continue };
            let mut m = BTreeMap::new();
            for (h, v) in eh.iter().zip(r.into_iter()) {
                m.insert(h.clone(), v);
            }
            if !by_id.contains_key(&id) {
                order.push(id.clone());
            }
            by_id.insert(id, m);
        }
    }
    let (xh, xrows) = gamedata::parse_csv(x_effect_bytes);
    let i_item = xh.iter().position(|h| h == "ItemID");
    let i_eff = xh.iter().position(|h| h == "ItemEffectID");
    let mut out = Vec::with_capacity(xrows.len());
    let mut named = BTreeSet::new();
    if let (Some(i_item), Some(i_eff)) = (i_item, i_eff) {
        for r in xrows {
            if let (Some(iid_s), Some(eid)) = (r.get(i_item), r.get(i_eff))
                && let Some(erow) = by_id.get(eid)
                && let Ok(iid) = iid_s.parse::<u32>()
            {
                out.push(RawItemEffect {
                    item_id: Some(iid),
                    row: erow.clone(),
                });
                named.insert(eid.clone());
            }
        }
    }
    for eid in order {
        if !named.contains(&eid)
            && let Some(erow) = by_id.get(&eid)
        {
            out.push(RawItemEffect {
                item_id: None,
                row: erow.clone(),
            });
        }
    }
    out
}

fn str_col(row: Option<&HashMap<String, FieldValue>>, col: &str) -> Option<String> {
    row.and_then(|r| r.get(col))
        .and_then(FieldValue::as_str)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
}

fn int_col(row: Option<&HashMap<String, FieldValue>>, col: &str) -> Option<i64> {
    row.and_then(|r| r.get(col)).and_then(FieldValue::as_i64)
}

fn float_col(row: Option<&HashMap<String, FieldValue>>, col: &str) -> Option<f64> {
    row.and_then(|r| r.get(col)).and_then(FieldValue::as_f64)
}

fn extract_extras(
    row: Option<&HashMap<String, FieldValue>>,
) -> (Option<Vec<(i64, i64, f64)>>, Option<Vec<i64>>, Option<[i64; 5]>) {
    let Some(r) = row else {
        return (None, None, None);
    };
    let has_alloc = (0..10).any(|k| r.contains_key(&format!("StatModifier_bonusStat_{k}")));
    let stat_allocs = if has_alloc {
        let mut allocs = Vec::new();
        for k in 0..10 {
            let bt = int_col(Some(r), &format!("StatModifier_bonusStat_{k}"));
            let pe = int_col(Some(r), &format!("StatPercentEditor_{k}"));
            let sp = float_col(Some(r), &format!("StatPercentageOfSocket_{k}")).unwrap_or(0.0);
            if let (Some(bt), Some(pe)) = (bt, pe)
                && bt >= 0
                && pe != 0
            {
                allocs.push((bt, pe, sp));
            }
        }
        Some(allocs)
    } else {
        None
    };

    let has_sock = (0..3).any(|k| r.contains_key(&format!("SocketType_{k}")));
    let sockets = if has_sock {
        let mut socks = Vec::new();
        for k in 0..3 {
            if let Some(v) = int_col(Some(r), &format!("SocketType_{k}"))
                && v != 0
            {
                socks.push(v);
            }
        }
        Some(socks)
    } else {
        None
    };

    let has_flags = (0..5).any(|k| r.contains_key(&format!("Flags_{k}")));
    let flags = if has_flags {
        let mut fl = [0i64; 5];
        for (k, slot) in fl.iter_mut().enumerate() {
            *slot = int_col(Some(r), &format!("Flags_{k}")).unwrap_or(0);
        }
        Some(fl)
    } else {
        None
    };

    (stat_allocs, sockets, flags)
}

pub(crate) fn build_census(
    sparse: &HashMap<u32, HashMap<String, FieldValue>>,
    item: &HashMap<u32, HashMap<String, FieldValue>>,
    cache_sparse: &HashMap<u32, (u8, Option<HashMap<String, FieldValue>>)>,
    cache_item: &HashMap<u32, (u8, Option<HashMap<String, FieldValue>>)>,
    probe: &HashMap<u32, i32>,
) -> BTreeMap<u32, Item> {
    let mut all_ids = BTreeSet::new();
    all_ids.extend(sparse.keys().copied());
    all_ids.extend(item.keys().copied());
    all_ids.extend(cache_sparse.keys().copied());
    all_ids.extend(cache_item.keys().copied());
    all_ids.extend(probe.keys().copied());

    let mut out = BTreeMap::new();
    for i in all_ids {
        let mut st = "unknown";
        let mut why: Vec<String> = Vec::new();
        let (cs, crow) = match cache_sparse.get(&i) {
            Some((s, r)) => (Some(*s), r.as_ref()),
            None => (None, None),
        };
        if sparse.contains_key(&i) {
            st = "shipped-unasked";
            why.push("shipped".into());
        } else if item.contains_key(&i) {
            why.push("Item row only".into());
        }
        if let Some(cs) = cs {
            let label = match cs {
                SERVED => "served".to_owned(),
                REMOVED => "removed".to_owned(),
                REFUSED => "refused".to_owned(),
                other => format!("status {other}"),
            };
            why.push(format!("cache {label}"));
            st = match cs {
                SERVED => "live",
                REMOVED | REFUSED => "refused",
                _ => st,
            };
        } else if !sparse.contains_key(&i) && !item.contains_key(&i) {
            if let Some((cis, _)) = cache_item.get(&i) {
                let label = match *cis {
                    SERVED => "served".to_owned(),
                    REMOVED => "removed".to_owned(),
                    REFUSED => "refused".to_owned(),
                    other => format!("status {other}"),
                };
                why.push(format!("cache Item {label}"));
                st = match *cis {
                    SERVED => "live",
                    REMOVED | REFUSED => "refused",
                    _ => st,
                };
            }
        }
        if let Some(&v) = probe.get(&i) {
            let label = if v >= 0 {
                format!("q{v}")
            } else if v == -1 {
                "refused".into()
            } else if v == -2 {
                "silent".into()
            } else {
                v.to_string()
            };
            why.push(format!("probe {label}"));
            st = if v >= 0 {
                "live"
            } else if v == -1 {
                "refused"
            } else if st != "live" {
                "silent"
            } else {
                st
            };
        }

        let srow = crow.or_else(|| sparse.get(&i));
        let name = str_col(srow, "Display_lang");
        let mut quality = int_col(srow, "OverallQualityID");
        if quality.is_none()
            && let Some(&pv) = probe.get(&i)
            && pv >= 0
        {
            quality = Some(i64::from(pv));
        }
        let ci = cache_item.get(&i).and_then(|(_, r)| r.as_ref());
        let irow = ci.or_else(|| item.get(&i));

        let name_from = if name.is_none() {
            None
        } else if crow.and_then(|r| r.get("Display_lang")).and_then(FieldValue::as_str).is_some_and(|s| !s.is_empty()) {
            Some("server".to_owned())
        } else {
            Some("client".to_owned())
        };

        let (stat_allocs, sockets, flags) = extract_extras(srow);
        let why_str = if why.is_empty() {
            "nowhere".to_owned()
        } else {
            why.join(", ")
        };

        out.insert(
            i,
            Item {
                id: i,
                state: st.to_owned(),
                name,
                quality,
                level: int_col(srow, "ItemLevel"),
                required_level: int_col(srow, "RequiredLevel"),
                inventory: int_col(srow, "InventoryType"),
                sell: int_col(srow, "SellPrice"),
                buy: int_col(srow, "BuyPrice"),
                stack: int_col(srow, "Stackable"),
                bonding: int_col(srow, "Bonding"),
                skill: int_col(srow, "RequiredSkill"),
                skill_rank: int_col(srow, "RequiredSkillRank"),
                cls: int_col(irow, "ClassID"),
                sub: int_col(irow, "SubclassID"),
                icon: int_col(irow, "IconFileDataID"),
                why: why_str,
                name_from,
                delay: int_col(srow, "ItemDelay"),
                dmg_variance: float_col(srow, "DmgVariance"),
                dmg_type: int_col(srow, "DamageType"),
                item_set: int_col(srow, "ItemSet"),
                container_slots: int_col(srow, "ContainerSlots"),
                allowable_class: int_col(srow, "AllowableClass"),
                min_faction: int_col(srow, "MinFactionID"),
                min_reputation: int_col(srow, "MinReputation"),
                start_quest: int_col(srow, "StartQuestID"),
                lock_id: int_col(srow, "LockID"),
                max_count: int_col(srow, "MaxCount"),
                limit_category: int_col(srow, "LimitCategory"),
                description: str_col(srow, "Description_lang"),
                stat_allocs,
                sockets,
                flags,
            },
        );
    }
    out
}

#[cfg(windows)]
fn format_local_minute(secs: i64) -> String {
    #[repr(C)]
    struct Tm {
        tm_sec: i32,
        tm_min: i32,
        tm_hour: i32,
        tm_mday: i32,
        tm_mon: i32,
        tm_year: i32,
        tm_wday: i32,
        tm_yday: i32,
        tm_isdst: i32,
    }
    unsafe extern "C" {
        fn _localtime64_s(tm: *mut Tm, time: *const i64) -> i32;
    }
    let mut tm = Tm {
        tm_sec: 0,
        tm_min: 0,
        tm_hour: 0,
        tm_mday: 0,
        tm_mon: 0,
        tm_year: 0,
        tm_wday: 0,
        tm_yday: 0,
        tm_isdst: 0,
    };
    if unsafe { _localtime64_s(&mut tm, &secs) } == 0 {
        format!(
            "{:04}-{:02}-{:02} {:02}:{:02}",
            tm.tm_year + 1900,
            tm.tm_mon + 1,
            tm.tm_mday,
            tm.tm_hour,
            tm.tm_min
        )
    } else {
        String::new()
    }
}

#[cfg(not(windows))]
fn format_local_minute(secs: i64) -> String {
    // Fallback UTC formatting on non-Windows.
    let days = secs.div_euclid(86_400);
    let rem = secs.rem_euclid(86_400);
    let (h, m) = (rem / 3600, (rem % 3600) / 60);
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = yoe as i64 + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let mo = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = y + i64::from(mo <= 2);
    format!("{y:04}-{mo:02}-{d:02} {h:02}:{m:02}")
}

/// Materialize downloadable CSV and DBD dependencies before stamping inputs so `compute_base_cache_key`
/// always keys on the exact files that exist on disk.
fn prepare_inputs(build: &str) -> io::Result<()> {
    for table in ["ItemSparse", "Item", "ItemEffect", "ItemXItemEffect", "SpellName"] {
        gamedata::table_path(table, None, build)?;
    }
    if dbd::cache_path().is_some() {
        dbd::dbd_path("ItemSparse")?;
        dbd::dbd_path("Item")?;
    }
    Ok(())
}

fn compute_base_cache_key_in(home: &Path, client_dir: Option<&Path>, build: &str) -> io::Result<CacheKey> {
    let dbd_dir = home.join("gamedata").join("dbd").join(dbd::DBD_COMMIT);
    let gdir = home.join("gamedata").join(build);
    let cache = client_dir.and_then(dbd::cache_path_in);
    let probes = client_dir.map_or_else(Vec::new, probe::probe_files_in);
    let build_info = client_dir.and_then(gamedata::build_info_from_client);
    let (build_info_stamp, installed) = match build_info.as_deref() {
        Some(p) if p.is_file() => match read_and_stamp(p) {
            Ok((bytes, st)) => {
                let text = String::from_utf8(bytes)
                    .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!(".build.info UTF-8: {e}")))?;
                (st, gamedata::installed_from_text(&text)?)
            }
            Err(_) => (file_stamp_meta(Some(p)), None),
        },
        other => (file_stamp_meta(other), None),
    };
    let (casc_cfg, casc_idxs) = casc::input_paths_for(build_info.as_deref(), installed.as_ref());
    Ok(CacheKey {
        schema: SCHEMA,
        build: build.to_owned(),
        cache: file_stamp_hashed(cache.as_deref()),
        probes: probes.iter().map(|p| file_stamp_hashed(Some(p.as_path()))).collect(),
        dbd_item_sparse: file_stamp_hashed(Some(&dbd_dir.join("ItemSparse.dbd"))),
        dbd_item: file_stamp_hashed(Some(&dbd_dir.join("Item.dbd"))),
        build_info: build_info_stamp,
        casc_config: file_stamp_hashed(casc_cfg.as_deref()),
        casc_indices: casc_idxs.iter().map(|p| file_stamp_hashed(Some(p.as_path()))).collect(),
        casc_ranges: Vec::new(),
        sparse_csv: file_stamp_hashed(Some(&gdir.join("ItemSparse.csv"))),
        item_csv: file_stamp_hashed(Some(&gdir.join("Item.csv"))),
        effect_csv: file_stamp_hashed(Some(&gdir.join("ItemEffect.csv"))),
        x_effect_csv: file_stamp_hashed(Some(&gdir.join("ItemXItemEffect.csv"))),
        spell_name_csv: file_stamp_hashed(Some(&gdir.join("SpellName.csv"))),
    })
}

fn classify_generation(
    key_decoded: &CacheKey,
    key_after: Option<&CacheKey>,
    ranges_unchanged: bool,
    source: &SourceInfo,
    casc_absent: bool,
) -> GenerationState {
    if !ranges_unchanged || key_after.is_none_or(|after| !key_decoded.matches_base(after)) {
        return GenerationState::InputsChanged;
    }
    if let Some(r) = &source.cache_unread {
        return GenerationState::Corrupt(format!("DBCache: {r}"));
    }
    if casc_absent {
        return GenerationState::NoLocalClient;
    }
    if let Some(r) = &source.casc_unread {
        return GenerationState::Corrupt(format!("CASC: {r}"));
    }
    if key_decoded.casc_ranges.is_empty() {
        return GenerationState::Corrupt("CASC: no archive ranges verified".into());
    }
    GenerationState::Complete
}

#[derive(Clone, Copy)]
enum ReadStage {
    BeforeSparse,
    AfterSparse,
}

fn make_persisted_in(
    home: &Path,
    client_dir: Option<&Path>,
    build: &str,
    mut on_stage: impl FnMut(ReadStage),
) -> io::Result<(PersistedCensus, GenerationState)> {
    let client = build.to_owned();
    let dbd_dir = home.join("gamedata").join("dbd").join(dbd::DBD_COMMIT);
    let gdir = home.join("gamedata").join(&client);

    let probe_paths = client_dir.map_or_else(Vec::new, probe::probe_files_in);
    let (probe_map, probe_done, probe_stamps) = probe::read_probe_with_stamps(&probe_paths);

    // Read and stamp DBCache.bin and .dbd files ONCE, deriving their FileStamps from the exact buffers decoded.
    let cache_path = client_dir.and_then(dbd::cache_path_in);
    let (dbcache_bytes, cache_stamp) = match cache_path.as_deref() {
        Some(p) => {
            let (b, st) = read_and_stamp(p)?;
            (Some(b), st)
        }
        None => (None, file_stamp_meta(None)),
    };
    let read_opt_dbd = |name: &str| -> io::Result<(Option<String>, FileStamp)> {
        let p = dbd_dir.join(format!("{name}.dbd"));
        if dbcache_bytes.is_some() {
            let (b, st) = read_and_stamp(&p)?;
            let text = String::from_utf8(b)
                .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("{name}.dbd UTF-8: {e}")))?;
            Ok((Some(text), st))
        } else {
            Ok((None, file_stamp_hashed(Some(&p))))
        }
    };
    let (dbd_sparse_text, dbd_sparse_stamp) = read_opt_dbd("ItemSparse")?;
    let (dbd_item_text, dbd_item_stamp) = read_opt_dbd("Item")?;

    let (cache_sparse, cache_item, cache_build, cache_unread, item_set_hotfixes, item_set_spell_hotfixes) =
        match dbcache_bytes.as_deref() {
            None => (HashMap::new(), HashMap::new(), None, None, 0, 0),
            Some(bytes) => match dbd::parse_hotfix_file(bytes) {
                Err(reason) => (HashMap::new(), HashMap::new(), None, Some(reason), 0, 0),
                Ok(hf) => {
                    let (sparse, build, unread) = dbd::served_from_file(
                        &hf,
                        ITEMSPARSE_HASH,
                        "ItemSparse",
                        &client,
                        dbd_sparse_text.as_deref(),
                    )?;
                    if unread.is_some() {
                        (HashMap::new(), HashMap::new(), build, unread, 0, 0)
                    } else {
                        let (item, _, _) = dbd::served_from_file(
                            &hf,
                            ITEM_HASH,
                            "Item",
                            &client,
                            dbd_item_text.as_deref(),
                        )?;
                        let set_cnt = hf
                            .by_table
                            .get(&ITEMSET_HASH)
                            .map_or(0, |m| m.values().filter(|(s, _)| *s == SERVED).count());
                        let setsp_cnt = hf
                            .by_table
                            .get(&ITEMSETSPELL_HASH)
                            .map_or(0, |m| m.values().filter(|(s, _)| *s == SERVED).count());
                        (sparse, item, build, None, set_cnt, setsp_cnt)
                    }
                }
            },
        };

    let mut sparse_cols: Vec<String> = vec![
        "Display_lang",
        "OverallQualityID",
        "ItemLevel",
        "RequiredLevel",
        "InventoryType",
        "SellPrice",
        "BuyPrice",
        "Stackable",
        "Bonding",
        "RequiredSkill",
        "RequiredSkillRank",
        "ItemDelay",
        "DmgVariance",
        "DamageType",
        "ItemSet",
        "ContainerSlots",
        "AllowableClass",
        "MinFactionID",
        "MinReputation",
        "StartQuestID",
        "LockID",
        "MaxCount",
        "LimitCategory",
        "Description_lang",
    ]
    .into_iter()
    .map(str::to_owned)
    .collect();
    for k in 0..10 {
        sparse_cols.push(format!("StatModifier_bonusStat_{k}"));
        sparse_cols.push(format!("StatPercentEditor_{k}"));
        sparse_cols.push(format!("StatPercentageOfSocket_{k}"));
    }
    for k in 0..3 {
        sparse_cols.push(format!("SocketType_{k}"));
    }
    for k in 0..5 {
        sparse_cols.push(format!("Flags_{k}"));
    }
    let sparse_refs: Vec<&str> = sparse_cols.iter().map(String::as_str).collect();

    on_stage(ReadStage::BeforeSparse);
    let (sparse_bytes, sparse_stamp) = read_and_stamp(&gdir.join("ItemSparse.csv"))?;
    on_stage(ReadStage::AfterSparse);
    let (sh, srows) = gamedata::parse_csv(&sparse_bytes);
    let sparse_map = parse_csv_row_map(
        &sh,
        srows,
        &sparse_refs,
        &["Display_lang", "Description_lang"],
        &["DmgVariance"],
    );

    let (item_bytes, item_stamp) = read_and_stamp(&gdir.join("Item.csv"))?;
    let (ih, irows) = gamedata::parse_csv(&item_bytes);
    let item_map = parse_csv_row_map(&ih, irows, &["ClassID", "SubclassID", "IconFileDataID"], &[], &[]);

    let rows = build_census(&sparse_map, &item_map, &cache_sparse, &cache_item, &probe_map);

    let build_info_path = client_dir.and_then(gamedata::build_info_from_client);
    let (build_info_stamp, installed) = match build_info_path.as_deref() {
        Some(p) if p.is_file() => {
            let (bytes, st) = read_and_stamp(p)?;
            let text = String::from_utf8(bytes)
                .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!(".build.info UTF-8: {e}")))?;
            (st, gamedata::installed_from_text(&text)?)
        }
        other => (file_stamp_meta(other), None),
    };
    let casc_loaded = casc::load_casc_tables_for(build_info_path.as_deref(), installed.as_ref());

    let cache_time = cache_stamp
        .mtime_ns
        .map(|ns| format_local_minute((ns / 1_000_000_000) as i64));

    let casc_tables = casc_loaded.tables.as_ref().map_or(0, CascTables::group_count);
    let (effect_bytes, effect_stamp) = read_and_stamp(&gdir.join("ItemEffect.csv"))?;
    let (x_effect_bytes, x_effect_stamp) = read_and_stamp(&gdir.join("ItemXItemEffect.csv"))?;
    let raw_effects = parse_raw_effects(&effect_bytes, &x_effect_bytes);
    let (spell_name_bytes, spell_name_stamp) = read_and_stamp(&gdir.join("SpellName.csv"))?;
    let spell_names = gamedata::parse_spell_names(&spell_name_bytes);

    let source = SourceInfo {
        client: client.clone(),
        cache_build,
        cache_time,
        cache_unread,
        probe_done,
        casc_version: casc_loaded.version,
        casc_unread: casc_loaded.unread,
        casc_tables,
        item_set_hotfixes,
        item_set_spell_hotfixes,
    };

    let key_decoded = CacheKey {
        schema: SCHEMA,
        build: client.clone(),
        cache: cache_stamp,
        probes: probe_stamps,
        dbd_item_sparse: dbd_sparse_stamp,
        dbd_item: dbd_item_stamp,
        build_info: build_info_stamp,
        casc_config: casc_loaded.cfg_stamp,
        casc_indices: casc_loaded.idx_stamps,
        casc_ranges: casc_loaded.ranges,
        sparse_csv: sparse_stamp,
        item_csv: item_stamp,
        effect_csv: effect_stamp,
        x_effect_csv: x_effect_stamp,
        spell_name_csv: spell_name_stamp,
    };

    // Compare the key derived from the exact decoded buffers against the current on-disk inputs
    // and consumed CASC archive ranges before deciding whether this generation may be published.
    let key_after = compute_base_cache_key_in(home, client_dir, &client).ok();
    let ranges_unchanged = if key_decoded.casc_ranges.is_empty() {
        true
    } else if let Some(bi) = build_info_path.as_deref().and_then(Path::parent) {
        casc::verify_archive_ranges(&bi.join("Data").join("data"), &key_decoded.casc_ranges)
    } else {
        false
    };
    let state = classify_generation(
        &key_decoded,
        key_after.as_ref(),
        ranges_unchanged,
        &source,
        casc_loaded.absent,
    );

    Ok((
        PersistedCensus {
            key: key_decoded,
            rows,
            tables: casc_loaded.tables,
            source,
            raw_effects,
            spell_names,
        },
        state,
    ))
}

fn key_digest_hex(key: &CacheKey) -> io::Result<String> {
    let bytes = serde_json::to_vec(key)?;
    // Deterministic 128-bit FNV-1a over canonical CacheKey JSON for content-addressed immutable paths.
    let mut h: u128 = 0x6c62_272e_07bb_0142_62b8_2175_6295_c58d;
    for &b in &bytes {
        h ^= u128::from(b);
        h = h.wrapping_mul(0x0000_0000_0100_0000_0000_0000_0000_013b);
    }
    Ok(format!("{h:032x}"))
}

fn py_snapshot_path_in(items_dir: &Path, build: &str, key: &CacheKey) -> io::Result<PathBuf> {
    let digest = key_digest_hex(key)?;
    Ok(items_dir.join(format!("{build}-{digest}.py.json")))
}

pub(crate) fn with_deadline<T>(deadline: std::time::Instant, f: impl FnOnce() -> io::Result<T>) -> io::Result<T> {
    gamedata::with_deadline(deadline, f)
}

pub(crate) fn gamedata_build_dir() -> io::Result<(String, PathBuf)> {
    let build = gamedata::game_build()?;
    gamedata::validate_build(&build)?;
    let dir = gamedata::home_dir()?.join("gamedata").join(&build);
    Ok((build, dir))
}

fn load_in(
    home: &Path,
    client_dir: Option<&Path>,
    cached: &Mutex<Option<Arc<Census>>>,
    build: &str,
) -> io::Result<Arc<Census>> {
    let base_key = compute_base_cache_key_in(home, client_dir, build)?;
    let verify_ranges = |ranges: &[CascRangeStamp]| -> bool {
        let Some(bi) = client_dir.and_then(gamedata::build_info_from_client) else {
            return false;
        };
        let Some(root) = bi.parent() else {
            return false;
        };
        casc::verify_archive_ranges(&root.join("Data").join("data"), ranges)
    };
    {
        let guard = cached.lock().unwrap();
        if let Some(c) = guard.as_ref()
            && c.key.matches_base(&base_key)
            && verify_ranges(&c.key.casc_ranges)
        {
            return Ok(Arc::clone(c));
        }
    }

    let path = home.join("items").join(format!("{build}.bin"));
    let built = if let Some(kept) = fs::read(&path)
        .ok()
        .and_then(|bytes| cache::decode_if_matching(&bytes, &base_key, verify_ranges).ok())
        .flatten()
        .filter(|p| p.tables.is_some() && p.source.cache_unread.is_none() && p.source.casc_unread.is_none())
    {
        kept
    } else {
        let read = || make_persisted_in(home, client_dir, build, |_| {});
        let mut generation = read()?;
        if generation.1 == GenerationState::InputsChanged {
            generation = read()?;
        }
        let (built, state) = generation;
        match state {
            GenerationState::InputsChanged => return Err(io::Error::other("item inputs changed during read")),
            GenerationState::Corrupt(reason) => {
                return Err(io::Error::other(format!("refusing to use rejected item generation ({reason})")));
            }
            GenerationState::NoLocalClient => return Ok(Arc::new(Census::from_persisted(built))),
            GenerationState::Complete => {
                if let Some(parent) = path.parent() {
                    let _ = fs::create_dir_all(parent);
                }
                let _ = settings::replace_file(&path, &cache::encode(&built));
            }
        }
        built
    };
    let census = Arc::new(Census::from_persisted(built));
    *cached.lock().unwrap() = Some(Arc::clone(&census));
    Ok(census)
}

/// Load the item census, reusing the in-process copy or on-disk compact binary cache when every
/// consumed input (including CASC archive byte ranges) matches. Corrupted cache files are treated
/// as misses; incomplete or mid-read changing inputs are never cached.
pub(crate) fn load() -> io::Result<Arc<Census>> {
    static CACHED: Mutex<Option<Arc<Census>>> = Mutex::new(None);
    let build = gamedata::game_build()?;
    prepare_inputs(&build)?;
    let home = gamedata::home_dir()?;
    let client = gamedata::client_dir();
    load_in(&home, client.as_deref(), &CACHED, &build)
}

pub(crate) fn resolve_ids(text: &str) -> io::Result<Vec<u32>> {
    let census = load()?;
    Ok(census.resolve(text))
}

/// Handle to a Python snapshot JSON file. Shared validated snapshots stay on disk at their
/// content-addressed path; ephemeral unvalidated snapshots (for degraded in-process child runs)
/// are private temp files removed when dropped and never published to the shared cache.
pub(crate) struct SnapshotFile {
    path: PathBuf,
    ephemeral: bool,
}

impl SnapshotFile {
    pub(crate) fn path(&self) -> &Path {
        &self.path
    }
}

impl Drop for SnapshotFile {
    fn drop(&mut self) {
        if self.ephemeral {
            let _ = fs::remove_file(&self.path);
        }
    }
}

fn serialize_snapshot_json(census: &Census) -> io::Result<Vec<u8>> {
    #[cfg(test)]
    census.serializations.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let mut items = serde_json::Map::new();
    for (&id, it) in &census.rows {
        if it.name.is_none()
            && it.quality.is_none()
            && it.cls.is_none()
            && it.sell.is_none()
            && it.buy.is_none()
            && it.skill.is_none()
        {
            continue;
        }
        items.insert(
            id.to_string(),
            serde_json::json!([
                it.state,
                it.name,
                it.quality,
                it.level,
                it.required_level,
                it.inventory,
                it.sell,
                it.buy,
                it.stack,
                it.bonding,
                it.skill,
                it.skill_rank,
                it.cls,
                it.sub,
                it.icon
            ]),
        );
    }
    let effects: Vec<serde_json::Value> = census
        .raw_effects
        .iter()
        .map(|e| serde_json::json!([e.item_id, e.row]))
        .collect();
    let payload = serde_json::json!({
        "key": census.key,
        "build": census.source.client,
        "items": items,
        "by_name": census.by_name,
        "effects": effects,
    });
    serde_json::to_vec(&payload).map_err(io::Error::other)
}

fn ensure_snapshot_for_census(
    census: &Census,
    items_dir: &Path,
    allow_ephemeral_without_client: bool,
) -> io::Result<SnapshotFile> {
    if census.tables.is_some() {
        let path = py_snapshot_path_in(items_dir, &census.source.client, &census.key)?;
        gamedata::produce_file(&path, || serialize_snapshot_json(census))?;
        Ok(SnapshotFile {
            path,
            ephemeral: false,
        })
    } else {
        if !allow_ephemeral_without_client {
            return Err(io::Error::other(
                "refusing to publish unvalidated item snapshot (no active Forever install)",
            ));
        }
        use std::sync::atomic::{AtomicU64, Ordering};
        static NEXT: AtomicU64 = AtomicU64::new(0);
        fs::create_dir_all(items_dir)?;
        let path = items_dir.join(format!(
            ".ephemeral-{}-{}.py.json",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let bytes = serialize_snapshot_json(census)?;
        settings::replace_file(&path, &bytes)?;
        Ok(SnapshotFile {
            path,
            ephemeral: true,
        })
    }
}

/// Immutable content-addressed JSON projection for Python tools (`WC_ITEMS_SNAPSHOT`), keyed on
/// the validated `CacheKey` digest. Refuses to publish any generation rejected by the binary cache,
/// and serializes concurrent producers via `produce_file` locking.
pub(crate) fn ensure_snapshot() -> io::Result<PathBuf> {
    let census = load()?;
    let items_dir = gamedata::home_dir()?.join("items");
    let snap = ensure_snapshot_for_census(&census, &items_dir, false)?;
    Ok(snap.path.clone())
}

/// Load the census ONCE and produce a Python snapshot bound to that exact census: shared
/// content-addressed cache when `Complete`, private RAII ephemeral file ONLY when the optional
/// local client install is absent (`NoLocalClient`), and error on any corrupt or moving input.
pub(crate) fn prepare_python_snapshot() -> io::Result<(SnapshotFile, Arc<Census>)> {
    let census = load()?;
    let items_dir = gamedata::home_dir()?.join("items");
    let snap = ensure_snapshot_for_census(&census, &items_dir, true)?;
    Ok((snap, census))
}

#[cfg(test)]
pub(crate) fn test_synthetic_snapshot(id: u32, name: &str) -> (SnapshotFile, Arc<Census>) {
    let key = CacheKey {
        schema: SCHEMA,
        build: "1.2.3.456".into(),
        cache: file_stamp_meta(None),
        probes: Vec::new(),
        dbd_item_sparse: file_stamp_meta(None),
        dbd_item: file_stamp_meta(None),
        build_info: file_stamp_meta(None),
        casc_config: file_stamp_meta(None),
        casc_indices: Vec::new(),
        casc_ranges: Vec::new(),
        sparse_csv: file_stamp_meta(None),
        item_csv: file_stamp_meta(None),
        effect_csv: file_stamp_meta(None),
        x_effect_csv: file_stamp_meta(None),
        spell_name_csv: file_stamp_meta(None),
    };
    let item = Item {
        id,
        state: "live".into(),
        name: Some(name.into()),
        quality: Some(1),
        level: Some(1),
        required_level: Some(0),
        inventory: Some(0),
        sell: Some(0),
        buy: Some(0),
        stack: Some(1),
        bonding: Some(0),
        skill: Some(0),
        skill_rank: Some(0),
        cls: Some(7),
        sub: Some(0),
        icon: Some(0),
        why: "synthetic".into(),
        name_from: Some("client".into()),
        delay: None,
        dmg_variance: None,
        dmg_type: None,
        item_set: None,
        container_slots: None,
        allowable_class: None,
        min_faction: None,
        min_reputation: None,
        start_quest: None,
        lock_id: None,
        max_count: None,
        limit_category: None,
        description: None,
        stat_allocs: None,
        sockets: None,
        flags: None,
    };
    let census = Arc::new(Census::from_persisted(PersistedCensus {
        key,
        rows: BTreeMap::from([(id, item)]),
        tables: None,
        source: SourceInfo {
            client: "1.2.3.456".into(),
            cache_build: None,
            cache_time: None,
            cache_unread: None,
            probe_done: None,
            casc_version: None,
            casc_unread: None,
            casc_tables: 0,
            item_set_hotfixes: 0,
            item_set_spell_hotfixes: 0,
        },
        raw_effects: Vec::new(),
        spell_names: HashMap::new(),
    }));
    let dir = std::env::temp_dir().join(format!("wc-synth-snap-{}", std::process::id()));
    let snap = ensure_snapshot_for_census(&census, &dir, true).unwrap();
    (snap, census)
}

/// Ensure non-item DB2 CSV tables exist for the active build, propagating any fetch failure,
/// and return `(build, gamedata/<build>)`.
pub(crate) fn ensure_gamedata_tables(tables: &[(&str, Option<&str>)]) -> io::Result<(String, PathBuf)> {
    let build = gamedata::game_build()?;
    gamedata::validate_build(&build)?;
    let dir = gamedata::home_dir()?.join("gamedata").join(&build);
    for &(t, locale) in tables {
        let canonical = canonical_non_item_table(t)?;
        let locale = gamedata::validate_locale(locale)?;
        let filename = match locale {
            Some(loc) => format!("{canonical}.{loc}.csv"),
            None => format!("{canonical}.csv"),
        };
        if !dir.join(filename).is_file() {
            gamedata::table_path(canonical, locale, &build)?;
        }
    }
    Ok((build, dir))
}

// --- Compare & formatting --------------------------------------------------------------------

#[derive(Clone, Debug, Serialize)]
pub(crate) struct ActiveBonus {
    pub(crate) set_id: u32,
    pub(crate) set_name: String,
    pub(crate) threshold: u32,
    pub(crate) spell_id: u32,
    pub(crate) spell_name: String,
}

#[derive(Clone, Debug)]
pub(crate) struct CompareSide {
    pub(crate) items: Vec<Result<ItemStats, u32>>,
    pub(crate) armor: Option<i64>,
    pub(crate) stats: BTreeMap<String, i64>,
    pub(crate) resistances: BTreeMap<String, i64>,
    pub(crate) active_bonuses: Vec<ActiveBonus>,
    pub(crate) limits: Vec<String>,
}

#[derive(Clone, Debug)]
pub(crate) struct CompareDeltas {
    pub(crate) armor: Option<i64>,
    pub(crate) stats: BTreeMap<String, i64>,
    pub(crate) resistances: BTreeMap<String, i64>,
    pub(crate) set_bonuses_gained: Vec<ActiveBonus>,
    pub(crate) set_bonuses_lost: Vec<ActiveBonus>,
}

#[derive(Clone, Debug)]
pub(crate) struct CompareResult {
    pub(crate) current: CompareSide,
    pub(crate) proposed: CompareSide,
    pub(crate) deltas: CompareDeltas,
    pub(crate) limits: Vec<String>,
}

pub(crate) fn compare_ids(census: &Census, current_ids: &[u32], proposed_ids: &[u32]) -> CompareResult {
    let eval_side = |ids: &[u32]| -> CompareSide {
        let mut items_out = Vec::with_capacity(ids.len());
        let mut armor = 0i64;
        let mut has_armor = false;
        let mut totals: BTreeMap<String, i64> = BTreeMap::new();
        let mut resists: BTreeMap<String, i64> = BTreeMap::new();
        let mut set_counts: BTreeMap<u32, u32> = BTreeMap::new();
        let mut sets_seen: HashMap<u32, ItemSetInfo> = HashMap::new();
        let mut limits: Vec<String> = Vec::new();
        for &iid in ids {
            let Some(st) = census.stats(iid) else {
                items_out.push(Err(iid));
                limits.push(format!("item {iid} has no local definition"));
                continue;
            };
            if let Some(a) = st.armor {
                armor += a;
                has_armor = true;
            }
            for (k, v) in st.stats.iter() {
                *totals.entry(k.to_owned()).or_insert(0) += v;
            }
            for (k, v) in st.resistances.iter() {
                *resists.entry(k.to_owned()).or_insert(0) += v;
            }
            if let Some(s) = &st.set {
                *set_counts.entry(s.id).or_insert(0) += 1;
                sets_seen.insert(s.id, s.clone());
            }
            for lim in &st.limits {
                if !limits.contains(lim) {
                    limits.push(lim.clone());
                }
            }
            items_out.push(Ok(st));
        }
        let mut active_bonuses = Vec::new();
        for (sid, cnt) in set_counts {
            if let Some(sinfo) = sets_seen.get(&sid) {
                for b in &sinfo.bonuses {
                    if cnt >= b.threshold {
                        active_bonuses.push(ActiveBonus {
                            set_id: sid,
                            set_name: sinfo.name.clone(),
                            threshold: b.threshold,
                            spell_id: b.spell_id,
                            spell_name: b.spell_name.clone(),
                        });
                    }
                }
            }
        }
        CompareSide {
            items: items_out,
            armor: has_armor.then_some(armor),
            stats: totals,
            resistances: resists,
            active_bonuses,
            limits,
        }
    };

    let cur = eval_side(current_ids);
    let prop = eval_side(proposed_ids);

    let mut stat_deltas = BTreeMap::new();
    for k in cur.stats.keys().chain(prop.stats.keys()).cloned().collect::<BTreeSet<_>>() {
        let d = prop.stats.get(&k).copied().unwrap_or(0) - cur.stats.get(&k).copied().unwrap_or(0);
        stat_deltas.insert(k, d);
    }
    let mut resist_deltas = BTreeMap::new();
    for k in cur.resistances.keys().chain(prop.resistances.keys()).cloned().collect::<BTreeSet<_>>() {
        let d = prop.resistances.get(&k).copied().unwrap_or(0) - cur.resistances.get(&k).copied().unwrap_or(0);
        resist_deltas.insert(k, d);
    }
    let armor_delta = if cur.armor.is_some() || prop.armor.is_some() {
        Some(prop.armor.unwrap_or(0) - cur.armor.unwrap_or(0))
    } else {
        None
    };

    let cur_b: BTreeMap<(u32, u32, u32), &ActiveBonus> = cur
        .active_bonuses
        .iter()
        .map(|b| ((b.set_id, b.threshold, b.spell_id), b))
        .collect();
    let prop_b: BTreeMap<(u32, u32, u32), &ActiveBonus> = prop
        .active_bonuses
        .iter()
        .map(|b| ((b.set_id, b.threshold, b.spell_id), b))
        .collect();

    let set_bonuses_gained: Vec<ActiveBonus> = prop_b
        .iter()
        .filter(|(k, _)| !cur_b.contains_key(*k))
        .map(|(_, &b)| b.clone())
        .collect();
    let set_bonuses_lost: Vec<ActiveBonus> = cur_b
        .iter()
        .filter(|(k, _)| !prop_b.contains_key(*k))
        .map(|(_, &b)| b.clone())
        .collect();

    let mut limits = cur.limits.clone();
    for lim in &prop.limits {
        if !limits.contains(lim) {
            limits.push(lim.clone());
        }
    }

    CompareResult {
        current: cur,
        proposed: prop,
        deltas: CompareDeltas {
            armor: armor_delta,
            stats: stat_deltas,
            resistances: resist_deltas,
            set_bonuses_gained,
            set_bonuses_lost,
        },
        limits,
    }
}

fn signed(n: i64) -> String {
    if n > 0 { format!("+{n}") } else { n.to_string() }
}

/// Format float matching Python's `%g` (6 significant digits, strip trailing zeros).
fn format_g(v: f64) -> String {
    if v == 0.0 {
        return if v.is_sign_negative() { "-0".into() } else { "0".into() };
    }
    let abs = v.abs();
    let exp = abs.log10().floor() as i32;
    if exp < -4 || exp >= 6 {
        let s = format!("{v:.5e}");
        if let Some((mant, ex)) = s.split_once('e') {
            let mant = mant.trim_end_matches('0').trim_end_matches('.');
            let ex_num: i32 = ex.parse().unwrap_or(0);
            return format!("{mant}e{ex_num:+03}");
        }
        return s;
    }
    let prec = (5 - exp).max(0) as usize;
    let s = format!("{v:.prec$}");
    if s.contains('.') {
        s.trim_end_matches('0').trim_end_matches('.').to_owned()
    } else {
        s
    }
}

fn format_gear_lines(census: &Census, st: &ItemStats) -> Vec<String> {
    let mut lines = Vec::new();
    if let Some(armor) = st.armor {
        if st.bonus_armor != 0 {
            lines.push(format!(
                "    armor: {armor} ({} base + {} bonus)",
                st.base_armor.unwrap_or(0),
                st.bonus_armor
            ));
        } else {
            lines.push(format!("    armor: {armor}"));
        }
    }
    if let Some(d) = &st.damage {
        let tag = if d.caster_flagged {
            " [caster-flagged: verify live tooltip]"
        } else {
            ""
        };
        lines.push(format!(
            "    weapon: {}-{} damage, speed {:.2}s ({:.2} dps){tag}",
            d.min, d.max, d.speed, d.dps
        ));
    } else if let Some(delay) = st.delay_ms {
        lines.push(format!("    speed: {:.2}s", (delay as f64) / 1000.0));
    }
    if !st.stats.is_empty() {
        let s: Vec<String> = st.stats.iter().map(|(k, v)| format!("{} {k}", signed(v))).collect();
        lines.push(format!("    stats: {}", s.join(", ")));
    }
    if !st.resistances.is_empty() {
        let r: Vec<String> = st
            .resistances
            .iter()
            .map(|(k, v)| format!("{} {k}", signed(v)))
            .collect();
        lines.push(format!("    resistances: {}", r.join(", ")));
    }
    if !st.effects.is_empty() {
        let eff: Vec<String> = st
            .effects
            .iter()
            .map(|e| {
                let cd = if e.cooldown_ms > 0 {
                    format!(", {}s cd", format_g((e.cooldown_ms as f64) / 1000.0))
                } else {
                    String::new()
                };
                format!("{}: {} (spell {}{cd})", e.trigger_name, e.spell_name, e.spell_id)
            })
            .collect();
        lines.push(format!("    effects: {}", eff.join("; ")));
    }
    if let Some(s) = &st.set {
        let members: Vec<String> = s
            .items
            .iter()
            .map(|&m| format!("{} ({m})", census.name(m).unwrap_or("?")))
            .collect();
        lines.push(format!("    set: {} (id {}) [{}]", s.name, s.id, members.join(", ")));
        if !s.bonuses.is_empty() {
            let bs: Vec<String> = s
                .bonuses
                .iter()
                .map(|b| format!("({}) {} (spell {})", b.threshold, b.spell_name, b.spell_id))
                .collect();
            lines.push(format!("    set bonuses: {}", bs.join("; ")));
        }
    }
    if !st.sockets.is_empty() {
        let socks: Vec<String> = st.sockets.iter().map(ToString::to_string).collect();
        lines.push(format!("    sockets: {}", socks.join(", ")));
    }
    if let Some(desc) = &st.description {
        lines.push(format!("    description: {desc}"));
    }
    lines
}

fn format_eglink_quests(res: io::Result<(Vec<(u32, String, u32)>, Vec<(u32, String)>)>) -> String {
    match res {
        Ok((asking, giving)) => {
            let ask_str = if asking.is_empty() {
                "none recorded".into()
            } else {
                asking
                    .iter()
                    .map(|(q, title, amt)| format!("{q} {title} (x{amt})"))
                    .collect::<Vec<_>>()
                    .join(", ")
            };
            let give_str = if giving.is_empty() {
                "none recorded".into()
            } else {
                giving
                    .iter()
                    .map(|(q, title)| format!("{q} {title}"))
                    .collect::<Vec<_>>()
                    .join(", ")
            };
            format!("quests (EG Link): asked for by {ask_str}; rewarded by {give_str}")
        }
        Err(err) => format!("quests (EG Link): unavailable ({err})"),
    }
}

fn format_quests_line(item_id: u32) -> String {
    format_eglink_quests(crate::compendium::eglink_item_quests(item_id))
}

fn lookup_text_with(
    census: &Census,
    queries: &[String],
    avail_rows: &HashMap<u32, BTreeMap<String, String>>,
    avail_at: &str,
) -> String {
    let mut lines = vec![census.source.head()];
    for q in queries {
        let hits: Vec<u32> = if !q.is_empty() && q.bytes().all(|b| b.is_ascii_digit()) {
            match q.parse::<u32>() {
                Ok(id) => vec![id],
                Err(_) => Vec::new(),
            }
        } else {
            census.named(q)
        };
        if hits.is_empty() {
            lines.push(format!("{q}: no item by that name in the client's tables or the cache"));
            continue;
        }
        for i in hits {
            let it = census.get(i);
            match it {
                None => lines.push(format!("{i}: definition unknown")),
                Some(it) => lines.push(format!(
                    "{i} {}: {} ({})",
                    it.name.as_deref().unwrap_or("?"),
                    it.state,
                    it.why
                )),
            }
            let ev_str = match avail_rows.get(&i) {
                Some(ev) if !ev.is_empty() => ev
                    .iter()
                    .map(|(k, v)| format!("{k}: {v}"))
                    .collect::<Vec<_>>()
                    .join("; "),
                _ => "unknown: no positive evidence".into(),
            };
            lines.push(format!("    availability ({avail_at}): {ev_str}"));
            lines.push(format!("    {}", format_quests_line(i)));
            let Some(it) = it else { continue };
            let mut details: Vec<String> = Vec::new();
            let push_opt = |d: &mut Vec<String>, label: &str, val: Option<i64>| {
                if let Some(v) = val {
                    d.push(format!("{label} {v}"));
                }
            };
            push_opt(&mut details, "quality", it.quality);
            push_opt(&mut details, "level", it.level);
            push_opt(&mut details, "required_level", it.required_level);
            push_opt(&mut details, "inventory", it.inventory);
            push_opt(&mut details, "sell", it.sell);
            push_opt(&mut details, "buy", it.buy);
            push_opt(&mut details, "stack", it.stack);
            push_opt(&mut details, "bonding", it.bonding);
            push_opt(&mut details, "skill", it.skill);
            push_opt(&mut details, "skill_rank", it.skill_rank);
            push_opt(&mut details, "cls", it.cls);
            push_opt(&mut details, "sub", it.sub);
            push_opt(&mut details, "icon", it.icon);
            details.push(
                match it.name_from.as_deref() {
                    Some("server") => "name from the server",
                    Some("client") => "name from the client table",
                    _ => "name unknown",
                }
                .to_owned(),
            );
            lines.push(format!("    {}", details.join("; ")));
            if let Some(st) = census.stats(i) {
                let gear_lines = format_gear_lines(census, &st);
                let has_gear = !gear_lines.is_empty();
                lines.extend(gear_lines);
                if has_gear {
                    for lim in &st.limits {
                        lines.push(format!("    limit: {lim}"));
                    }
                }
            }
        }
    }
    lines.join("\n")
}

/// Availability.lua's evidence by item (`observed:ah`, `defined:quest`...) and the batch it was
/// baked in, read again when the file changes.
pub(crate) type Availability = (HashMap<u32, BTreeMap<String, String>>, String);

pub(crate) fn availability() -> io::Result<Arc<Availability>> {
    static AVAIL: Mutex<Option<(FileStamp, Arc<Availability>)>> = Mutex::new(None);
    let path = gamedata::availability_path();
    let stamp = file_stamp_hashed(Some(&path));
    let mut guard = AVAIL.lock().unwrap();
    if guard.as_ref().is_none_or(|(s, _)| s != &stamp) {
        *guard = Some((stamp, Arc::new(gamedata::read_availability_file(&path)?)));
    }
    Ok(guard.as_ref().unwrap().1.clone())
}

/// Format item lookup output (for `item_info` MCP tool and `wow-companion items`).
pub(crate) fn lookup_text(queries: &[String]) -> io::Result<String> {
    let census = load()?;
    let avail = availability()?;
    Ok(lookup_text_with(&census, queries, &avail.0, &avail.1))
}

fn resolve_one(census: &Census, token: &str) -> io::Result<u32> {
    if !token.is_empty() && token.bytes().all(|b| b.is_ascii_digit()) {
        return token
            .parse::<u32>()
            .map_err(|_| io::Error::other(format!("invalid item id {token:?}")));
    }
    let hits = census.named(token);
    if hits.len() == 1 {
        return Ok(hits[0]);
    }
    if hits.is_empty() {
        return Err(io::Error::other(format!(
            "no item named {token:?} in the client's tables or cache"
        )));
    }
    let sample: Vec<String> = hits
        .iter()
        .take(5)
        .map(|&i| format!("{i} ({})", census.name(i).unwrap_or("?")))
        .collect();
    Err(io::Error::other(format!(
        "ambiguous item {token:?}: {}",
        sample.join(", ")
    )))
}

/// Format item comparison output (for `item_info mode=compare` and `wow-companion items compare`).
pub(crate) fn compare_text(current_tokens: &[String], proposed_tokens: &[String]) -> io::Result<String> {
    if proposed_tokens.is_empty() {
        return Err(io::Error::other("usage: wow-companion items compare <current...> -- <proposed...>"));
    }
    let census = load()?;
    let cur_ids: Vec<u32> = current_tokens
        .iter()
        .map(|t| resolve_one(&census, t))
        .collect::<io::Result<_>>()?;
    let prop_ids: Vec<u32> = proposed_tokens
        .iter()
        .map(|t| resolve_one(&census, t))
        .collect::<io::Result<_>>()?;
    let cmp = compare_ids(&census, &cur_ids, &prop_ids);

    let mut lines = vec![census.source.head()];
    for (title, side) in [("Current", &cmp.current), ("Proposed", &cmp.proposed)] {
        let names = if side.items.is_empty() {
            "(empty)".into()
        } else {
            side.items
                .iter()
                .map(|x| match x {
                    Ok(st) => format!("{} {}", st.item_id, st.name.as_deref().unwrap_or("?")),
                    Err(id) => format!("{id} ?"),
                })
                .collect::<Vec<_>>()
                .join(", ")
        };
        lines.push(format!("{title}: {names}"));
        for x in &side.items {
            match x {
                Err(id) => lines.push(format!("    {id}: definition unknown")),
                Ok(st) => {
                    lines.push(format!(
                        "  [{} {}] ({})",
                        st.item_id,
                        st.name.as_deref().unwrap_or("?"),
                        st.source
                    ));
                    for ln in format_gear_lines(&census, st) {
                        lines.push(format!("  {ln}"));
                    }
                }
            }
        }
    }
    lines.push("Deltas (Proposed - Current):".into());
    if let Some(da) = cmp.deltas.armor {
        lines.push(format!(
            "    Armor: {} ({} -> {})",
            signed(da),
            cmp.current.armor.unwrap_or(0),
            cmp.proposed.armor.unwrap_or(0)
        ));
    }
    for (k, &v) in &cmp.deltas.stats {
        lines.push(format!(
            "    {k}: {} ({} -> {})",
            signed(v),
            cmp.current.stats.get(k).copied().unwrap_or(0),
            cmp.proposed.stats.get(k).copied().unwrap_or(0)
        ));
    }
    for (k, &v) in &cmp.deltas.resistances {
        lines.push(format!(
            "    {k}: {} ({} -> {})",
            signed(v),
            cmp.current.resistances.get(k).copied().unwrap_or(0),
            cmp.proposed.resistances.get(k).copied().unwrap_or(0)
        ));
    }
    if !cmp.deltas.set_bonuses_gained.is_empty() {
        let s: Vec<String> = cmp
            .deltas
            .set_bonuses_gained
            .iter()
            .map(|b| format!("{} ({}) {} (spell {})", b.set_name, b.threshold, b.spell_name, b.spell_id))
            .collect();
        lines.push(format!("    Set bonuses gained: {}", s.join("; ")));
    }
    if !cmp.deltas.set_bonuses_lost.is_empty() {
        let s: Vec<String> = cmp
            .deltas
            .set_bonuses_lost
            .iter()
            .map(|b| format!("{} ({}) {} (spell {})", b.set_name, b.threshold, b.spell_name, b.spell_id))
            .collect();
        lines.push(format!("    Set bonuses lost: {}", s.join("; ")));
    }
    for lim in &cmp.limits {
        lines.push(format!("    limit: {lim}"));
    }
    Ok(lines.join("\n"))
}

// --- Direct facts API for `src/mcp/gear.rs` (zero subprocess, zero JSON seam) ----------------

#[derive(Clone, Debug, Serialize)]
pub(crate) struct GearFact {
    pub(crate) id: u32,
    pub(crate) name: Option<String>,
    pub(crate) state: String,
    pub(crate) source: String,
    pub(crate) quality: Option<u8>,
    pub(crate) ilvl: Option<u32>,
    pub(crate) required_level: Option<u32>,
    pub(crate) inventory: Option<i64>,
    pub(crate) cls: Option<i64>,
    pub(crate) sub: Option<i64>,
    pub(crate) bonding: Option<i64>,
    pub(crate) skill: Option<u32>,
    pub(crate) skill_rank: Option<u32>,
    pub(crate) allowable_class: Option<i64>,
    pub(crate) min_faction: Option<u32>,
    pub(crate) min_reputation: Option<u32>,
    pub(crate) armor: Option<i64>,
    pub(crate) base_armor: Option<i64>,
    pub(crate) bonus_armor: i64,
    pub(crate) stats: OrderedStats,
    pub(crate) resistances: OrderedStats,
    pub(crate) damage: Option<WeaponDamageInfo>,
    pub(crate) set: Option<GearSetFact>,
    pub(crate) effects: Vec<GearEffectFact>,
    pub(crate) limits: Vec<String>,
}

#[derive(Clone, Debug, Serialize)]
pub(crate) struct GearSetFact {
    pub(crate) id: u32,
    pub(crate) name: String,
    pub(crate) bonuses: Vec<SetBonusInfo>,
}

#[derive(Clone, Debug, Serialize)]
pub(crate) struct GearEffectFact {
    pub(crate) trigger: String,
    pub(crate) spell_id: u32,
    pub(crate) spell_name: String,
    pub(crate) cooldown_ms: i64,
}

#[derive(Clone, Debug)]
pub(crate) struct GearCatalog {
    pub(crate) source: String,
    pub(crate) items: BTreeMap<u32, GearFact>,
    /// (item class, subclass) -> the `ChrClasses` bitmask that may use it, -1 every class;
    /// a subclass absent has no proficiency any class learns.
    pub(crate) proficiency: HashMap<(i64, i64), i64>,
    /// The professions' skill lines (the client's `Profession` table).
    pub(crate) profession_lines: BTreeSet<u32>,
}

/// Every weapon and armor item the census holds with an inventory type, built once per census.
pub(crate) fn load_gear_facts() -> io::Result<Arc<GearCatalog>> {
    let census = load()?;
    census.gear.get_or_init(|| gear_catalog(&census)).clone().map_err(io::Error::other)
}

fn gear_catalog(census: &Census) -> Result<Arc<GearCatalog>, String> {
    let facts = census.spell_facts()?;
    let (proficiency, profession_lines) = (facts.proficiency.clone(), facts.profession_lines.clone());
    let mut items = BTreeMap::new();
    for (&id, it) in &census.rows {
        if it.inventory.unwrap_or(0) == 0 || !matches!(it.cls, Some(2 | 4)) {
            continue;
        }
        let st = census.stats(id);
        let (armor, base_armor, bonus_armor, stats, resistances, damage, set, effects, limits) = match st {
            Some(st) => (
                st.armor,
                st.base_armor,
                st.bonus_armor,
                st.stats,
                st.resistances,
                st.damage,
                st.set.map(|s| GearSetFact {
                    id: s.id,
                    name: s.name,
                    bonuses: s.bonuses,
                }),
                st.effects
                    .into_iter()
                    .map(|e| GearEffectFact {
                        trigger: e.trigger_name,
                        spell_id: e.spell_id,
                        spell_name: e.spell_name,
                        cooldown_ms: e.cooldown_ms,
                    })
                    .collect(),
                st.limits,
            ),
            None => (None, None, 0, OrderedStats::default(), OrderedStats::default(), None, None, Vec::new(), Vec::new()),
        };
        items.insert(
            id,
            GearFact {
                id,
                name: it.name.clone(),
                state: it.state.clone(),
                source: it.name_from.clone().unwrap_or_else(|| "unknown".into()),
                quality: it.quality.and_then(|v| u8::try_from(v).ok()),
                ilvl: it.level.and_then(|v| u32::try_from(v).ok()),
                required_level: it.required_level.and_then(|v| u32::try_from(v).ok()),
                inventory: it.inventory,
                cls: it.cls,
                sub: it.sub,
                bonding: it.bonding,
                skill: it.skill.and_then(|v| u32::try_from(v).ok()),
                skill_rank: it.skill_rank.and_then(|v| u32::try_from(v).ok()),
                allowable_class: it.allowable_class,
                min_faction: it.min_faction.and_then(|v| u32::try_from(v).ok()),
                min_reputation: it.min_reputation.and_then(|v| u32::try_from(v).ok()),
                armor,
                base_armor,
                bonus_armor,
                stats,
                resistances,
                damage,
                set,
                effects,
                limits,
            },
        );
    }

    Ok(Arc::new(GearCatalog { source: census.source.head(), items, proficiency, profession_lines }))
}

// --- Pack (`addon/WowCompanion_Items/Data.lua`) ----------------------------------------------

fn pack() -> io::Result<()> {
    let census = load()?;
    let rows: Vec<(u32, &Item)> = census
        .rows
        .iter()
        .filter(|(_, it)| it.name.is_some())
        .map(|(&id, it)| (id, it))
        .collect();
    let show = |v: Option<i64>| v.map_or_else(String::new, |n| n.to_string());
    let mut lines = Vec::with_capacity(rows.len());
    for &(id, it) in &rows {
        let nm = it.name.as_deref().unwrap_or("");
        let line = format!("{id}\t{nm}\t{}\t{}\t{}", show(it.quality), show(it.required_level), it.icon.unwrap_or(0));
        if line.matches('\t').count() != 4 || line.contains("]==]") || line.contains('\n') || line.contains('\r') {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("names the pack's lines cannot hold: {line:?}"),
            ));
        }
        lines.push(line);
    }
    let ids: Vec<u32> = rows.iter().map(|&(i, _)| i).collect();
    let prov = census.provenance(&ids);
    let pack_dir = settings::home().join("addon").join("WowCompanion_Items");
    let mut out = format!("-- generated by wow-companion items pack, never by hand: {prov}\n");
    out.push_str("WowCompanionItems.data = [==[\n\n");
    out.push_str(&lines.join("\n"));
    out.push_str("\n]==]\n");
    settings::replace_file(pack_dir.join("Data.lua"), out.as_bytes())?;
    println!("{} items named: {prov}\n{}", rows.len(), pack_dir.display());
    Ok(())
}

// --- CLI (`wow-companion items ...`) ---------------------------------------------------------

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    match args.first().map(String::as_str) {
        None | Some("summary") => {
            let census = load()?;
            println!("{}", census.source.head());
            let mut counts: BTreeMap<&str, usize> = BTreeMap::new();
            for it in census.rows.values() {
                *counts.entry(it.state.as_str()).or_insert(0) += 1;
            }
            let mut sorted: Vec<(&str, usize)> = counts.into_iter().collect();
            sorted.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(b.0)));
            for (st, n) in sorted {
                println!("{st:<16} {n}");
            }
            Ok(())
        }
        Some("list") => {
            let state = args
                .get(1)
                .ok_or_else(|| io::Error::other("usage: wow-companion items list <state>"))?;
            let census = load()?;
            for (&id, it) in &census.rows {
                if &it.state == state {
                    println!("{id}");
                }
            }
            Ok(())
        }
        Some("pack") => pack(),
        Some("snapshot") => {
            let path = ensure_snapshot()?;
            println!("{}", path.display());
            Ok(())
        }
        Some("effects") => {
            let census = load()?;
            println!("{}", serde_json::to_string(&census.raw_effects)?);
            Ok(())
        }
        Some("resolve") => {
            let query = args
                .get(1)
                .ok_or_else(|| io::Error::other("usage: wow-companion items resolve <id|name>"))?;
            let ids = resolve_ids(query)?;
            println!("{}", serde_json::to_string(&ids)?);
            Ok(())
        }
        Some("availability") => {
            let path = args
                .get(1)
                .map(PathBuf::from)
                .unwrap_or_else(gamedata::availability_path);
            let (rows, stamp) = gamedata::read_availability_file(&path)?;
            let keyed: BTreeMap<String, BTreeMap<String, String>> = rows
                .into_iter()
                .map(|(id, ev)| (id.to_string(), ev))
                .collect();
            println!(
                "{}",
                serde_json::to_string(&serde_json::json!({ "stamp": stamp, "rows": keyed }))?
            );
            Ok(())
        }
        Some("build") => {
            let build = gamedata::game_build()?;
            let dir = gamedata::home_dir()?.join("gamedata");
            println!("{build} {}", dir.display());
            Ok(())
        }
        Some("bake-build") => {
            let home = gamedata::home_dir()?;
            let client = gamedata::client_dir();
            let build = gamedata::bake_build(&home, client.as_deref())?;
            println!("{build}");
            Ok(())
        }
        Some("allowed-tables") => {
            println!("{}", allowed_non_item_tables_json()?);
            Ok(())
        }
        Some("table-path") => {
            let name = args
                .get(1)
                .ok_or_else(|| io::Error::other("usage: wow-companion items table-path <Table> [--locale <loc>] [--build <ver>]"))?;
            let canonical = canonical_non_item_table(name)?;
            let mut locale: Option<&str> = None;
            let mut build: Option<String> = None;
            let mut i = 2usize;
            while i < args.len() {
                match args[i].as_str() {
                    "--locale" => {
                        let val = args
                            .get(i + 1)
                            .map(String::as_str)
                            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "--locale requires a value"))?;
                        locale = gamedata::validate_locale(Some(val))?;
                        i += 2;
                    }
                    "--build" => {
                        let val = args
                            .get(i + 1)
                            .cloned()
                            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "--build requires a value"))?;
                        gamedata::validate_build(&val)?;
                        build = Some(val);
                        i += 2;
                    }
                    other => return Err(io::Error::other(format!("unknown option {other}"))),
                }
            }
            let build = match build {
                Some(b) => b,
                None => gamedata::game_build()?,
            };
            let path = gamedata::table_path(canonical, locale, &build)?;
            println!("{}", path.display());
            Ok(())
        }
        Some("compare") => {
            let rest = &args[1..];
            let (cur, prop) = if let Some(cut) = rest.iter().position(|a| a == "--") {
                (&rest[..cut], &rest[cut + 1..])
            } else if rest.len() == 2 {
                (&rest[0..1], &rest[1..2])
            } else {
                return Err(io::Error::other(
                    "usage: wow-companion items compare <current...> -- <proposed...>",
                ));
            };
            println!("{}", compare_text(cur, prop)?);
            Ok(())
        }
        Some("--") => {
            println!("{}", lookup_text(&args[1..])?);
            Ok(())
        }
        Some(_) => {
            println!("{}", lookup_text(args)?);
            Ok(())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE_DBD: &str = "COLUMNS
int ID
locstring Description_lang
locstring Display_lang
float Weight
int Price
int Quality
int Race

LAYOUT 1
BUILD 1.0.0.5-1.0.0.9, 1.60.1.71309
BUILD 12.0.0.71310
$noninline,id$ID<32>
Description_lang
Display_lang
Weight
Price<u32>
Race<16>[2]
Quality<8>

LAYOUT 2
BUILD 1.0.0.1
$id$ID<32>
Display_lang
";

    #[test]
    fn dbd_layout_and_record_decode_exact_bytes() {
        let fields = dbd::parse_layout(SAMPLE_DBD, "1.60.1.71309").unwrap();
        let names: Vec<&str> = fields.iter().map(|f| f.name.as_str()).collect();
        assert_eq!(names, ["Description_lang", "Display_lang", "Weight", "Price", "Race", "Quality"]);
        assert_eq!(dbd::parse_layout(SAMPLE_DBD, "1.0.0.7").as_deref(), Some(fields.as_slice()));
        let inline: Vec<String> = dbd::parse_layout(SAMPLE_DBD, "1.0.0.1")
            .unwrap()
            .into_iter()
            .map(|f| f.name)
            .collect();
        assert_eq!(inline, ["ID", "Display_lang"]);
        assert!(dbd::parse_layout(SAMPLE_DBD, "1.0.0.4").is_none());
        assert!(dbd::parse_layout(SAMPLE_DBD, "12.0.0.71309").is_none());
        assert!(dbd::parse_layout(SAMPLE_DBD, "1.60.1.71310").is_none());

        let mut data = Vec::new();
        data.extend_from_slice(b"Sealed\0Twig of the World Tree\0");
        data.extend_from_slice(&1.5f32.to_le_bytes());
        data.extend_from_slice(&56588u32.to_le_bytes());
        data.extend_from_slice(&(-1i16).to_le_bytes());
        data.extend_from_slice(&2i16.to_le_bytes());
        data.push(3u8);
        let row = dbd::decode_record(&fields, &data).unwrap();
        assert_eq!(row["Description_lang"], FieldValue::String("Sealed".into()));
        assert_eq!(row["Display_lang"], FieldValue::String("Twig of the World Tree".into()));
        assert_eq!(row["Weight"], FieldValue::Float(1.5));
        assert_eq!(row["Price"], FieldValue::Int(56588));
        assert_eq!(row["Race_0"], FieldValue::Int(-1));
        assert_eq!(row["Race_1"], FieldValue::Int(2));
        assert_eq!(row["Quality"], FieldValue::Int(3));

        let mut extra = data.clone();
        extra.push(0);
        assert!(dbd::decode_record(&fields, &extra).is_err());
        assert!(dbd::decode_record(&fields, &data[..data.len() - 1]).is_err());
    }

    fn sparse_row(name: &str, quality: i64, sell: i64) -> HashMap<String, FieldValue> {
        HashMap::from([
            ("Display_lang".into(), FieldValue::String(name.into())),
            ("OverallQualityID".into(), FieldValue::Int(quality)),
            ("ItemLevel".into(), FieldValue::Int(5)),
            ("RequiredLevel".into(), FieldValue::Int(0)),
            ("InventoryType".into(), FieldValue::Int(0)),
            ("SellPrice".into(), FieldValue::Int(sell)),
            ("BuyPrice".into(), FieldValue::Int(sell * 4)),
            ("Stackable".into(), FieldValue::Int(1)),
            ("Bonding".into(), FieldValue::Int(0)),
            ("RequiredSkill".into(), FieldValue::Int(0)),
            ("RequiredSkillRank".into(), FieldValue::Int(0)),
        ])
    }

    fn item_row(cls: i64, sub: i64, icon: i64) -> HashMap<String, FieldValue> {
        HashMap::from([
            ("ClassID".into(), FieldValue::Int(cls)),
            ("SubclassID".into(), FieldValue::Int(sub)),
            ("IconFileDataID".into(), FieldValue::Int(icon)),
        ])
    }

    #[test]
    fn census_precedence_matches_server_over_client_and_probe_quality() {
        let shipped = HashMap::from([
            (1, sparse_row("Linen Cloth", 1, 10)),
            (2, sparse_row("Old Name", 1, 10)),
            (3, sparse_row("Withheld", 4, 10)),
            (4, sparse_row("Unasked", 1, 10)),
        ]);
        let item = HashMap::from([
            (1, item_row(7, 5, 100)),
            (5, item_row(2, 5, 200)),
            (6, item_row(15, 0, 300)),
        ]);
        let cache = HashMap::from([
            (1, (SERVED, Some(sparse_row("Linen Cloth", 1, 10)))),
            (2, (SERVED, Some(sparse_row("New Name", 1, 99)))),
            (3, (REFUSED, None)),
            (5, (SERVED, Some(sparse_row("Twig of the World Tree", 3, 56588)))),
        ]);
        let cache_item = HashMap::from([(6, (SERVED, Some(item_row(12, 0, 301))))]);
        let probe = HashMap::from([(1, 1), (3, -1), (6, 2), (7, -2)]);
        let rows = build_census(&shipped, &item, &cache, &cache_item, &probe);

        assert_eq!(rows[&1].state, "live");
        assert_eq!(rows[&1].name.as_deref(), Some("Linen Cloth"));
        assert_eq!((rows[&1].cls, rows[&1].icon), (Some(7), Some(100)));
        assert_eq!(rows[&2].name.as_deref(), Some("New Name"));
        assert_eq!(rows[&2].sell, Some(99));
        assert_eq!(
            [2, 3, 5, 6].map(|i| rows[&i].name_from.as_deref()),
            [Some("server"), Some("client"), Some("server"), None]
        );
        assert_eq!(rows[&3].state, "refused");
        assert_eq!(rows[&3].name.as_deref(), Some("Withheld"));
        assert_eq!(rows[&4].state, "shipped-unasked");
        assert_eq!(rows[&5].state, "live");
        assert_eq!(rows[&5].name.as_deref(), Some("Twig of the World Tree"));
        assert_eq!(rows[&5].sell, Some(56588));
        assert_eq!(rows[&5].quality, Some(3));
        assert_eq!(rows[&5].cls, Some(2));
        assert_eq!(rows[&6].state, "live");
        assert_eq!(rows[&6].name, None);
        assert_eq!(rows[&6].quality, Some(2));
        assert_eq!(rows[&6].sell, None);
        assert_eq!(rows[&6].cls, Some(12));
        assert_eq!(rows[&7].state, "silent");
        assert_eq!(rows[&7].name, None);
        assert_eq!(rows[&7].quality, None);
    }

    #[test]
    fn gear_stats_and_compare_resolve_armor_weapons_resistances_and_sets() {
        let mut tbls = CascTables::default();
        tbls.armor_location.insert(3, [0.12, 0.12, 0.12, 0.12]);
        tbls.armor_quality.insert(47, [0.9, 0.95, 1.0, 1.1, 1.2, 1.2, 1.2]);
        tbls.armor_total.insert(47, [384.33, 789.22, 1615.24, 2837.87]);
        tbls.armor_shield.insert(60, [100.0, 200.0, 300.0, 2000.0, 2500.0, 2500.0, 2500.0]);
        tbls.damage.insert(
            "1h".into(),
            HashMap::from([(63, [22.6, 36.5, 37.7, 41.4963, 45.7761, 45.7761, 45.7761])]),
        );
        tbls.damage.insert(
            "1hc".into(),
            HashMap::from([(63, [22.6, 36.5, 37.7, 41.4963, 45.7761, 45.7761, 45.7761])]),
        );
        tbls.rand_prop_points.insert(
            47,
            [
                [35.0, 26.0, 20.0, 15.0, 11.0],
                [27.0, 20.0, 15.0, 11.0, 8.0],
                [20.0, 15.0, 11.0, 8.0, 6.0],
            ],
        );
        tbls.rand_prop_points.insert(
            63,
            [
                [46.0, 34.0, 26.0, 19.0, 14.0],
                [36.0, 27.0, 20.0, 15.0, 11.0],
                [28.0, 21.0, 15.0, 12.0, 9.0],
            ],
        );
        tbls.item_sets.insert(
            41,
            casc::ItemSetDef {
                name: "Dal'Rend's Arms".into(),
                members: vec![101, 102],
                bonuses: vec![(2, 14056)],
            },
        );
        let src = SourceInfo {
            client: "1.60.1.71346".into(),
            cache_build: None,
            cache_time: None,
            cache_unread: None,
            probe_done: None,
            casc_version: Some("1.60.1.71346".into()),
            casc_unread: None,
            casc_tables: 7,
            item_set_hotfixes: 0,
            item_set_spell_hotfixes: 0,
        };
        let mk = |id, name: &str, lvl, inv, cls, sub, delay, var, iset, allocs: Vec<(i64, i64, f64)>, f4| Item {
            id,
            state: "live".into(),
            name: Some(name.into()),
            quality: Some(3),
            level: Some(lvl),
            required_level: Some(lvl - 5),
            inventory: Some(inv),
            sell: Some(0),
            buy: Some(0),
            stack: Some(1),
            bonding: Some(1),
            skill: Some(0),
            skill_rank: Some(0),
            cls: Some(cls),
            sub: Some(sub),
            icon: Some(0),
            why: "shipped".into(),
            name_from: Some("client".into()),
            delay: Some(delay),
            dmg_variance: Some(var),
            dmg_type: Some(0),
            item_set: Some(iset),
            container_slots: Some(0),
            allowable_class: Some(-1),
            min_faction: Some(0),
            min_reputation: Some(0),
            start_quest: Some(0),
            lock_id: Some(0),
            max_count: Some(0),
            limit_category: Some(0),
            description: None,
            stat_allocs: Some(allocs),
            sockets: Some(Vec::new()),
            flags: Some([0, 0, 0, 0, f4]),
        };
        let rows = BTreeMap::from([
            (100, mk(100, "Prowler", 47, 3, 4, 2, 0, 0.0, 0, vec![(3, 4291, 0.0), (5, 3236, 0.0), (7, 3622, 0.0), (4, 5435, 0.0)], 0)),
            (103, mk(103, "Warden", 47, 3, 4, 2, 0, 0.0, 0, vec![(3, 3622, 0.0), (50, 32360, 0.0), (7, 5435, 0.0), (4, 4291, 0.0), (51, 5000, 0.0)], 0)),
            (101, mk(101, "Sacred Charge", 63, 21, 2, 7, 2800, 0.6, 41, vec![(4, 2667, 0.0), (32, 9333, 0.0)], 0)),
            (102, mk(102, "Tribal Guardian", 63, 22, 2, 7, 1800, 0.6, 41, vec![(12, 4667, 0.0), (50, 66666, 0.0)], 0x100)),
        ]);
        let dummy_key = CacheKey {
            schema: SCHEMA,
            build: "1.60.1.71346".into(),
            cache: file_stamp_meta(None),
            probes: Vec::new(),
            dbd_item_sparse: file_stamp_meta(None),
            dbd_item: file_stamp_meta(None),
            build_info: file_stamp_meta(None),
            casc_config: file_stamp_meta(None),
            casc_indices: Vec::new(),
            casc_ranges: Vec::new(),
            sparse_csv: file_stamp_meta(None),
            item_csv: file_stamp_meta(None),
            effect_csv: file_stamp_meta(None),
            x_effect_csv: file_stamp_meta(None),
            spell_name_csv: file_stamp_meta(None),
        };
        let equip = |item: u32, spell: u32| RawItemEffect {
            item_id: Some(item),
            row: BTreeMap::from([("TriggerType".into(), "1".into()), ("SpellID".into(), spell.to_string())]),
        };
        let census = Census::from_persisted(PersistedCensus {
            key: dummy_key,
            rows,
            tables: Some(tbls),
            source: src,
            raw_effects: vec![equip(101, 1306158), equip(101, 1306632)],
            spell_names: HashMap::from([(14056, "Attack Power 50".into()), (1306158, "Moonwoven".into()), (1306632, "Fallen Grove Walker".into())]),
        });
        // Moonwoven applies its auras unconditioned: stats. Fallen Grove Walker needs an area: an effect.
        let moonwoven = OrderedStats(vec![("Healing Power".into(), 22), ("Spell Damage".into(), 7)]);
        let _ = census.spells.set(Ok(spells::SpellFacts { equip: HashMap::from([(1306158, moonwoven)]), ..Default::default() }));
        let charge = census.stats(101).unwrap();
        assert_eq!(charge.stats.to_btree().get("Healing Power"), Some(&22));
        assert_eq!(charge.effects.iter().map(|e| e.spell_id).collect::<Vec<_>>(), [1306632]);
        let s1 = census.stats(100).unwrap();
        let s2 = census.stats(103).unwrap();
        assert_eq!(s1.armor, Some(104));
        assert_eq!((s2.armor, s2.base_armor, s2.bonus_armor), (Some(169), Some(104), 65));
        assert_eq!(s2.resistances.to_btree().get("Fire Resistance"), Some(&10));
        let cmp = compare_ids(&census, &[100], &[103]);
        assert_eq!(cmp.deltas.armor, Some(65));
        assert_eq!(cmp.deltas.stats.get("Stamina"), Some(&4));
        assert_eq!(cmp.deltas.stats.get("Agility"), Some(&-2));
        assert_eq!(cmp.deltas.resistances.get("Fire Resistance"), Some(&10));

        let mhs = census.stats(101).unwrap();
        let ohs = census.stats(102).unwrap();
        let mhd = mhs.damage.as_ref().unwrap();
        assert_eq!((mhd.min, mhd.max, mhd.speed), (81, 151, 2.8));
        assert!(ohs.damage.as_ref().unwrap().caster_flagged);
        assert!(ohs.limits.iter().any(|l| l.contains("caster-flagged")));
        let pair = compare_ids(&census, &[100], &[101, 102]);
        assert_eq!(pair.deltas.set_bonuses_gained.len(), 1);
        assert_eq!(pair.deltas.set_bonuses_gained[0].spell_id, 14056);
    }

    #[test]
    fn bake_build_and_availability_roundtrip() {
        let tmp = std::env::temp_dir().join(format!("wc-items-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(&tmp).unwrap();
        fs::write(
            tmp.join(".build.info"),
            "Active!DEC:1|Product!STRING:0|Version!STRING:0\n0|wowf|1.60.1.71091\n1|wowf|1.60.1.71309\n1|wowt|1.60.1.99999\n",
        )
        .unwrap();
        let client = tmp.join("_forever_");
        fs::write(tmp.join("character.txt"), "client 1.60.1 build 71309").unwrap();
        assert_eq!(gamedata::bake_build(&tmp, Some(&client)).unwrap(), "1.60.1.71309");
        fs::write(tmp.join("character.txt"), "client 1.60.1 build 99999").unwrap();
        assert!(gamedata::bake_build(&tmp, Some(&client)).is_err());

        let avail = "WowCompanionItems.baked = \"1.60.1.71309 / 2026-12-07 21:15\"\nWowCompanionItems.evidence = [==[\n\n10\tSeen at auction\tobserved:ah=listing\n]==]\n";
        let (rows, stamp) = gamedata::decode_availability(avail).unwrap();
        assert_eq!(stamp, "1.60.1.71309 / 2026-12-07 21:15");
        assert_eq!(rows[&10]["observed:ah"], "listing");
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn cache_integrity_bounds_eof_and_persist_policy() {
        let dummy_key = CacheKey {
            schema: SCHEMA,
            build: "1.60.1.70000".into(),
            cache: file_stamp_meta(None),
            probes: Vec::new(),
            dbd_item_sparse: file_stamp_meta(None),
            dbd_item: file_stamp_meta(None),
            build_info: file_stamp_meta(None),
            casc_config: file_stamp_meta(None),
            casc_indices: Vec::new(),
            casc_ranges: vec![CascRangeStamp {
                archive: 0,
                offset: 64,
                size: 128,
                crc32: 0x1122_3344,
            }],
            sparse_csv: file_stamp_meta(None),
            item_csv: file_stamp_meta(None),
            effect_csv: file_stamp_meta(None),
            x_effect_csv: file_stamp_meta(None),
            spell_name_csv: file_stamp_meta(None),
        };
        let src = SourceInfo {
            client: "1.60.1.70000".into(),
            cache_build: None,
            cache_time: None,
            cache_unread: None,
            probe_done: None,
            casc_version: Some("1.60.1.70000".into()),
            casc_unread: None,
            casc_tables: 7,
            item_set_hotfixes: 0,
            item_set_spell_hotfixes: 0,
        };
        let mut rows = BTreeMap::new();
        rows.insert(
            77,
            Item {
                id: 77,
                state: "live".into(),
                name: Some("Test Ring".into()),
                quality: Some(3),
                level: Some(50),
                required_level: Some(45),
                inventory: Some(11),
                sell: Some(12345),
                buy: Some(50000),
                stack: Some(1),
                bonding: Some(2),
                skill: Some(0),
                skill_rank: Some(0),
                cls: Some(4),
                sub: Some(0),
                icon: Some(1),
                why: "shipped".into(),
                name_from: Some("client".into()),
                delay: None,
                dmg_variance: None,
                dmg_type: None,
                item_set: None,
                container_slots: None,
                allowable_class: None,
                min_faction: None,
                min_reputation: None,
                start_quest: None,
                lock_id: None,
                max_count: None,
                limit_category: None,
                description: None,
                stat_allocs: None,
                sockets: None,
                flags: None,
            },
        );
        let persisted = PersistedCensus {
            key: dummy_key.clone(),
            rows,
            tables: None,
            source: src.clone(),
            raw_effects: Vec::new(),
            spell_names: HashMap::from([(10, "Test Spell".into())]),
        };

        let encoded = cache::encode(&persisted);
        let decoded = cache::decode_if_matching(&encoded, &dummy_key, |r| r == dummy_key.casc_ranges)
            .unwrap()
            .unwrap();
        assert_eq!(decoded.rows[&77].sell, Some(12345));
        // Archive byte-range mismatch must invalidate the cache hit even when base key matches.
        assert!(cache::decode_if_matching(&encoded, &dummy_key, |_| false).unwrap().is_none());

        // 1. Single-byte corruption (e.g. same-width price flip) MUST fail CRC32 check.
        let mut flipped = encoded.clone();
        let last = flipped.len() - 1;
        flipped[last] ^= 0x01;
        assert!(cache::decode_if_matching(&flipped, &dummy_key, |_| true).is_err());

        // 2. Trailing bytes with recomputed CRC32 MUST fail exact EOF check.
        let mut trailing = encoded.clone();
        trailing.push(0xAA);
        let new_crc = crc32fast::hash(&trailing[12..]);
        trailing[8..12].copy_from_slice(&new_crc.to_le_bytes());
        assert!(cache::decode_if_matching(&trailing, &dummy_key, |_| true).is_err());

        // 3. Oversized count in key (e.g. n_probes = u32::MAX) MUST fail bounds check without OOM.
        let mut bad_count = Vec::new();
        bad_count.extend_from_slice(b"WCIC");
        bad_count.extend_from_slice(&3u32.to_le_bytes());
        bad_count.extend_from_slice(&0u32.to_le_bytes());
        bad_count.extend_from_slice(&SCHEMA.to_le_bytes());
        bad_count.extend_from_slice(&0u32.to_le_bytes()); // build ""
        bad_count.extend_from_slice(&[0, 0, 0, 0, 0, 0, 0]); // empty FileStamp
        bad_count.extend_from_slice(&u32::MAX.to_le_bytes()); // giant n_probes
        let crc = crc32fast::hash(&bad_count[12..]);
        bad_count[8..12].copy_from_slice(&crc.to_le_bytes());
        assert!(cache::decode_if_matching(&bad_count, &dummy_key, |_| true).is_err());

        // 4. Real truncated DBCache.bin hotfix (matching build 70000, record claims 100 bytes, only 10 present)
        // MUST produce cache_unread = Some(...) and fail should_persist_census without supplying the flag manually.
        let mut trunc_hf = vec![0u8; 44 + 32 + 10];
        trunc_hf[0..4].copy_from_slice(b"XFTH");
        trunc_hf[8..12].copy_from_slice(&70000u32.to_le_bytes());
        trunc_hf[44..48].copy_from_slice(b"XFTH");
        trunc_hf[44 + 16..44 + 20].copy_from_slice(&ITEMSPARSE_HASH.to_le_bytes());
        trunc_hf[44 + 20..44 + 24].copy_from_slice(&100u32.to_le_bytes());
        trunc_hf[44 + 24..44 + 28].copy_from_slice(&100u32.to_le_bytes()); // claims 100 bytes
        trunc_hf[44 + 28] = SERVED;
        let (hf_rows, _, hf_unread) =
            dbd::served_from_bytes(Some(&trunc_hf), ITEMSPARSE_HASH, "ItemSparse", "1.60.1.70000").unwrap();
        assert!(hf_rows.is_empty());
        assert!(hf_unread.is_some(), "truncated DBCache.bin must set cache_unread");
        let mut trunc_src = src.clone();
        trunc_src.cache_unread = hf_unread;
        assert!(matches!(
            classify_generation(&dummy_key, Some(&dummy_key), true, &trunc_src, false),
            GenerationState::Corrupt(_)
        ));

        // 5. Real partial CASC decode (only 1 of 14 required tables present) AND all 14 malformed
        // 204-byte headers declaring 1 record with 0 sections MUST fail decode_casc_tables.
        let mut partial_blobs: HashMap<u32, Vec<u8>> = HashMap::new();
        let mut valid_aloc = vec![0u8; 204];
        valid_aloc[0..4].copy_from_slice(b"WDC5");
        valid_aloc[136..140].copy_from_slice(&1u32.to_le_bytes()); // rec_cnt = 1, sec_cnt = 0
        valid_aloc[152..156].copy_from_slice(&0xB191_1544u32.to_le_bytes()); // ArmorLocation hash
        partial_blobs.insert(1284818, valid_aloc);
        let (partial_tbls, _, partial_unread) = casc::decode_casc_tables(&partial_blobs, Some("1.60.1.70000".into()));
        assert!(partial_tbls.is_none(), "partial CASC must not return Some(tables)");
        assert!(partial_unread.is_some(), "partial CASC must set casc_unread");
        let mut partial_src = src.clone();
        partial_src.casc_unread = partial_unread;
        assert!(matches!(
            classify_generation(&dummy_key, Some(&dummy_key), true, &partial_src, false),
            GenerationState::Corrupt(_)
        ));

        // All 14 tables present as 204-byte headers declaring 1 record (or 0 records) and 0 sections MUST fail.
        let all14: &[(u32, u32)] = &[
            (1284818, 0xB191_1544),
            (1283021, 0xB94A_5807),
            (1283022, 0x029D_50FE),
            (1277741, 0xFFBB_8DC2),
            (1277743, 0xE0A6_BB08),
            (1277739, 0xF297_2767),
            (1277738, 0xD8C5_FD43),
            (1277742, 0x80A1_A0FA),
            (6156256, 0x30E3_2F7A),
            (6156258, 0xC2C8_66AF),
            (6156257, 0x72FD_7ADB),
            (1310245, 0x5D8C_EFA6),
            (1343609, ITEMSET_HASH),
            (1314689, ITEMSETSPELL_HASH),
        ];
        for declared_recs in [1u32, 0u32] {
            let mut empty14 = HashMap::new();
            for &(fdid, thash) in all14 {
                let mut hdr = vec![0u8; 204];
                hdr[0..4].copy_from_slice(b"WDC5");
                hdr[136..140].copy_from_slice(&declared_recs.to_le_bytes());
                hdr[152..156].copy_from_slice(&thash.to_le_bytes());
                empty14.insert(fdid, hdr);
            }
            let (t, _, u) = casc::decode_casc_tables(&empty14, Some("1.60.1.70000".into()));
            assert!(t.is_none() && u.is_some(), "14 malformed headers (rec_cnt={declared_recs}) must fail");
        }

        // 6. Real synthetic CASC archive byte replacement (identical size AND identical mtime)
        // MUST be detected by verify_archive_ranges and change the key digest.
        let casc_root = std::env::temp_dir().join(format!("wc-casc-fp-{}", std::process::id()));
        let _ = fs::remove_dir_all(&casc_root);
        let data_dir = casc_root.join("Data");
        let dfolder = data_dir.join("data");
        let cfg_dir = data_dir.join("config").join("aa").join("bb");
        fs::create_dir_all(&dfolder).unwrap();
        fs::create_dir_all(&cfg_dir).unwrap();
        let wrap_blte_n = |payload: &[u8]| -> Vec<u8> {
            let mut out = Vec::with_capacity(30 + 8 + 1 + payload.len());
            out.extend_from_slice(&[0u8; 30]); // 30-byte CASC data entry header
            out.extend_from_slice(b"BLTE");
            out.extend_from_slice(&0u32.to_be_bytes()); // header = 0 (single block)
            out.push(b'N');
            out.extend_from_slice(payload);
            out
        };
        let fdid_table: u32 = 1284818;
        let table_payload = b"SYNTHETIC-CASC-BLOB-A";
        let table_ckey: [u8; 16] = [0x22; 16];
        let table_ekey: [u8; 16] = [0x33; 16];
        let root_ckey: [u8; 16] = [0x11; 16];
        let root_ekey: [u8; 16] = [0x44; 16];
        let enc_ekey: [u8; 16] = [0x55; 16];

        // Build minimal TSFM v0 root containing 1 entry for fdid_table.
        let mut root_buf = Vec::new();
        root_buf.extend_from_slice(b"TSFM");
        root_buf.extend_from_slice(&100u32.to_le_bytes()); // >=100 -> rver=0, at=12
        root_buf.extend_from_slice(&0u32.to_le_bytes());
        root_buf.extend_from_slice(&1u32.to_le_bytes()); // n = 1
        root_buf.extend_from_slice(&0x1000_0000u32.to_le_bytes()); // no name hashes
        root_buf.extend_from_slice(&0x2u32.to_le_bytes()); // locale enUS bit
        root_buf.extend_from_slice(&(fdid_table as i32).to_le_bytes()); // delta from -1 -> fdid_table
        root_buf.extend_from_slice(&table_ckey);

        // Build minimal EN encoding table with 1 page (1024 bytes) holding root_ckey and table_ckey.
        let mut enc_buf = Vec::new();
        enc_buf.extend_from_slice(b"EN");
        enc_buf.push(1); // ver
        enc_buf.push(16); // ck
        enc_buf.push(16); // ek
        enc_buf.extend_from_slice(&1u16.to_be_bytes()); // cpage = 1 KiB
        enc_buf.extend_from_slice(&1u16.to_be_bytes()); // epage = 1 KiB
        enc_buf.extend_from_slice(&1u32.to_be_bytes()); // cpages = 1
        enc_buf.extend_from_slice(&0u32.to_be_bytes()); // epages = 0
        enc_buf.push(0); // unk
        enc_buf.extend_from_slice(&0u32.to_be_bytes()); // espec = 0
        // Page header: first_key (16 bytes) + md5 (16 bytes) = 32 bytes (root_ckey < table_ckey).
        enc_buf.extend_from_slice(&root_ckey);
        enc_buf.extend_from_slice(&[0u8; 16]);
        let mut page = vec![0u8; 1024];
        let mut po = 0usize;
        for (ck, ek) in [(&root_ckey, &root_ekey), (&table_ckey, &table_ekey)] {
            page[po] = 1; // cnt = 1
            page[po + 6..po + 22].copy_from_slice(ck);
            page[po + 22..po + 38].copy_from_slice(ek);
            po += 38;
        }
        enc_buf.extend_from_slice(&page);

        // Pack all 3 BLTE entries into data.000 and index them in 0000000001.idx.
        let mut arc = Vec::new();
        let mut idx_entries: Vec<([u8; 9], u64, u32)> = Vec::new();
        for (ek, payload) in [
            (&enc_ekey, enc_buf.as_slice()),
            (&root_ekey, root_buf.as_slice()),
            (&table_ekey, table_payload.as_slice()),
        ] {
            let off = arc.len() as u64;
            let entry = wrap_blte_n(payload);
            let sz = entry.len() as u32;
            arc.extend_from_slice(&entry);
            idx_entries.push((ek[0..9].try_into().unwrap(), off, sz));
        }
        let table_entry_off = idx_entries[2].1 as usize;
        let arc_path = dfolder.join("data.000");
        fs::write(&arc_path, &arc).unwrap();
        let orig_mtime = fs::metadata(&arc_path).unwrap().modified().unwrap();

        let mut idx = vec![0u8; 24];
        let head = 8u32;
        idx[0..4].copy_from_slice(&head.to_le_bytes());
        idx[15] = 30; // off_bits = 30 -> archive 0, offset in low 30 bits
        let start = (8 + head as usize + 15) / 16 * 16; // 32
        idx.resize(start + 8 + idx_entries.len() * 18, 0);
        idx[start..start + 4].copy_from_slice(&((idx_entries.len() * 18) as u32).to_le_bytes());
        for (i, (k9, off, sz)) in idx_entries.iter().enumerate() {
            let p = start + 8 + i * 18;
            idx[p..p + 9].copy_from_slice(k9);
            idx[p + 9] = ((off >> 32) & 0xFF) as u8;
            idx[p + 10..p + 14].copy_from_slice(&(*off as u32).to_be_bytes());
            idx[p + 14..p + 18].copy_from_slice(&sz.to_le_bytes());
        }
        // The bucket boundary at byte 2 bisects é. Exercise the index scan with a valid build key.
        fs::write(dfolder.join("0é0000001.idx"), b"not-an-idx").unwrap();
        fs::write(dfolder.join("0000000001.idx"), &idx).unwrap();
        let hex = |b: &[u8]| b.iter().map(|x| format!("{x:02x}")).collect::<String>();
        fs::write(
            cfg_dir.join("aabbccdd"),
            format!("encoding = {} {}\nroot = {}\n", hex(&[0u8; 16]), hex(&enc_ekey), hex(&root_ckey)),
        )
        .unwrap();

        let res1 =
            casc::read_casc_blobs_in(&data_dir, "1.60.1.70000".into(), "aabbccdd", &[fdid_table]).unwrap();
        assert!(res1.unread.is_none(), "{:?}", res1.unread);
        assert_eq!(res1.blobs[&fdid_table], table_payload);
        assert_eq!(res1.ranges.len(), 3);
        assert!(casc::verify_archive_ranges(&dfolder, &res1.ranges));

        // Oversized u32::MAX range MUST fail extent check immediately without allocating ~4 GiB.
        assert!(!casc::verify_archive_ranges(
            &dfolder,
            &[CascRangeStamp {
                archive: 0,
                offset: 0,
                size: u32::MAX,
                crc32: 0,
            }]
        ));

        let bad_utf8_key = casc::read_casc_blobs_in(&data_dir, "1.60.1.70000".into(), "éééé", &[fdid_table]).unwrap();
        assert!(bad_utf8_key.unread.is_some());
        let bad_input_paths = casc::input_paths_for(
            Some(&casc_root.join(".build.info")),
            Some(&gamedata::InstalledBuild {
                version: "1.60.1.70000".into(),
                build_key: "éééé".into(),
            }),
        );
        assert!(bad_input_paths.0.is_none());

        // Requesting an additional missing fdid MUST fail with unread instead of partial success.
        let miss =
            casc::read_casc_blobs_in(&data_dir, "1.60.1.70000".into(), "aabbccdd", &[fdid_table, 9999999]).unwrap();
        assert!(miss.blobs.is_empty());
        assert!(miss.unread.is_some());
        assert!(miss.ranges.is_empty());

        // Flip 1 byte in data.000 inside the consumed table payload, keeping EXACT SAME size and mtime!
        let mut arc2 = arc.clone();
        let last_payload_byte = table_entry_off + 30 + 8 + 1 + table_payload.len() - 1;
        arc2[last_payload_byte] = b'B';
        assert_eq!(arc2.len(), arc.len());
        fs::write(&arc_path, &arc2).unwrap();
        fs::OpenOptions::new().write(true).open(&arc_path).unwrap().set_modified(orig_mtime).unwrap();
        assert_eq!(fs::metadata(&arc_path).unwrap().len(), arc.len() as u64);
        assert_eq!(fs::metadata(&arc_path).unwrap().modified().unwrap(), orig_mtime);
        assert!(
            !casc::verify_archive_ranges(&dfolder, &res1.ranges),
            "same-size same-mtime archive replacement MUST fail range verification"
        );
        let res2 =
            casc::read_casc_blobs_in(&data_dir, "1.60.1.70000".into(), "aabbccdd", &[fdid_table]).unwrap();
        assert!(res2.unread.is_none());
        assert_ne!(res1.ranges, res2.ranges);

        // Oversized idx entry (sz = u32::MAX) MUST fail extent check immediately without allocating ~4 GiB.
        let mut huge_idx = idx.clone();
        let p0 = start + 8;
        huge_idx[p0 + 14..p0 + 18].copy_from_slice(&u32::MAX.to_le_bytes());
        fs::write(dfolder.join("0000000002.idx"), &huge_idx).unwrap();
        let huge_err = casc::read_casc_blobs_in(&data_dir, "1.60.1.70000".into(), "aabbccdd", &[fdid_table]).unwrap_err();
        assert_eq!(huge_err.kind(), io::ErrorKind::UnexpectedEof);
        let _ = fs::remove_dir_all(&casc_root);

        assert_eq!(
            classify_generation(&dummy_key, Some(&dummy_key), true, &src, false),
            GenerationState::Complete
        );
        let mut changed_key = dummy_key.clone();
        changed_key.cache.crc32 = Some(0xDEAD_BEEF);
        assert_eq!(
            classify_generation(&dummy_key, Some(&changed_key), true, &src, false),
            GenerationState::InputsChanged
        );

        // 7. Equal-size content replacement detected via FileStamp CRC32.
        let tmp = std::env::temp_dir().join(format!("wc-stamp-{}", std::process::id()));
        fs::write(&tmp, b"AAAA").unwrap();
        let s1 = file_stamp_hashed(Some(&tmp));
        fs::write(&tmp, b"AAAB").unwrap();
        let s2 = file_stamp_hashed(Some(&tmp));
        let _ = fs::remove_file(&tmp);
        assert_eq!(s1.size, s2.size);
        assert_ne!(s1.crc32, s2.crc32);
    }

    #[test]
    fn wdc5_and_encoding_bounds_checks_reject_malformed_inputs() {
        // 1. Exact reproducer from review finding 8: 204-byte WDC5 header with expected hash and sec_cnt = 1.
        let mut buf = vec![0u8; 204];
        buf[0..4].copy_from_slice(b"WDC5");
        let hash = 0x1234_5678u32;
        buf[152..156].copy_from_slice(&hash.to_le_bytes());
        buf[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1 (needs 40 more bytes)
        assert!(casc::read_wdc5(&buf, hash).is_none());

        // Giant sec_cnt = u32::MAX must return None without panicking or allocating.
        buf[200..204].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(casc::read_wdc5(&buf, hash).is_none());

        // Giant fsi_sz / pallet_sz / common_sz with sec_cnt = 0 must return None.
        buf[200..204].copy_from_slice(&0u32.to_le_bytes());
        buf[188..192].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(casc::read_wdc5(&buf, hash).is_none());

        // 2. Zero-width WDC5 section (rec_sz = 0, flags = 0, no ID list) with 1,000 and u32::MAX records
        // in a 244-byte fixture MUST be rejected without allocating.
        let mut zw = vec![0u8; 244];
        zw[0..4].copy_from_slice(b"WDC5");
        zw[144..148].copy_from_slice(&0u32.to_le_bytes()); // rec_sz = 0
        zw[152..156].copy_from_slice(&hash.to_le_bytes());
        zw[172..174].copy_from_slice(&0u16.to_le_bytes()); // flags = 0 (no ID list)
        zw[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1
        zw[204 + 8..204 + 12].copy_from_slice(&244u32.to_le_bytes()); // file_off = 244
        zw[204 + 12..204 + 16].copy_from_slice(&1000u32.to_le_bytes()); // s_recs = 1000
        assert!(casc::read_wdc5(&zw, hash).is_none(), "zero-width section with 1000 recs must fail");
        zw[204 + 12..204 + 16].copy_from_slice(&u32::MAX.to_le_bytes()); // s_recs = u32::MAX
        assert!(casc::read_wdc5(&zw, hash).is_none(), "zero-width section with u32::MAX recs must fail");

        // 3. Out-of-record field read (rec_sz = 4, field reads 8 bytes even though 16 trailing bytes exist)
        // MUST fail per-record bounds check.
        let mut oor = vec![0u8; 204 + 40 + 24 + 20];
        oor[0..4].copy_from_slice(b"WDC5");
        oor[144..148].copy_from_slice(&4u32.to_le_bytes()); // rec_sz = 4
        oor[152..156].copy_from_slice(&hash.to_le_bytes());
        oor[188..192].copy_from_slice(&24u32.to_le_bytes()); // fsi_sz = 24 (1 field)
        oor[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1
        let data_off = (204 + 40 + 24) as u32;
        oor[204 + 8..204 + 12].copy_from_slice(&data_off.to_le_bytes());
        oor[204 + 12..204 + 16].copy_from_slice(&1u32.to_le_bytes()); // s_recs = 1
        let fsi_off = 204 + 40;
        oor[fsi_off..fsi_off + 2].copy_from_slice(&0u16.to_le_bytes()); // boff = 0
        oor[fsi_off + 2..fsi_off + 4].copy_from_slice(&64u16.to_le_bytes()); // bsiz = 64 bits (8 bytes > rec_sz 4!)
        oor[fsi_off + 8..fsi_off + 12].copy_from_slice(&0u32.to_le_bytes()); // stype = 0
        assert!(casc::read_wdc5(&oor, hash).is_none(), "stype 0 out-of-record field must fail");
        oor[fsi_off + 8..fsi_off + 12].copy_from_slice(&1u32.to_le_bytes()); // stype = 1 (bitpacked)
        assert!(casc::read_wdc5(&oor, hash).is_none(), "stype 1 out-of-record bitfield must fail");

        // 4. Cross-field pallet index (field 0 pallet is 4 bytes, field 1 pallet is 4 bytes;
        // field 0 uses idx = 1 which would read into field 1's pallet slice) MUST fail.
        let mut xpal = vec![0u8; 204 + 40 + 48 + 8 + 4];
        xpal[0..4].copy_from_slice(b"WDC5");
        xpal[144..148].copy_from_slice(&4u32.to_le_bytes()); // rec_sz = 4
        xpal[152..156].copy_from_slice(&hash.to_le_bytes());
        xpal[188..192].copy_from_slice(&48u32.to_le_bytes()); // fsi_sz = 48 (2 fields)
        xpal[196..200].copy_from_slice(&8u32.to_le_bytes()); // pallet_sz = 8 (4 + 4)
        xpal[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1
        let rec_off = (204 + 40 + 48 + 8) as u32;
        xpal[204 + 8..204 + 12].copy_from_slice(&rec_off.to_le_bytes());
        xpal[204 + 12..204 + 16].copy_from_slice(&1u32.to_le_bytes()); // s_recs = 1
        let f0 = 204 + 40;
        xpal[f0 + 2..f0 + 4].copy_from_slice(&8u16.to_le_bytes());
        xpal[f0 + 4..f0 + 8].copy_from_slice(&4u32.to_le_bytes());
        xpal[f0 + 8..f0 + 12].copy_from_slice(&3u32.to_le_bytes());
        let f1 = f0 + 24;
        xpal[f1..f1 + 2].copy_from_slice(&8u16.to_le_bytes());
        xpal[f1 + 2..f1 + 4].copy_from_slice(&8u16.to_le_bytes());
        xpal[f1 + 4..f1 + 8].copy_from_slice(&4u32.to_le_bytes());
        xpal[f1 + 8..f1 + 12].copy_from_slice(&3u32.to_le_bytes());
        xpal[rec_off as usize] = 1;
        xpal[rec_off as usize + 1] = 0;
        assert!(casc::read_wdc5(&xpal, hash).is_none(), "cross-field pallet read must fail");

        // 4b. Declared relationship block < 12 bytes (11 bytes declared with 0 present) MUST fail.
        let mut bad_rel = vec![0u8; 204 + 40 + 4];
        bad_rel[0..4].copy_from_slice(b"WDC5");
        bad_rel[136..140].copy_from_slice(&1u32.to_le_bytes()); // rec_cnt = 1
        bad_rel[144..148].copy_from_slice(&4u32.to_le_bytes()); // rec_sz = 4
        bad_rel[152..156].copy_from_slice(&hash.to_le_bytes());
        bad_rel[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1
        bad_rel[204 + 8..204 + 12].copy_from_slice(&((204 + 40) as u32).to_le_bytes()); // file_off
        bad_rel[204 + 12..204 + 16].copy_from_slice(&1u32.to_le_bytes()); // s_recs = 1
        bad_rel[204 + 28..204 + 32].copy_from_slice(&11u32.to_le_bytes()); // s_rel_sz = 11 (< 12 and 0 bytes present!)
        assert!(casc::read_wdc5(&bad_rel, hash).is_none(), "11-byte relationship block with 0 bytes must fail");

        // 4c. Encrypted section (tact_key != 0) MUST fail rather than silently skipping records.
        let mut enc_sec = bad_rel.clone();
        enc_sec[204 + 28..204 + 32].copy_from_slice(&0u32.to_le_bytes());
        enc_sec[204..212].copy_from_slice(&1u64.to_le_bytes()); // tact_key != 0
        assert!(casc::read_wdc5(&enc_sec, hash).is_none(), "encrypted section must fail");

        // 4d. Mismatched record_count (header declares 2, section has 1) MUST fail.
        let mut bad_cnt = bad_rel.clone();
        bad_cnt[204 + 28..204 + 32].copy_from_slice(&0u32.to_le_bytes());
        bad_cnt[136..140].copy_from_slice(&2u32.to_le_bytes());
        assert!(casc::read_wdc5(&bad_cnt, hash).is_none(), "record_count mismatch must fail");

        // 5. Malformed CASC EncodingTable (unchecked page offsets / truncated page entry) MUST fail cleanly.
        let mut bad_enc = vec![0u8; 32];
        bad_enc[0..2].copy_from_slice(b"EN");
        bad_enc[3] = 16;
        bad_enc[4] = 16;
        bad_enc[5..7].copy_from_slice(&1u16.to_be_bytes());
        bad_enc[9..13].copy_from_slice(&100u32.to_be_bytes());
        assert!(casc::EncodingTable::parse(&bad_enc).is_none());

        let mut trunc_page_enc = vec![0u8; 22 + 32 + 1024];
        trunc_page_enc[0..2].copy_from_slice(b"EN");
        trunc_page_enc[3] = 16;
        trunc_page_enc[4] = 16;
        trunc_page_enc[5..7].copy_from_slice(&1u16.to_be_bytes());
        trunc_page_enc[9..13].copy_from_slice(&1u32.to_be_bytes());
        trunc_page_enc[22 + 32] = 200;
        let tbl = casc::EncodingTable::parse(&trunc_page_enc).unwrap();
        assert!(tbl.lookup_ekey(&[0u8; 16]).is_err());
    }

    #[test]
    fn snapshot_publication_locks_deadlines_and_rejection_policy() {
        let mut k1 = CacheKey {
            schema: SCHEMA,
            build: "1.60.1.70000".into(),
            cache: file_stamp_meta(None),
            probes: Vec::new(),
            dbd_item_sparse: file_stamp_meta(None),
            dbd_item: file_stamp_meta(None),
            build_info: file_stamp_meta(None),
            casc_config: file_stamp_meta(None),
            casc_indices: Vec::new(),
            casc_ranges: vec![CascRangeStamp {
                archive: 0,
                offset: 0,
                size: 64,
                crc32: 1,
            }],
            sparse_csv: file_stamp_meta(None),
            item_csv: file_stamp_meta(None),
            effect_csv: file_stamp_meta(None),
            x_effect_csv: file_stamp_meta(None),
            spell_name_csv: file_stamp_meta(None),
        };
        let d1 = key_digest_hex(&k1).unwrap();
        assert_eq!(d1.len(), 32);
        assert_eq!(d1, key_digest_hex(&k1).unwrap());
        k1.casc_ranges[0].crc32 = 2;
        let d2 = key_digest_hex(&k1).unwrap();
        assert_ne!(d1, d2);

        let expired = std::time::Instant::now() - std::time::Duration::from_secs(1);
        let err = with_deadline(expired, || gamedata::fetch_url("https://example.invalid/test")).unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::TimedOut);

        // Lock wait in produce_file MUST honor FETCH_DEADLINE rather than blocking indefinitely.
        let lock_dir = std::env::temp_dir().join(format!("wc-lock-dl-{}", std::process::id()));
        let _ = fs::remove_dir_all(&lock_dir);
        fs::create_dir_all(&lock_dir).unwrap();
        let target = lock_dir.join("table.csv");
        let lock_path = lock_dir.join("table.csv.lock");
        let held = settings::lock_file(&lock_path).unwrap();
        let start = std::time::Instant::now();
        let dl = start + std::time::Duration::from_millis(80);
        let lock_err = with_deadline(dl, || gamedata::produce_file(&target, || Ok(b"ID\n".to_vec()))).unwrap_err();
        assert_eq!(lock_err.kind(), io::ErrorKind::TimedOut);
        assert!(start.elapsed() < std::time::Duration::from_secs(2));
        drop(held);

        let snap_dir = lock_dir.join("items");
        // Swap ItemSparse during the read and restore it before the post-check.
        let swap_root = std::env::temp_dir().join(format!("wc-swap-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&swap_root);
        let swap_home = swap_root.join("wow-companion");
        let gdir = swap_home.join("gamedata").join("1.2.3.456");
        fs::create_dir_all(&gdir).unwrap();
        let review_csv = b"ID,Display_lang\n42,Review\n";
        let switch_csv = b"ID,Display_lang\n42,Switch\n";
        assert_eq!(review_csv.len(), switch_csv.len());
        let sparse_path = gdir.join("ItemSparse.csv");
        fs::write(&sparse_path, review_csv).unwrap();
        for tbl in ["Item", "ItemEffect", "ItemXItemEffect", "SpellName"] {
            fs::write(gdir.join(format!("{tbl}.csv")), b"ID\n").unwrap();
        }
        let (swapped_built, swapped_state) = make_persisted_in(&swap_home, None, "1.2.3.456", |stage| match stage {
            ReadStage::BeforeSparse => {
                fs::write(&sparse_path, switch_csv).unwrap();
            }
            ReadStage::AfterSparse => {
                fs::write(&sparse_path, review_csv).unwrap();
            }
        })
        .unwrap();
        assert_eq!(
            swapped_built.key.sparse_csv.crc32,
            Some(crc32fast::hash(switch_csv)),
            "key must be derived from the exact decoded buffer (Switch), not pre-read file"
        );
        assert_eq!(
            swapped_state,
            GenerationState::InputsChanged,
            "mid-read swap restored before post-check must be caught as InputsChanged"
        );

        let mem_cache = Mutex::new(None);
        let no_client = load_in(&swap_home, None, &mem_cache, "1.2.3.456").unwrap();
        let shared_path = py_snapshot_path_in(&snap_dir, &no_client.source.client, &no_client.key).unwrap();
        assert!(ensure_snapshot_for_census(&no_client, &snap_dir, false).is_err());
        assert!(!shared_path.exists(), "NoLocalClient generation must never be published to shared snapshot path");

        // Ephemeral child snapshot is allowed ONLY for NoLocalClient and cleans up on Drop.
        let eph_path = {
            let eph = ensure_snapshot_for_census(&no_client, &snap_dir, true).unwrap();
            assert_ne!(eph.path(), shared_path.as_path());
            assert!(eph.path().is_file());
            assert!(!shared_path.exists());
            eph.path().to_path_buf()
        };
        assert!(!eph_path.exists(), "ephemeral snapshot must be deleted on Drop");

        // Synthetic install with all 14 tables, exercising the memory and disk caches.
        let mk_wdc5 = |thash: u32, rec_sz: u32, fsi: &[(u16, u16, u32, u32, u32, u32)], pallet: &[u8], rec: &[u8], str_tbl: &[u8], rel: &[u8]| -> Vec<u8> {
            let mut b = vec![0u8; 204];
            b[0..4].copy_from_slice(b"WDC5");
            b[136..140].copy_from_slice(&1u32.to_le_bytes()); // rec_cnt = 1
            b[140..144].copy_from_slice(&(fsi.len() as u32).to_le_bytes());
            b[144..148].copy_from_slice(&rec_sz.to_le_bytes());
            b[152..156].copy_from_slice(&thash.to_le_bytes());
            b[172..174].copy_from_slice(&0x4u16.to_le_bytes()); // has ID list
            b[188..192].copy_from_slice(&((fsi.len() * 24) as u32).to_le_bytes());
            b[196..200].copy_from_slice(&(pallet.len() as u32).to_le_bytes());
            b[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1
            let sec_pos = b.len();
            b.resize(sec_pos + 40, 0);
            b.resize(b.len() + fsi.len() * 4, 0); // field_info
            for &(boff, bsiz, add_sz, stype, v1, v3) in fsi {
                b.extend_from_slice(&boff.to_le_bytes());
                b.extend_from_slice(&bsiz.to_le_bytes());
                b.extend_from_slice(&add_sz.to_le_bytes());
                b.extend_from_slice(&stype.to_le_bytes());
                b.extend_from_slice(&v1.to_le_bytes());
                b.extend_from_slice(&0u32.to_le_bytes());
                b.extend_from_slice(&v3.to_le_bytes());
            }
            b.extend_from_slice(pallet);
            let data_off = b.len() as u32;
            b.extend_from_slice(rec);
            b.extend_from_slice(str_tbl);
            b.extend_from_slice(&1u32.to_le_bytes()); // id = 1
            b.extend_from_slice(rel);
            b[sec_pos + 8..sec_pos + 12].copy_from_slice(&data_off.to_le_bytes());
            b[sec_pos + 12..sec_pos + 16].copy_from_slice(&1u32.to_le_bytes()); // s_recs = 1
            b[sec_pos + 16..sec_pos + 20].copy_from_slice(&(str_tbl.len() as u32).to_le_bytes());
            b[sec_pos + 24..sec_pos + 28].copy_from_slice(&4u32.to_le_bytes()); // s_id_sz = 4
            b[sec_pos + 28..sec_pos + 32].copy_from_slice(&(rel.len() as u32).to_le_bytes());
            b
        };
        let f32_u32 = |v: f32| v.to_bits();
        const SET_RECORD: u32 = 8;
        let make_all14 = |name_offset: u32, str_tbl: &[u8]| -> Vec<(u32, Vec<u8>)> {
            let mut f4_pal = Vec::new();
            for v in [1.0f32; 7] { f4_pal.extend_from_slice(&v.to_le_bytes()); }
            let mut f5_pal = Vec::new();
            for v in [10.0f32; 5] { f5_pal.extend_from_slice(&v.to_le_bytes()); }
            let mut aloc_rec = Vec::new();
            for _ in 0..4 { aloc_rec.extend_from_slice(&f32_u32(1.0).to_le_bytes()); }
            let aloc = mk_wdc5(0xB191_1544, 16, &[(0,32,0,1,0,0),(32,32,0,1,0,0),(64,32,0,1,0,0),(96,32,0,1,0,0)], &[], &aloc_rec, &[], &[]);
            let aq = mk_wdc5(0xB94A_5807, 4, &[(0,8,28,4,0,7)], &f4_pal, &[0,0,0,0], &[], &[]);
            let mut at_rec = vec![0u8; 20];
            for i in 1..5 { at_rec[i*4..(i+1)*4].copy_from_slice(&f32_u32(100.0).to_le_bytes()); }
            let at = mk_wdc5(0x029D_50FE, 20, &[(0,32,0,1,0,0),(32,32,0,1,0,0),(64,32,0,1,0,0),(96,32,0,1,0,0),(128,32,0,1,0,0)], &[], &at_rec, &[], &[]);
            let ash = mk_wdc5(0xFFBB_8DC2, 28, &[(0,224,0,0,0,0)], &[], &f4_pal, &[], &[]);
            let dmg = |h: u32| mk_wdc5(h, 4, &[(0,8,0,1,0,0),(8,8,28,4,0,7)], &f4_pal, &[0,0,0,0], &[], &[]);
            let mut rpp_pal = Vec::new();
            for _ in 0..3 { rpp_pal.extend_from_slice(&f5_pal); }
            let rpp = mk_wdc5(
                0x5D8C_EFA6,
                4,
                &[(0,0,0,2,0,0),(0,0,0,2,0,0),(0,0,0,2,0,0),(0,0,0,2,0,0),(0,8,20,4,0,5),(8,8,20,4,0,5),(16,8,20,4,0,5)],
                &rpp_pal,
                &[0,0,0,0],
                &[],
                &[],
            );
            let mut iset_rec = [0u8; SET_RECORD as usize];
            iset_rec[..4].copy_from_slice(&name_offset.to_le_bytes());
            let iset = mk_wdc5(
                ITEMSET_HASH,
                SET_RECORD,
                &[(0,32,0,0,0,0),(0,0,0,2,0,0),(0,0,0,2,0,0),(0,0,0,2,0,0),(32,8,4,4,0,1)],
                &42u32.to_le_bytes(),
                &iset_rec,
                str_tbl,
                &[],
            );
            let mut rel = Vec::new();
            rel.extend_from_slice(&1u32.to_le_bytes()); // 1 entry
            rel.extend_from_slice(&1u32.to_le_bytes()); // min_id
            rel.extend_from_slice(&1u32.to_le_bytes()); // max_id
            rel.extend_from_slice(&1u32.to_le_bytes()); // fk = set 1
            rel.extend_from_slice(&0u32.to_le_bytes()); // ridx = 0
            let issp = mk_wdc5(
                ITEMSETSPELL_HASH,
                8,
                &[(0,0,0,2,0,0),(0,32,0,1,0,0),(0,0,0,2,0,0),(32,32,0,1,0,0)],
                &[],
                &[1,0,0,0, 2,0,0,0],
                &[],
                &rel,
            );
            let mut v = vec![
                (1284818, aloc),
                (1283021, aq),
                (1283022, at),
                (1277741, ash),
                (1277743, dmg(0xE0A6_BB08)),
                (1277739, dmg(0xF297_2767)),
                (1277738, dmg(0xD8C5_FD43)),
                (1277742, dmg(0x80A1_A0FA)),
                (6156256, dmg(0x30E3_2F7A)),
                (6156258, dmg(0xC2C8_66AF)),
                (6156257, dmg(0x72FD_7ADB)),
                (1310245, rpp),
                (1343609, iset),
                (1314689, issp),
            ];
            v.sort_by_key(|(fdid, _)| *fdid);
            v
        };
        let write_casc_client = |client_root: &Path, name_offset, strings: &[u8]| -> (PathBuf, Vec<u8>) {
            let dfolder = client_root.join("Data/data");
            let cfg_dir = client_root.join("Data/config/aa/bb");
            fs::create_dir_all(&dfolder).unwrap();
            fs::create_dir_all(&cfg_dir).unwrap();
            fs::create_dir_all(client_root.join("_forever_")).unwrap();
            fs::write(
                client_root.join(".build.info"),
                "Active!DEC:1|Product!STRING:0|Version!STRING:0|Build Key!HEX:16\n1|wowf|1.2.3.456|aabbccdd\n",
            ).unwrap();
            let tables = make_all14(name_offset, strings);
            let root_ckey = [0x01u8; 16];
            let root_ekey = [0x81u8; 16];
            let enc_ekey = [0x80u8; 16];
            let mut root_buf = Vec::new();
            root_buf.extend_from_slice(b"TSFM");
            root_buf.extend_from_slice(&100u32.to_le_bytes());
            root_buf.extend_from_slice(&0u32.to_le_bytes());
            root_buf.extend_from_slice(&(tables.len() as u32).to_le_bytes());
            root_buf.extend_from_slice(&0x1000_0000u32.to_le_bytes());
            root_buf.extend_from_slice(&0x2u32.to_le_bytes());
            let mut prev = -1i64;
            for (fdid, _) in &tables {
                root_buf.extend_from_slice(&((i64::from(*fdid) - prev - 1) as i32).to_le_bytes());
                prev = i64::from(*fdid);
            }
            for i in 0..tables.len() {
                let mut ck = [0x10u8; 16];
                ck[15] = i as u8;
                root_buf.extend_from_slice(&ck);
            }
            let mut enc_buf = Vec::new();
            enc_buf.extend_from_slice(b"EN");
            enc_buf.push(1);
            enc_buf.push(16);
            enc_buf.push(16);
            enc_buf.extend_from_slice(&1u16.to_be_bytes());
            enc_buf.extend_from_slice(&1u16.to_be_bytes());
            enc_buf.extend_from_slice(&1u32.to_be_bytes());
            enc_buf.extend_from_slice(&0u32.to_be_bytes());
            enc_buf.push(0);
            enc_buf.extend_from_slice(&0u32.to_be_bytes());
            enc_buf.extend_from_slice(&root_ckey);
            enc_buf.extend_from_slice(&[0u8; 16]);
            let mut page = vec![0u8; 1024];
            let mut po = 0usize;
            page[po] = 1;
            page[po + 6..po + 22].copy_from_slice(&root_ckey);
            page[po + 22..po + 38].copy_from_slice(&root_ekey);
            po += 38;
            for i in 0..tables.len() {
                let mut ck = [0x10u8; 16];
                ck[15] = i as u8;
                let mut ek = [0x90u8; 16];
                ek[8] = i as u8;
                page[po] = 1;
                page[po + 6..po + 22].copy_from_slice(&ck);
                page[po + 22..po + 38].copy_from_slice(&ek);
                po += 38;
            }
            enc_buf.extend_from_slice(&page);
            let mut arc = Vec::new();
            let mut idx_entries: Vec<([u8; 9], u64, u32)> = Vec::new();
            let mut push_entry = |ek: &[u8; 16], payload: &[u8]| {
                let off = arc.len() as u64;
                arc.extend_from_slice(&[0u8; 30]);
                arc.extend_from_slice(b"BLTE");
                arc.extend_from_slice(&0u32.to_be_bytes());
                arc.push(b'N');
                arc.extend_from_slice(payload);
                let sz = (arc.len() as u64 - off) as u32;
                idx_entries.push((ek[0..9].try_into().unwrap(), off, sz));
            };
            push_entry(&enc_ekey, &enc_buf);
            push_entry(&root_ekey, &root_buf);
            for (i, (_, blob)) in tables.iter().enumerate() {
                let mut ek = [0x90u8; 16];
                ek[8] = i as u8;
                push_entry(&ek, blob);
            }
            let arc_path = dfolder.join("data.000");
            fs::write(&arc_path, &arc).unwrap();
            let mut idx = vec![0u8; 24];
            let head = 8u32;
            idx[0..4].copy_from_slice(&head.to_le_bytes());
            idx[15] = 30;
            let start_off = (8 + head as usize + 15) / 16 * 16;
            idx.resize(start_off + 8 + idx_entries.len() * 18, 0);
            idx[start_off..start_off + 4].copy_from_slice(&((idx_entries.len() * 18) as u32).to_le_bytes());
            for (i, (k9, off, sz)) in idx_entries.iter().enumerate() {
                let p = start_off + 8 + i * 18;
                idx[p..p + 9].copy_from_slice(k9);
                idx[p + 9] = ((off >> 32) & 0xFF) as u8;
                idx[p + 10..p + 14].copy_from_slice(&(*off as u32).to_be_bytes());
                idx[p + 14..p + 18].copy_from_slice(&sz.to_le_bytes());
            }
            fs::write(dfolder.join("0000000001.idx"), &idx).unwrap();
            let hex = |b: &[u8]| b.iter().map(|x| format!("{x:02x}")).collect::<String>();
            fs::write(
                cfg_dir.join("aabbccdd"),
                format!("encoding = {} {}\nroot = {}\n", hex(&[0u8; 16]), hex(&enc_ekey), hex(&root_ckey)),
            ).unwrap();
            (arc_path, arc)
        };

        let client_root = swap_root.join("client");
        let client_dir = client_root.join("_forever_");
        let binary = swap_home.join("items/1.2.3.456.bin");
        let strings = b"SetAlpha\0";
        // Neither bytes in the record nor the following ID list belong to the string table.
        for (offset, table) in [
            (SET_RECORD - 1, strings.as_slice()),
            (SET_RECORD + strings.len() as u32, strings.as_slice()),
            (SET_RECORD, &strings[..strings.len() - 1]),
        ] {
            write_casc_client(&client_root, offset, table);
            let err = load_in(&swap_home, Some(&client_dir), &mem_cache, "1.2.3.456").err().unwrap();
            assert!(err.to_string().contains("ItemSet name"), "{err}");
            assert!(!binary.exists());
            assert!(mem_cache.lock().unwrap().is_none());
        }
        let (arc_path, arc_v1) = write_casc_client(&client_root, SET_RECORD, strings);
        let orig_mtime = fs::metadata(&arc_path).unwrap().modified().unwrap();
        let c1 = load_in(&swap_home, Some(&client_dir), &mem_cache, "1.2.3.456").unwrap();
        assert_eq!(c1.item_set(1).unwrap().name, "SetAlpha");

        // Race the real projection path, then check a warm hit without relying on scheduling.
        let shared_path = py_snapshot_path_in(&snap_dir, &c1.source.client, &c1.key).unwrap();
        const READERS: usize = 4;
        let barrier = std::sync::Barrier::new(READERS);
        std::thread::scope(|scope| {
            for _ in 0..READERS {
                scope.spawn(|| {
                    barrier.wait();
                    let snapshot = ensure_snapshot_for_census(&c1, &snap_dir, false).unwrap();
                    assert_eq!(snapshot.path(), shared_path);
                });
            }
        });
        assert!(shared_path.is_file());
        ensure_snapshot_for_census(&c1, &snap_dir, false).unwrap();
        assert_eq!(c1.serializations.load(std::sync::atomic::Ordering::Relaxed), 1);

        // Same inputs and ranges, but a schema-7 decoder could take the name from the ID list.
        let mut old = cache::decode_if_matching(&fs::read(&binary).unwrap(), &c1.key, |_| true).unwrap().unwrap();
        old.key.schema = 7;
        old.tables.as_mut().unwrap().item_sets.get_mut(&1).unwrap().name = "\u{1}".into();
        fs::write(&binary, cache::encode(&old)).unwrap();
        *mem_cache.lock().unwrap() = None;
        let rebuilt = load_in(&swap_home, Some(&client_dir), &mem_cache, "1.2.3.456").unwrap();
        assert_eq!(rebuilt.item_set(1).unwrap().name, "SetAlpha");
        assert_ne!(py_snapshot_path_in(&snap_dir, &old.source.client, &old.key).unwrap(), shared_path);

        // Rewrite data.000 in place without changing size or mtime.
        let arc_v2: Vec<u8> = {
            let mut copy = arc_v1.clone();
            let pos = copy.windows(8).position(|w| w == b"SetAlpha").unwrap();
            copy[pos..pos + 8].copy_from_slice(b"SetBeta!");
            copy
        };
        assert_eq!(arc_v1.len(), arc_v2.len());
        fs::write(&arc_path, &arc_v2).unwrap();
        fs::OpenOptions::new().write(true).open(&arc_path).unwrap().set_modified(orig_mtime).unwrap();

        // Warm in-process cache MUST reject stale CASC range and reload SetBeta!
        let c2 = load_in(&swap_home, Some(&client_dir), &mem_cache, "1.2.3.456").unwrap();
        assert_eq!(c2.item_set(1).unwrap().name, "SetBeta!", "in-process cache hit must verify CASC ranges");

        // Now restore SetAlpha (same size, same mtime!) and clear in-process cache so ONLY on-disk `.bin` exists.
        fs::write(&arc_path, &arc_v1).unwrap();
        fs::OpenOptions::new().write(true).open(&arc_path).unwrap().set_modified(orig_mtime).unwrap();
        *mem_cache.lock().unwrap() = None;
        let c3 = load_in(&swap_home, Some(&client_dir), &mem_cache, "1.2.3.456").unwrap();
        assert_eq!(c3.item_set(1).unwrap().name, "SetAlpha", "on-disk .bin cache hit must verify CASC ranges");

        let _ = fs::remove_dir_all(&swap_root);
        let _ = fs::remove_dir_all(&lock_dir);
    }

    #[test]
    fn ownership_table_allowlist_and_display_nits() {
        for bad in ["ItemSparse", "itemsparse", "ITEM", "iTeMeFfEcT", "CreatureDisplayInfo"] {
            assert_eq!(canonical_non_item_table(bad).unwrap_err().kind(), io::ErrorKind::PermissionDenied, "{bad}");
        }
        assert_eq!(canonical_non_item_table("skillline").unwrap(), "SkillLine");
        assert_eq!(canonical_non_item_table("SpellName").unwrap(), "SpellName");

        // Locale and build identifier validation MUST block path traversal to ItemSparse.csv.
        for bad_loc in ["../ItemSparse", "..\\ItemSparse", "", "en", "enUS/..", "enUS&x=1", "ENus"] {
            assert_eq!(
                gamedata::validate_locale(Some(bad_loc)).unwrap_err().kind(),
                io::ErrorKind::PermissionDenied,
                "locale {bad_loc:?} must be rejected"
            );
            assert_eq!(
                gamedata::table_path("SpellName", Some(bad_loc), "1.60.1.71427").unwrap_err().kind(),
                io::ErrorKind::PermissionDenied,
                "table_path with locale {bad_loc:?} must be rejected"
            );
        }
        assert_eq!(gamedata::validate_locale(Some("koKR")).unwrap(), Some("koKR"));
        assert_eq!(gamedata::validate_locale(None).unwrap(), None);
        for bad_build in ["../1.60.1.71427", "1.60.1", "1.60.1.71427/..", "", "1.60.a.71427"] {
            assert_eq!(
                gamedata::validate_build(bad_build).unwrap_err().kind(),
                io::ErrorKind::PermissionDenied,
                "build {bad_build:?} must be rejected"
            );
        }
        assert!(gamedata::validate_build("1.60.1.71427").is_ok());

        // EG Link read errors must not render as "none recorded".
        let err_line = format_eglink_quests(Err(io::Error::other("corrupt index")));
        assert!(err_line.contains("unavailable (corrupt index)"), "{err_line}");
        assert!(!err_line.contains("none recorded"), "{err_line}");
        let empty_line = format_eglink_quests(Ok((vec![], vec![])));
        assert!(empty_line.contains("none recorded"), "{empty_line}");

        // Negative cooldown sentinel (-1 ms) must not render as "-0.001s cd".
        let dummy_key = CacheKey {
            schema: SCHEMA,
            build: "1.60.1.70000".into(),
            cache: file_stamp_meta(None),
            probes: Vec::new(),
            dbd_item_sparse: file_stamp_meta(None),
            dbd_item: file_stamp_meta(None),
            build_info: file_stamp_meta(None),
            casc_config: file_stamp_meta(None),
            casc_indices: Vec::new(),
            casc_ranges: Vec::new(),
            sparse_csv: file_stamp_meta(None),
            item_csv: file_stamp_meta(None),
            effect_csv: file_stamp_meta(None),
            x_effect_csv: file_stamp_meta(None),
            spell_name_csv: file_stamp_meta(None),
        };
        let census = Census::from_persisted(PersistedCensus {
            key: dummy_key,
            rows: BTreeMap::new(),
            tables: None,
            source: SourceInfo {
                client: "1.60.1.70000".into(),
                cache_build: None,
                cache_time: None,
                cache_unread: None,
                probe_done: None,
                casc_version: None,
                casc_unread: None,
                casc_tables: 0,
                item_set_hotfixes: 0,
                item_set_spell_hotfixes: 0,
            },
            raw_effects: Vec::new(),
            spell_names: HashMap::new(),
        });
        let st = ItemStats {
            item_id: 2243,
            name: Some("Test Mace".into()),
            source: "shipped".into(),
            tables_source: None,
            armor: None,
            base_armor: None,
            bonus_armor: 0,
            stats: OrderedStats::default(),
            resistances: OrderedStats::default(),
            damage: None,
            delay_ms: None,
            set: None,
            effects: vec![
                ItemEffectInfo {
                    trigger: 2,
                    trigger_name: "Chance on hit".into(),
                    spell_id: 18803,
                    spell_name: "Focus".into(),
                    charges: 0,
                    cooldown_ms: -1,
                },
                ItemEffectInfo {
                    trigger: 0,
                    trigger_name: "Use".into(),
                    spell_id: 100,
                    spell_name: "Burst".into(),
                    charges: 0,
                    cooldown_ms: 30_000,
                },
            ],
            sockets: Vec::new(),
            description: None,
            limits: Vec::new(),
        };
        let lines = format_gear_lines(&census, &st);
        let eff_line = lines.iter().find(|l| l.contains("effects:")).unwrap();
        assert!(!eff_line.contains("-0.001s cd"), "{eff_line}");
        assert!(eff_line.contains("Focus (spell 18803)"), "{eff_line}");
        assert!(eff_line.contains("Burst (spell 100, 30s cd)"), "{eff_line}");
    }

    #[test]
    fn real_dbcache_matches_shipped_names_and_forever_hotfix_items() -> io::Result<()> {
        let Some(path) = dbd::cache_path() else { return Ok(()) };
        let hotfix = dbd::parse_hotfix_file(&fs::read(path)?).map_err(io::Error::other)?;
        let build = gamedata::game_build()?;
        let census = if build.ends_with(&format!(".{}", hotfix.build)) {
            load()?
        } else {
            // A patch updates CASC before login refreshes DBCache. Check rejection, then test
            // the last session's DB2 rows and hotfixes against installed CASC without publishing.
            let (rows, _, unread) = dbd::served_from_file(&hotfix, ITEMSPARSE_HASH, "ItemSparse", &build, None)?;
            assert!(rows.is_empty() && unread.is_some());
            let export = gamedata::exported_build().expect("last login's Forever build");
            prepare_inputs(&export)?;
            let (session, state) = make_persisted_in(
                &gamedata::home_dir()?, gamedata::client_dir().as_deref(), &export, |_| {},
            )?;
            assert_eq!(state, GenerationState::Complete);
            assert_eq!(session.source.casc_version.as_deref(), Some(build.as_str()));
            assert!(session.tables.is_some());
            Arc::new(Census::from_persisted(session))
        };
        assert_eq!(census.source.cache_build, Some(hotfix.build));
        let collar = census.get(279253).expect("279253 Outlaw's Collar");
        assert_eq!(collar.name.as_deref(), Some("Outlaw's Collar"));
        assert_eq!(collar.name_from.as_deref(), Some("server"));
        let shroud = census.get(287044).expect("287044 Predator's Shroud");
        assert_eq!(shroud.name.as_deref(), Some("Predator's Shroud"));
        assert_eq!(shroud.name_from.as_deref(), Some("server"));
        assert!(census.get(287040).is_some(), "287040 present");
        assert!(census.get(287043).is_some(), "287043 present");

        if census.tables.is_some() {
            let c18 = compare_ids(&census, &[252534], &[252536]);
            assert_eq!(c18.deltas.armor, Some(65));
            assert_eq!(c18.deltas.stats.get("Stamina"), Some(&4));
            assert_eq!(c18.deltas.stats.get("Agility"), Some(&-2));
            assert_eq!(c18.deltas.stats.get("Intellect"), Some(&-6));
            let c2 = compare_ids(&census, &[2244, 15806], &[12940, 12939]);
            assert_eq!(c2.deltas.armor, Some(100));
            assert!(c2.deltas.set_bonuses_gained.iter().any(|b| b.spell_id == 14056));
            let dev = census.stats(15062).unwrap();
            let set = dev.set.as_ref().unwrap();
            assert_eq!(set.id, 143);
            assert!(set.bonuses.iter().any(|b| b.spell_id == 460230));
        }
        Ok(())
    }

    #[derive(Deserialize)]
    struct OraclePyRow {
        id: u32,
        item: Item,
        stats: Option<ItemStats>,
    }

    struct RawKeys(Vec<String>);

    impl<'de> serde::Deserialize<'de> for RawKeys {
        fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
            struct V;
            impl<'de> serde::de::Visitor<'de> for V {
                type Value = RawKeys;
                fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                    f.write_str("a JSON object")
                }
                fn visit_map<A: serde::de::MapAccess<'de>>(self, mut map: A) -> Result<Self::Value, A::Error> {
                    let mut keys = Vec::new();
                    while let Some(k) = map.next_key::<String>()? {
                        let _: serde::de::IgnoredAny = map.next_value()?;
                        keys.push(k);
                    }
                    keys.sort();
                    Ok(RawKeys(keys))
                }
            }
            deserializer.deserialize_map(V)
        }
    }

    #[derive(Deserialize)]
    struct OraclePyKeys {
        item: RawKeys,
        stats: Option<RawKeys>,
    }

    fn struct_keys<T: Serialize>(value: &T) -> Vec<String> {
        let mut keys: Vec<String> = serde_json::to_value(value)
            .unwrap()
            .as_object()
            .unwrap()
            .keys()
            .cloned()
            .collect();
        keys.sort();
        keys
    }

    fn compare_oracle_row(
        rust_item: &Item,
        rust_stats: &Option<ItemStats>,
        py_line: &str,
        expected_item_keys: &[String],
        expected_stats_keys: &[String],
    ) -> Result<(u32, Vec<String>), String> {
        let py: OraclePyRow = serde_json::from_str(py_line)
            .map_err(|e| format!("deserialize OraclePyRow: {e}"))?;
        let keys: OraclePyKeys = serde_json::from_str(py_line)
            .map_err(|e| format!("deserialize OraclePyKeys: {e}"))?;
        let id = py.id;
        let mut diffs = Vec::new();

        // Check raw JSON key sets so extra or missing Python fields can never be silently dropped by serde.
        if keys.item.0.as_slice() != expected_item_keys {
            let exp: BTreeSet<&str> = expected_item_keys.iter().map(String::as_str).collect();
            let got: BTreeSet<&str> = keys.item.0.iter().map(String::as_str).collect();
            let extra_py: Vec<_> = got.difference(&exp).copied().collect();
            let extra_rust: Vec<_> = exp.difference(&got).copied().collect();
            diffs.push(format!("item {id} key set mismatch: extra_py={extra_py:?}, extra_rust={extra_rust:?}"));
        }

        if rust_item != &py.item {
            let before = diffs.len();
            let rust_item_json = serde_json::to_value(rust_item).unwrap();
            let py_item_json = serde_json::to_value(&py.item).unwrap();
            let ro = rust_item_json.as_object().unwrap();
            let po = py_item_json.as_object().unwrap();
            for (k, pv) in po {
                let rv = &ro[k];
                if rv != pv {
                    diffs.push(format!("item {id}.{k}: rust={rv} != py={pv}"));
                }
            }
            if diffs.len() == before {
                diffs.push(format!("item {id}: typed inequality (rust={rust_item:?} != py={:?})", py.item));
            }
        }

        if let Some(py_stat_keys) = &keys.stats {
            if py_stat_keys.0.as_slice() != expected_stats_keys {
                let exp: BTreeSet<&str> = expected_stats_keys.iter().map(String::as_str).collect();
                let got: BTreeSet<&str> = py_stat_keys.0.iter().map(String::as_str).collect();
                let extra_py: Vec<_> = got.difference(&exp).copied().collect();
                let extra_rust: Vec<_> = exp.difference(&got).copied().collect();
                diffs.push(format!("stats {id} key set mismatch: extra_py={extra_py:?}, extra_rust={extra_rust:?}"));
            }
        }

        if rust_stats != &py.stats {
            let before = diffs.len();
            if let (Some(rs), Some(ps)) = (rust_stats, &py.stats) {
                if rs.stats != ps.stats {
                    diffs.push(format!("stats {id}.stats (ordered): rust={:?} != py={:?}", rs.stats.0, ps.stats.0));
                }
                if rs.resistances != ps.resistances {
                    diffs.push(format!(
                        "stats {id}.resistances (ordered): rust={:?} != py={:?}",
                        rs.resistances.0, ps.resistances.0
                    ));
                }
            }
            let rust_stats_json = serde_json::to_value(rust_stats).unwrap();
            let py_stats_json = serde_json::to_value(&py.stats).unwrap();
            if let (Some(ro), Some(po)) = (rust_stats_json.as_object(), py_stats_json.as_object()) {
                for (k, pv) in po {
                    let rv = &ro[k];
                    if rv != pv {
                        diffs.push(format!("stats {id}.{k}: rust={rv} != py={pv}"));
                    }
                }
            } else if diffs.len() == before {
                diffs.push(format!("stats {id}: rust={rust_stats_json} != py={py_stats_json}"));
            }
            if diffs.len() == before {
                diffs.push(format!("stats {id}: typed inequality (rust={rust_stats:?} != py={:?})", py.stats));
            }
        }

        Ok((id, diffs))
    }

    fn export_pinned_oracle_python(repo: &Path, commit: &str, dest: &Path) -> Result<(), String> {
        let local_itemdb = repo.join("tools").join("itemdb.py");
        if local_itemdb.exists() {
            return Err(format!(
                "local {} would shadow pinned oracle baseline {commit}",
                local_itemdb.display()
            ));
        }
        fs::create_dir_all(dest).map_err(|e| e.to_string())?;
        for name in ["guard.py", "game.py", "gamedata.py", "itemdb.py", "items.py"] {
            let spec = format!("{commit}:tools/{name}");
            let out = std::process::Command::new("git")
                .args(["-C", &repo.to_string_lossy(), "show", &spec])
                .output()
                .map_err(|e| format!("git show {spec} failed to launch: {e}"))?;
            if !out.status.success() {
                return Err(format!(
                    "oracle requires pinned baseline commit {commit} (shallow checkout?): git show {spec} failed: {}",
                    String::from_utf8_lossy(&out.stderr).trim()
                ));
            }
            fs::write(dest.join(name), &out.stdout).map_err(|e| e.to_string())?;
        }
        Ok(())
    }

    #[test]
    fn build_census_includes_cache_item_only_ids() {
        let sparse = HashMap::new();
        let item = HashMap::new();
        let cache_sparse = HashMap::new();
        let mut cache_item = HashMap::new();
        let mut row = HashMap::new();
        row.insert("ClassID".into(), FieldValue::Int(4));
        row.insert("SubclassID".into(), FieldValue::Int(2));
        row.insert("IconFileDataID".into(), FieldValue::Int(132755));
        cache_item.insert(999_001, (SERVED, Some(row)));
        cache_item.insert(999_002, (REMOVED, None));
        let probe = HashMap::new();

        let census = build_census(&sparse, &item, &cache_sparse, &cache_item, &probe);
        let served = census.get(&999_001).expect("Item-only DBCache SERVED ID must be included");
        assert_eq!(served.state, "live");
        assert_eq!(served.why, "cache Item served");
        assert_eq!(served.cls, Some(4));
        assert_eq!(served.sub, Some(2));
        assert_eq!(served.icon, Some(132755));

        let removed = census.get(&999_002).expect("Item-only DBCache REMOVED ID must be included");
        assert_eq!(removed.state, "refused");
        assert_eq!(removed.why, "cache Item removed");
    }

    #[test]
    fn oracle_comparison_fails_on_reversed_stat_order_and_extra_keys() {
        let item = Item {
            id: 42,
            state: "live".into(),
            name: Some("Test Blade".into()),
            quality: Some(3),
            level: Some(60),
            required_level: Some(55),
            inventory: Some(13),
            sell: Some(100),
            buy: Some(400),
            stack: Some(1),
            bonding: Some(2),
            skill: Some(0),
            skill_rank: Some(0),
            cls: Some(2),
            sub: Some(7),
            icon: Some(1),
            why: "shipped".into(),
            name_from: Some("client".into()),
            delay: Some(2000),
            dmg_variance: Some(0.1),
            dmg_type: Some(0),
            item_set: Some(0),
            container_slots: Some(0),
            allowable_class: Some(-1),
            min_faction: Some(0),
            min_reputation: Some(0),
            start_quest: Some(0),
            lock_id: Some(0),
            max_count: Some(0),
            limit_category: Some(0),
            description: None,
            stat_allocs: None,
            sockets: None,
            flags: None,
        };
        let rust_stats = Some(ItemStats {
            item_id: 42,
            name: Some("Test Blade".into()),
            source: "shipped".into(),
            tables_source: None,
            armor: None,
            base_armor: None,
            bonus_armor: 0,
            stats: OrderedStats(vec![("Stamina".into(), 10), ("Agility".into(), 5)]),
            resistances: OrderedStats(vec![("Fire".into(), 8), ("Frost".into(), 4)]),
            damage: None,
            delay_ms: Some(2000),
            set: None,
            effects: vec![],
            sockets: vec![],
            description: None,
            limits: vec![],
        });
        let expected_item_keys = struct_keys(&item);
        let expected_stats_keys = struct_keys(rust_stats.as_ref().unwrap());
        let py_item_str = serde_json::to_string(&item).unwrap();

        // Reversed stat insertion order (same JSON object keys, different order) MUST fail!
        let reversed = format!(
            r#"{{"id":42,"item":{py_item_str},"stats":{{"item_id":42,"name":"Test Blade","source":"shipped","tables_source":null,"armor":null,"base_armor":null,"bonus_armor":0,"stats":{{"Agility":5,"Stamina":10}},"resistances":{{"Frost":4,"Fire":8}},"damage":null,"delay_ms":2000,"set":null,"effects":[],"sockets":[],"description":null,"limits":[]}}}}"#
        );
        let (_, diffs) = compare_oracle_row(&item, &rust_stats, &reversed, &expected_item_keys, &expected_stats_keys).unwrap();
        assert!(diffs.iter().any(|d| d.contains("stats 42.stats (ordered)")), "{diffs:?}");
        assert!(diffs.iter().any(|d| d.contains("stats 42.resistances (ordered)")), "{diffs:?}");

        // Extra raw JSON key in Python item dict MUST fail even though serde ignores unknown fields!
        let mut extra_item: serde_json::Value = serde_json::to_value(&item).unwrap();
        extra_item.as_object_mut().unwrap().insert("probe_name".into(), serde_json::json!("oops"));
        let extra_line = format!(r#"{{"id":42,"item":{extra_item},"stats":null}}"#);
        let (_, diffs) = compare_oracle_row(&item, &None, &extra_line, &expected_item_keys, &expected_stats_keys).unwrap();
        assert!(diffs.iter().any(|d| d.contains("key set mismatch") && d.contains("probe_name")), "{diffs:?}");
    }

    #[test]
    fn oracle_prerequisites_fail_when_missing_or_shadowed() {
        let tmp = std::env::temp_dir().join(format!("wc-oracle-prereq-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(tmp.join("tools")).unwrap();
        fs::write(tmp.join("tools/itemdb.py"), "# shadow\n").unwrap();
        let err = export_pinned_oracle_python(&tmp, "02acd9f3", &tmp.join("out")).unwrap_err();
        assert!(err.contains("shadow"), "{err}");

        // Missing commit (not even a git repo / shallow checkout) MUST fail, not skip.
        fs::remove_file(tmp.join("tools/itemdb.py")).unwrap();
        let err = export_pinned_oracle_python(&tmp, "02acd9f3", &tmp.join("out")).unwrap_err();
        assert!(err.contains("pinned baseline"), "{err}");
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    #[ignore = "full 300k-item Python oracle; run with -- --ignored"]
    fn oracle_every_item_matches_python_field_by_field() {
        let dbcache = dbd::cache_path()
            .expect("oracle requires DBCache.bin (configure addons/WoW path before running --ignored oracle)");
        let repo = settings::home();
        let tmp = std::env::temp_dir().join(format!("wc-item-oracle-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        let py_dir = tmp.join("pinned_py");
        export_pinned_oracle_python(&repo, "02acd9f3", &py_dir)
            .expect("failed to export pinned Python oracle baseline");
        let tools_dir = repo.join("tools");

        let py_out = tmp.join("python_oracle.jsonl");
        let py_text = tmp.join("python_text.json");
        let script = r#"
import contextlib, io, json, os, sys
sys.path.insert(0, sys.argv[1])
sys.path.append(sys.argv[4])
import guard
sys.path.append(guard.packages())
import itemdb, items
itemdb.PACK = os.path.join(sys.argv[5], "addon", "WowCompanion_Items")
itemdb.STATUS_PATH = os.path.join(itemdb.PACK, "Availability.lua")
rows = itemdb.every()
src = itemdb.source()
tbls = itemdb.tables()
casc_note = "; CASC %s (%d tables)" % (src["casc_version"], src.get("casc_tables", 0)) if src.get("casc_version") else ""
head = "%s%s; probe %s" % (itemdb.described(src), casc_note, "done " + src["probe_done"] if src["probe_done"] else "not finished or not run")
with open(sys.argv[2], "w", encoding="utf-8") as f:
    f.write(json.dumps({"source": src, "head": head, "count": len(rows)}, separators=(",", ":")) + "\n")
    for i in sorted(rows):
        it = rows[i]
        st = itemdb.stats(i, it=it, tbls=tbls, src=src)
        d = it._asdict()
        if d["stat_allocs"] is not None:
            d["stat_allocs"] = [list(x) for x in d["stat_allocs"]]
        if d["sockets"] is not None:
            d["sockets"] = list(d["sockets"])
        if d["flags"] is not None:
            d["flags"] = list(d["flags"])
        f.write(json.dumps({"id": i, "item": d, "stats": st}, separators=(",", ":")) + "\n")
buf1 = io.StringIO()
with contextlib.redirect_stdout(buf1):
    items.main(["--", "279253", "287040", "287043", "287044", "15062", "12940", "11815"])
buf2 = io.StringIO()
with contextlib.redirect_stdout(buf2):
    items.main(["compare", "2244", "15806", "--", "12940", "12939"])
effs = [[iid, r] for iid, r in itemdb.effects()]
with open(sys.argv[3], "w", encoding="utf-8") as f:
    json.dump({"lookup": buf1.getvalue().rstrip("\n"), "compare": buf2.getvalue().rstrip("\n"), "effects": effs}, f, separators=(",", ":"))
"#;
        let status = std::process::Command::new("python")
            .args([
                "-I",
                "-c",
                script,
                &py_dir.to_string_lossy(),
                &py_out.to_string_lossy(),
                &py_text.to_string_lossy(),
                &tools_dir.to_string_lossy(),
                &repo.to_string_lossy(),
            ])
            .status()
            .expect("run python oracle");
        assert!(status.success(), "python oracle exporter failed");

        let census = load().unwrap();

        // Independently verify the raw input ID union (including cache_item-only IDs).
        let build = gamedata::game_build().expect("oracle requires client build");
        let csv_ids = |name: &str| -> BTreeSet<u32> {
            let path = gamedata::table_path(name, None, &build).unwrap();
            let (hdr, rows) = gamedata::parse_csv(&fs::read(path).unwrap());
            let id_idx = hdr.iter().position(|h| h == "ID").expect("ID column");
            rows.into_iter()
                .filter_map(|r| r.get(id_idx).and_then(|s| s.parse::<u32>().ok()))
                .collect()
        };
        let raw_sparse = csv_ids("ItemSparse");
        let raw_item = csv_ids("Item");
        let (raw_cache_sparse, _, _) = dbd::served(ITEMSPARSE_HASH, "ItemSparse", &build, Some(&dbcache)).unwrap();
        let (raw_cache_item, _, _) = dbd::served(ITEM_HASH, "Item", &build, Some(&dbcache)).unwrap();
        let (raw_probe, _) = probe::read_probe(None);
        let mut raw_union = BTreeSet::new();
        raw_union.extend(&raw_sparse);
        raw_union.extend(&raw_item);
        raw_union.extend(raw_cache_sparse.keys().copied());
        raw_union.extend(raw_cache_item.keys().copied());
        raw_union.extend(raw_probe.keys().copied());
        let rust_ids: BTreeSet<u32> = census.rows.keys().copied().collect();
        assert_eq!(rust_ids, raw_union, "Rust census IDs diverged from raw input ID union");

        let expected_item_keys = struct_keys(census.rows.values().next().expect("non-empty census"));
        let expected_stats_keys = struct_keys(
            &census
                .rows
                .keys()
                .find_map(|&id| census.stats(id))
                .expect("at least one item with stats"),
        );

        use std::io::{BufRead, BufReader};
        let mut reader = BufReader::new(fs::File::open(&py_out).unwrap()).lines();
        let meta: serde_json::Value = serde_json::from_str(&reader.next().unwrap().unwrap()).unwrap();

        // 1. Compare source metadata and header string.
        let rust_src = serde_json::to_value(&census.source).unwrap();
        assert_eq!(rust_src, meta["source"], "SourceInfo mismatch");
        assert_eq!(census.source.head(), meta["head"].as_str().unwrap(), "head string mismatch");

        // 2. Stream-compare EVERY item ID, all 34 Item fields (and raw key set), and all 16 stats(i) fields (including OrderedStats order and raw key set).
        let mut py_ids = BTreeSet::new();
        let mut total_diffs = 0usize;
        let mut diffs: Vec<String> = Vec::new();
        for line in reader {
            let line = line.unwrap();
            let id_end = line.find(",\"item\":").expect("oracle jsonl format");
            let id: u32 = line["{\"id\":".len()..id_end].parse().expect("oracle row id");
            py_ids.insert(id);
            let Some(it) = census.get(id) else {
                total_diffs += 1;
                if diffs.len() < 40 {
                    diffs.push(format!("item {id} missing in Rust"));
                }
                continue;
            };
            let st = census.stats(id);
            let (_, row_diffs) = compare_oracle_row(it, &st, &line, &expected_item_keys, &expected_stats_keys).unwrap();
            if !row_diffs.is_empty() {
                total_diffs += row_diffs.len();
                for d in row_diffs {
                    if diffs.len() < 40 {
                        diffs.push(d);
                    }
                }
            }
        }
        assert!(!py_ids.is_empty(), "oracle compared zero rows");

        let only_rust: Vec<u32> = rust_ids.difference(&py_ids).copied().collect();
        let unexpected_only_rust: Vec<u32> = only_rust
            .iter()
            .copied()
            .filter(|id| {
                !raw_cache_item.contains_key(id)
                    || raw_sparse.contains(id)
                    || raw_item.contains(id)
                    || raw_cache_sparse.contains_key(id)
                    || raw_probe.contains_key(id)
            })
            .collect();
        assert!(
            unexpected_only_rust.is_empty(),
            "extra IDs in Rust not explained by cache_item-only rows: {unexpected_only_rust:?}"
        );
        for hotfix_id in [279253u32, 287040, 287043, 287044] {
            assert!(rust_ids.contains(&hotfix_id), "missing Forever hotfix item {hotfix_id}");
        }

        // 3. Compare formatted lookup/compare text & raw effects() list.
        let extra: serde_json::Value = serde_json::from_slice(&fs::read(&py_text).unwrap()).unwrap();
        let queries: Vec<String> = ["279253", "287040", "287043", "287044", "15062", "12940", "11815"]
            .into_iter()
            .map(String::from)
            .collect();
        let rust_lookup = lookup_text(&queries).unwrap();
        // Historical 02acd9f3 Python formatted DB2's `-1` ms no-cooldown sentinel as `, -0.001s cd`
        // (fixed in Rust to omit non-positive cooldowns). Verify Rust drops it and matches everywhere else.
        let py_lookup = extra["lookup"].as_str().unwrap();
        assert!(py_lookup.contains(", -0.001s cd"), "expected historical baseline sentinel bug");
        assert!(!rust_lookup.contains("-0.001s cd"), "Rust must not display negative cooldown sentinel");
        assert_eq!(rust_lookup, py_lookup.replace(", -0.001s cd", ""), "lookup_text mismatch");
        let rust_compare = compare_text(
            &["2244".into(), "15806".into()],
            &["12940".into(), "12939".into()],
        )
        .unwrap();
        assert_eq!(rust_compare, extra["compare"].as_str().unwrap(), "compare_text mismatch");
        let rust_effs: Vec<serde_json::Value> = census
            .raw_effects
            .iter()
            .map(|e| serde_json::json!([e.item_id, e.row]))
            .collect();
        assert_eq!(
            serde_json::Value::Array(rust_effs),
            extra["effects"],
            "raw effects() mismatch"
        );

        let _ = fs::remove_dir_all(&tmp);
        assert!(
            total_diffs == 0 && diffs.is_empty(),
            "Oracle found {total_diffs} differences across {} items (showing first {}):\n{}",
            rust_ids.len(),
            diffs.len(),
            diffs.join("\n")
        );
        eprintln!(
            "oracle: {} items (raw union {}, cache_item-only {}) + lookup/compare text + {} raw effects matched field-by-field (0 differences)",
            rust_ids.len(),
            raw_union.len(),
            only_rust.len(),
            census.raw_effects.len()
        );
    }
}
