//! Auction house gear listings usable in the character's equipped slots, shown
//! beside each slot's currently equipped item. Facts only: no score, stat
//! weights, ranking formula or upgrade verdict.
//!
//! Item definitions and resolved base stats come directly from the single
//! Rust item-census owner (`crate::items`).
//!
//! All WoW 1.60.1 IDs and class bitmasks cite Forever client build 1.60.1.71427
//! (`ItemConstantsDocumentation.lua`, `SkillLineAbility.csv`, `Profession.csv`).

use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::{self, BufRead, Read},
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

use flate2::read::{GzDecoder, ZlibDecoder};
use serde_json::{Map, Value, json};
use wow_companion_settings::{self as settings, Settings};

use super::{Call, LIMIT};
use crate::{context, items::{self, GearCatalog as ItemCatalog, GearFact as ItemFact}, savedvars::{self, Lua}};

const DEFAULT_LIMIT: usize = 15;
const MAX_LIMIT: usize = 100;

/// Blizzard API ruleset -> (Alliance, Horde, Neutral) auction house IDs (`tools/auctions.py`).
const RULESET_HOUSES: [(u32, [u32; 3]); 4] = [
    (1, [110, 113, 116]),
    (2, [111, 114, 117]),
    (3, [119, 120, 121]),
    (15, [123, 124, 125]),
];

/// WoW `ChrClasses.db2` class ID -> `AllowableClass` / `SkillLineAbility.ClassMask` bit (`1 << (id - 1)`).
fn class_id_to_bit(id: u32) -> Option<i64> {
    match id {
        1 | 2 | 3 | 4 | 5 | 7 | 8 | 9 | 11 => Some(1_i64 << (id - 1)),
        _ => None,
    }
}

/// Forever `SkillLineAbility.csv` (1.60.1.71427): `Enum.ItemArmorSubclass` -> ClassMask.
/// Generic (0) and Cosmetic (5) are wearable by all classes; Libram/Idol/Totem map to their class.
fn armor_subclass_mask(sub: i64) -> Option<i64> {
    match sub {
        0 | 5 => Some(-1),       // Generic (jewelry/cloak/off-hand/shirt/tabard), Cosmetic
        1 => Some(1503),         // Cloth: SkillLine 415, Spell 9078, row 4999
        2 => Some(1103),         // Leather: SkillLine 414, Spell 9077, row 4998
        3 => Some(71),           // Mail: SkillLine 413, Spell 8737, row 4997
        4 => Some(3),            // Plate: SkillLine 293, Spell 750, row 4141
        6 => Some(67),           // Shield: SkillLine 433, Spell 9116, row 5006
        7 => Some(1 << 1),       // Libram: Paladin (class 2)
        8 => Some(1 << 10),      // Idol: Druid (class 11)
        9 => Some(1 << 6),       // Totem: Shaman (class 7)
        _ => None,
    }
}

fn armor_subclass_name(sub: i64) -> &'static str {
    match sub {
        0 => "Misc",
        1 => "Cloth",
        2 => "Leather",
        3 => "Mail",
        4 => "Plate",
        5 => "Cosmetic",
        6 => "Shield",
        7 => "Libram",
        8 => "Idol",
        9 => "Totem",
        _ => "Armor",
    }
}

/// Forever `SkillLineAbility.csv` (1.60.1.71427): `Enum.ItemWeaponSubclass` -> ClassMask.
fn weapon_subclass_mask(sub: i64) -> Option<i64> {
    match sub {
        0 => Some(79),           // 1H Axe: SkillLine 44, Spell 196, row 248
        1 => Some(71),           // 2H Axe: SkillLine 172, Spell 197, row 3213
        2 => Some(13),           // Bow: SkillLine 45, Spell 264, row 246
        3 => Some(13),           // Gun: SkillLine 46, Spell 266, row 251
        4 => Some(1115),         // 1H Mace: SkillLine 54, Spell 198, row 254
        5 => Some(1091),         // 2H Mace: SkillLine 160, Spell 199, row 3214
        6 => Some(1031),         // Polearm: SkillLine 229, Spell 200, row 2928
        7 => Some(399),          // 1H Sword: SkillLine 43, Spell 201, row 252
        8 => Some(7),            // 2H Sword: SkillLine 55, Spell 202, row 256
        10 => Some(1493),        // Staff: SkillLine 136, Spell 227, row 700
        13 => Some(1101),        // Fist/Unarmed: SkillLine 473, Spell 15590, row 8438
        14 | 20 => Some(-1),     // Generic (14), Fishing Pole (20)
        15 => Some(1501),        // Dagger: SkillLine 173, Spell 1180, row 1387
        16 => Some(13),          // Thrown: SkillLine 176, Spell 2567, row 1550
        18 => Some(13),          // Crossbow: SkillLine 226, Spell 5011, row 2929
        19 => Some(400),         // Wand: SkillLine 228, Spell 5009, row 2927
        _ => None,
    }
}

fn weapon_subclass_name(sub: i64) -> &'static str {
    match sub {
        0 => "1H Axe",
        1 => "2H Axe",
        2 => "Bow",
        3 => "Gun",
        4 => "1H Mace",
        5 => "2H Mace",
        6 => "Polearm",
        7 => "1H Sword",
        8 => "2H Sword",
        10 => "Staff",
        13 => "Fist",
        14 => "Weapon",
        15 => "Dagger",
        16 => "Thrown",
        18 => "Crossbow",
        19 => "Wand",
        20 => "Fishing Pole",
        _ => "Weapon",
    }
}

/// Forever `Profession.csv` + `CompendiumProfessions.ProfessionLines` (1.60.1.71427):
/// the 12 profession/secondary skill line IDs exported in `== skills ==` (`Export.lua`).
const EXPORTED_PROFESSION_IDS: [u32; 12] = [129, 164, 165, 171, 182, 185, 186, 197, 202, 333, 356, 393];

fn is_exported_profession(skill_id: u32) -> bool {
    EXPORTED_PROFESSION_IDS.contains(&skill_id)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum SlotGroup {
    Head, Neck, Shoulder, Shirt, Chest, Waist, Legs, Feet, Wrist, Hands,
    Finger, Trinket, Back, MainHand, OffHand, Ranged, Tabard,
}

const ALL_SLOTS: [SlotGroup; 17] = [
    SlotGroup::Head, SlotGroup::Neck, SlotGroup::Shoulder, SlotGroup::Shirt,
    SlotGroup::Chest, SlotGroup::Waist, SlotGroup::Legs, SlotGroup::Feet,
    SlotGroup::Wrist, SlotGroup::Hands, SlotGroup::Finger, SlotGroup::Trinket,
    SlotGroup::Back, SlotGroup::MainHand, SlotGroup::OffHand, SlotGroup::Ranged,
    SlotGroup::Tabard,
];

const COMBAT_SLOTS: [SlotGroup; 15] = [
    SlotGroup::Head, SlotGroup::Neck, SlotGroup::Shoulder,
    SlotGroup::Chest, SlotGroup::Waist, SlotGroup::Legs, SlotGroup::Feet,
    SlotGroup::Wrist, SlotGroup::Hands, SlotGroup::Finger, SlotGroup::Trinket,
    SlotGroup::Back, SlotGroup::MainHand, SlotGroup::OffHand, SlotGroup::Ranged,
];

impl SlotGroup {
    fn key(self) -> &'static str {
        match self {
            Self::Head => "head",
            Self::Neck => "neck",
            Self::Shoulder => "shoulder",
            Self::Shirt => "shirt",
            Self::Chest => "chest",
            Self::Waist => "waist",
            Self::Legs => "legs",
            Self::Feet => "feet",
            Self::Wrist => "wrist",
            Self::Hands => "hands",
            Self::Finger => "finger",
            Self::Trinket => "trinket",
            Self::Back => "back",
            Self::MainHand => "main_hand",
            Self::OffHand => "off_hand",
            Self::Ranged => "ranged",
            Self::Tabard => "tabard",
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::Head => "Head",
            Self::Neck => "Neck",
            Self::Shoulder => "Shoulder",
            Self::Shirt => "Shirt",
            Self::Chest => "Chest",
            Self::Waist => "Waist",
            Self::Legs => "Legs",
            Self::Feet => "Feet",
            Self::Wrist => "Wrist",
            Self::Hands => "Hands",
            Self::Finger => "Finger",
            Self::Trinket => "Trinket",
            Self::Back => "Back",
            Self::MainHand => "Main Hand",
            Self::OffHand => "Off Hand",
            Self::Ranged => "Ranged / Relic",
            Self::Tabard => "Tabard",
        }
    }

    fn equip_slots(self) -> &'static [u8] {
        match self {
            Self::Head => &[1],
            Self::Neck => &[2],
            Self::Shoulder => &[3],
            Self::Shirt => &[4],
            Self::Chest => &[5],
            Self::Waist => &[6],
            Self::Legs => &[7],
            Self::Feet => &[8],
            Self::Wrist => &[9],
            Self::Hands => &[10],
            Self::Finger => &[11, 12],
            Self::Trinket => &[13, 14],
            Self::Back => &[15],
            Self::MainHand => &[16],
            Self::OffHand => &[17],
            Self::Ranged => &[18],
            Self::Tabard => &[19],
        }
    }

    /// True if `armor_type` filter applies to this slot group.
    fn is_armor_material_slot(self) -> bool {
        matches!(
            self,
            Self::Head | Self::Shoulder | Self::Chest | Self::Waist | Self::Legs | Self::Feet | Self::Wrist | Self::Hands
        )
    }

    fn parse(text: &str) -> Option<Self> {
        ALL_SLOTS.into_iter().find(|s| s.key().eq_ignore_ascii_case(text.trim()))
    }
}

/// Map `Enum.InventoryType` (ItemConstantsDocumentation.lua) to `(slot_group, needs_dual_wield_verification)`.
fn inventory_slots(inv: i64, dual_wield: Option<bool>) -> &'static [(SlotGroup, bool)] {
    match inv {
        1 => &[(SlotGroup::Head, false)],
        2 => &[(SlotGroup::Neck, false)],
        3 => &[(SlotGroup::Shoulder, false)],
        4 => &[(SlotGroup::Shirt, false)],
        5 | 20 => &[(SlotGroup::Chest, false)], // Chest, Robe
        6 => &[(SlotGroup::Waist, false)],
        7 => &[(SlotGroup::Legs, false)],
        8 => &[(SlotGroup::Feet, false)],
        9 => &[(SlotGroup::Wrist, false)],
        10 => &[(SlotGroup::Hands, false)],
        11 => &[(SlotGroup::Finger, false)],
        12 => &[(SlotGroup::Trinket, false)],
        13 => match dual_wield {
            Some(true) => &[(SlotGroup::MainHand, false), (SlotGroup::OffHand, false)],
            Some(false) => &[(SlotGroup::MainHand, false)],
            None => &[(SlotGroup::MainHand, false), (SlotGroup::OffHand, true)],
        },
        17 | 21 => &[(SlotGroup::MainHand, false)],
        14 | 23 => &[(SlotGroup::OffHand, false)], // Shield, Held In Off-Hand
        22 => match dual_wield {
            Some(true) => &[(SlotGroup::OffHand, false)],
            Some(false) => &[],
            None => &[(SlotGroup::OffHand, true)],
        },
        16 => &[(SlotGroup::Back, false)],
        15 | 25 | 26 | 28 => &[(SlotGroup::Ranged, false)], // Ranged, Thrown, RangedRight, Relic
        19 => &[(SlotGroup::Tabard, false)],
        _ => &[],
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum ArmorFilter {
    All,
    Cloth,
    Leather,
    Mail,
    Plate,
    Shield,
}

impl ArmorFilter {
    fn parse(text: &str) -> Option<Self> {
        match text.trim().to_ascii_lowercase().as_str() {
            "all" => Some(Self::All),
            "cloth" => Some(Self::Cloth),
            "leather" => Some(Self::Leather),
            "mail" => Some(Self::Mail),
            "plate" => Some(Self::Plate),
            "shield" => Some(Self::Shield),
            _ => None,
        }
    }

    fn subclass_id(self) -> Option<i64> {
        match self {
            Self::All => None,
            Self::Cloth => Some(1),
            Self::Leather => Some(2),
            Self::Mail => Some(3),
            Self::Plate => Some(4),
            Self::Shield => Some(6),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum SortBy {
    Ilvl,
    Price,
}

#[derive(Debug)]
struct Query {
    house: Option<&'static str>,
    slots: Vec<SlotGroup>,
    armor_type: ArmorFilter,
    min_quality: Option<u8>,
    min_ilvl: Option<u32>,
    max_buyout: Option<u64>,
    limit: usize,
    offset: usize,
    sort: SortBy,
    conversation: Option<String>,
}

pub(super) fn definition() -> (&'static str, Value) {
    let slot_names: Vec<_> = ALL_SLOTS.iter().map(|s| s.key()).collect();
    (
        "List auction house gear usable in the character's equipped slots from the newest Market scan, beside each slot's equipped item and stats. Facts only (no score or upgrade verdict).",
        json!({
            "type": "object",
            "additionalProperties": false,
            "properties": {
                "house": { "type": "string", "description": super::HOUSE },
                "slots": {
                    "type": "array",
                    "minItems": 1,
                    "items": { "type": "string", "enum": slot_names }
                },
                "armor_type": {
                    "type": "string",
                    "enum": ["all", "cloth", "leather", "mail", "plate", "shield"],
                    "default": "all"
                },
                "min_quality": {
                    "type": "integer",
                    "minimum": 0,
                    "maximum": 6,
                    "description": "Minimum Enum.ItemQuality (0 Poor, 1 Common, 2 Uncommon, 3 Rare, 4 Epic, 5 Legendary)"
                },
                "min_ilvl": { "type": "integer", "minimum": 1 },
                "max_buyout": { "type": "integer", "minimum": 1, "description": "Maximum lowest buyout in copper" },
                "limit": { "type": "integer", "minimum": 1, "maximum": MAX_LIMIT, "default": DEFAULT_LIMIT },
                "offset": { "type": "integer", "minimum": 0, "default": 0, "description": "0-based starting offset into each slot's sorted results for paging" },
                "sort": { "type": "string", "enum": ["ilvl", "price"], "default": "ilvl" },
                "conversation": { "type": "string", "minLength": 1, "description": "Conversation key whose character export to read (defaults to current conversation)" }
            }
        }),
    )
}

pub(super) fn prepare(mut args: Map<String, Value>) -> io::Result<Call> {
    let house = match args.remove("house") {
        None => None,
        Some(Value::String(s)) => Some(super::house(s.trim()).ok_or_else(|| io::Error::other(format!("house: expected {}", super::HOUSE)))?),
        Some(_) => return Err(io::Error::other("house: expected string")),
    };
    let slots = match args.remove("slots") {
        None => COMBAT_SLOTS.to_vec(),
        Some(Value::Array(arr)) if !arr.is_empty() => {
            let mut out = Vec::with_capacity(arr.len());
            for v in arr {
                let s = v.as_str().and_then(SlotGroup::parse)
                    .ok_or_else(|| io::Error::other(format!("slots: unknown slot {v}")))?;
                if !out.contains(&s) {
                    out.push(s);
                }
            }
            out
        }
        Some(_) => return Err(io::Error::other("slots: expected non-empty array of slot names")),
    };
    let armor_type = match args.remove("armor_type") {
        None => ArmorFilter::All,
        Some(Value::String(s)) => ArmorFilter::parse(&s)
            .ok_or_else(|| io::Error::other("armor_type: expected all, cloth, leather, mail, plate or shield"))?,
        Some(_) => return Err(io::Error::other("armor_type: expected string")),
    };
    let min_quality = match args.remove("min_quality") {
        None => None,
        Some(Value::Number(n)) => match n.as_u64() {
            Some(q) if q <= 6 => Some(q as u8),
            _ => return Err(io::Error::other("min_quality: expected integer 0..6")),
        },
        Some(_) => return Err(io::Error::other("min_quality: expected integer 0..6")),
    };
    let min_ilvl = match args.remove("min_ilvl") {
        None => None,
        Some(Value::Number(n)) => match n.as_u64() {
            Some(v) if v >= 1 && v <= u32::MAX as u64 => Some(v as u32),
            _ => return Err(io::Error::other("min_ilvl: expected positive integer")),
        },
        Some(_) => return Err(io::Error::other("min_ilvl: expected positive integer")),
    };
    let max_buyout = match args.remove("max_buyout") {
        None => None,
        Some(Value::Number(n)) => match n.as_u64() {
            Some(v) if v >= 1 => Some(v),
            _ => return Err(io::Error::other("max_buyout: expected positive integer (copper)")),
        },
        Some(_) => return Err(io::Error::other("max_buyout: expected positive integer (copper)")),
    };
    let limit = match args.remove("limit") {
        None => DEFAULT_LIMIT,
        Some(Value::Number(n)) => match n.as_u64() {
            Some(v) if (1..=MAX_LIMIT as u64).contains(&v) => v as usize,
            _ => return Err(io::Error::other(format!("limit: expected integer 1..{MAX_LIMIT}"))),
        },
        Some(_) => return Err(io::Error::other(format!("limit: expected integer 1..{MAX_LIMIT}"))),
    };
    let offset = match args.remove("offset") {
        None => 0,
        Some(Value::Number(n)) => match n.as_u64().and_then(|v| usize::try_from(v).ok()) {
            Some(v) => v,
            None => return Err(io::Error::other("offset: expected non-negative integer")),
        },
        Some(_) => return Err(io::Error::other("offset: expected non-negative integer")),
    };
    let sort = match args.remove("sort") {
        None => SortBy::Ilvl,
        Some(Value::String(s)) if s == "ilvl" => SortBy::Ilvl,
        Some(Value::String(s)) if s == "price" => SortBy::Price,
        Some(_) => return Err(io::Error::other("sort: expected ilvl or price")),
    };
    let conversation = match args.remove("conversation") {
        None => None,
        Some(Value::String(s)) if !s.trim().is_empty() => {
            let key = crate::typed::conversation(s.trim())
                .ok_or_else(|| io::Error::other(format!("conversation: unknown conversation {:?}", s.trim())))?;
            Some(key.to_owned())
        }
        Some(_) => return Err(io::Error::other("conversation: expected non-empty string")),
    };
    if let Some(key) = args.keys().next() {
        return Err(io::Error::other(format!("Unknown field {key}")));
    }
    let query = Query { house, slots, armor_type, min_quality, min_ilvl, max_buyout, limit, offset, sort, conversation };
    Ok(Box::new(move || execute(&query)))
}

// --- Character export reader -----------------------------------------------------------------

#[derive(Clone, Debug, PartialEq, Eq)]
struct EquippedItem {
    slot: u8,
    slot_name: String,
    item_id: u32,
    name: String,
    ilvl: Option<u32>,
    two_hand: bool,
    link: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum SkillsState {
    Complete(BTreeMap<u32, u32>),
    Unknown { known: BTreeMap<u32, u32>, reason: String },
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct CharacterExport {
    source_file: String,
    read_at: Option<String>,
    name: String,
    level: u32,
    class_name: String,
    class_id: u32,
    class_bit: i64,
    faction: Option<&'static str>,
    dual_wield: Option<bool>,
    equipped: BTreeMap<u8, EquippedItem>,
    skills: SkillsState,
    skills_display: Vec<(String, u32)>,
}

/// Extract a trailing `(<id>)` numeric identifier from a display label, e.g. `Druid (11)` -> `("Druid", Some(11))`.
fn split_trailing_id(raw: &str) -> (&str, Option<u32>) {
    let trimmed = raw.trim();
    if let Some(rest) = trimmed.strip_suffix(')')
        && let Some((label, id_str)) = rest.rsplit_once(" (")
        && let Ok(id) = id_str.parse::<u32>()
    {
        return (label.trim(), Some(id));
    }
    (trimmed, None)
}

fn parse_character_export(text: &str, source_file: String) -> io::Result<CharacterExport> {
    let mut name = None;
    let mut level = None;
    let mut class_raw: Option<String> = None;
    let mut faction = None;
    let mut dual_wield: Option<bool> = None;
    let mut read_at = None;
    let mut equipped = BTreeMap::new();
    let mut skills_map = BTreeMap::new();
    let mut skills_display = Vec::new();
    let mut saw_skills_section = false;
    let mut skills_unknown_reason: Option<String> = None;

    for (sec, lines) in context::sections(text, &["character", "equipped", "skills"]) {
        match sec {
            "character" => {
                for line in lines {
                    if let Some(rest) = line.strip_prefix("-- read ") {
                        read_at = Some(rest.split(';').next().unwrap_or(rest).trim().to_owned());
                        continue;
                    }
                    if line.starts_with("--") { continue }
                    if let Some((k, v)) = line.split_once(':') {
                        let v = v.trim();
                        match k.trim() {
                            "name" => name = Some(v.to_owned()),
                            "level" => level = v.parse::<u32>().ok(),
                            "class" => class_raw = Some(v.to_owned()),
                            "faction" => faction = super::house(v),
                            "dual wield" => {
                                dual_wield = match v {
                                    "yes" => Some(true),
                                    "no" => Some(false),
                                    _ => None,
                                };
                            }
                            _ => {}
                        }
                    }
                }
            }
            "equipped" => {
                for line in lines {
                    if line.starts_with("--") { continue }
                    if let Some(item) = parse_equipped_line(line) {
                        equipped.insert(item.slot, item);
                    }
                }
            }
            "skills" => {
                saw_skills_section = true;
                for line in lines {
                    let trimmed = line.trim();
                    if let Some(comment) = trimmed.strip_prefix("--") {
                        let c = comment.trim();
                        if c.starts_with("none read")
                            || c.starts_with("incomplete")
                            || c.starts_with("FAILED")
                        {
                            skills_unknown_reason = Some(c.to_owned());
                        }
                        continue;
                    }
                    if trimmed.is_empty() {
                        continue;
                    }
                    let parsed_skill = trimmed.rsplit_once(' ').and_then(|(skill_label, ratio)| {
                        let (rank_s, max_s) = ratio.split_once('/')?;
                        let rank = rank_s.parse::<u32>().ok()?;
                        let _max = max_s.parse::<u32>().ok()?;
                        Some((skill_label, rank))
                    });
                    if let Some((skill_label, rank)) = parsed_skill {
                        let (display_name, id) = split_trailing_id(skill_label);
                        if let Some(id) = id {
                            skills_map.insert(id, rank);
                        } else if skills_unknown_reason.is_none() {
                            skills_unknown_reason = Some("missing numeric skill line IDs (/reload to refresh)".into());
                        }
                        skills_display.push((display_name.to_owned(), rank));
                    } else {
                        if let Some((skill_label, _)) = trimmed.rsplit_once(' ')
                            && let (_, Some(id)) = split_trailing_id(skill_label)
                        {
                            skills_map.remove(&id);
                        }
                        if skills_unknown_reason.is_none() {
                            skills_unknown_reason = Some(format!("unreadable skill rank: {trimmed}"));
                        }
                    }
                }
            }
            _ => {}
        }
    }

    let name = name.ok_or_else(|| io::Error::other(format!("{source_file}: missing character name")))?;
    let level = level.ok_or_else(|| io::Error::other(format!("{source_file}: missing character level")))?;
    let class_raw = class_raw.ok_or_else(|| io::Error::other(format!("{source_file}: missing character class")))?;
    let (class_label, class_id_opt) = split_trailing_id(&class_raw);
    let class_id = class_id_opt.ok_or_else(|| {
        io::Error::other(format!(
            "{source_file}: class {class_raw:?} lacks stable numeric ChrClasses ID (/reload in game to refresh export)"
        ))
    })?;
    let class_bit = class_id_to_bit(class_id)
        .ok_or_else(|| io::Error::other(format!("{source_file}: unsupported ChrClasses ID {class_id}")))?;
    let skills = if !saw_skills_section {
        SkillsState::Unknown { known: skills_map, reason: "skills section absent".into() }
    } else if let Some(reason) = skills_unknown_reason {
        SkillsState::Unknown { known: skills_map, reason }
    } else {
        SkillsState::Complete(skills_map)
    };

    Ok(CharacterExport {
        source_file,
        read_at,
        name,
        level,
        class_name: class_label.to_owned(),
        class_id,
        class_bit,
        faction,
        dual_wield,
        equipped,
        skills,
        skills_display,
    })
}

/// Parse one line of `== equipped ==` (`Export.lua`), e.g.:
/// `16 main hand: Test Greataxe (90016) ilvl 58, TWO-HAND, link item:90016:1234:::::::58::::::, durability 80/100`
fn parse_equipped_line(line: &str) -> Option<EquippedItem> {
    let trimmed = line.trim();
    let (prefix, rest) = trimmed.split_once(':')?;
    let (slot_str, slot_name) = prefix.trim().split_once(' ')?;
    let slot: u8 = slot_str.parse().ok()?;
    let rest = rest.trim();
    if rest == "empty" {
        return None;
    }
    let marker = ") ilvl ";
    let ilvl_pos = rest.rfind(marker)?;
    let before_marker = &rest[..ilvl_pos];
    let open_paren = before_marker.rfind(" (")?;
    let name = before_marker[..open_paren].trim().to_owned();
    let item_id: u32 = before_marker[open_paren + 2..].parse().ok()?;
    let tail = &rest[ilvl_pos + marker.len()..];
    let mut parts = tail.split(", ");
    let ilvl = parts.next().and_then(|s| s.trim().parse::<u32>().ok());
    let mut two_hand = false;
    let mut link = None;
    for part in parts {
        let part = part.trim();
        if part == "TWO-HAND" {
            two_hand = true;
        } else if let Some(raw_link) = part.strip_prefix("link ") {
            link = Some(raw_link.trim().to_owned());
        }
    }
    Some(EquippedItem { slot, slot_name: slot_name.trim().to_owned(), item_id, name, ilvl, two_hand, link })
}

fn character_file(base: &Path, explicit: Option<&str>) -> io::Result<PathBuf> {
    if let Some(slot) = explicit {
        let path = base.join(if slot.is_empty() { "character.txt".into() } else { format!("character-{slot}.txt") });
        if path.is_file() {
            return Ok(path);
        }
        return Err(io::Error::new(
            io::ErrorKind::NotFound,
            format!("character export not found: {}", path.display()),
        ));
    }
    if let Ok(slot) = std::env::var(settings::AGENT_SLOT) {
        let candidate = base.join(if slot.is_empty() { "character.txt".into() } else { format!("character-{slot}.txt") });
        if candidate.is_file() {
            return Ok(candidate);
        }
    }
    let fallback = base.join("character.txt");
    if fallback.is_file() {
        return Ok(fallback);
    }
    Err(io::Error::new(
        io::ErrorKind::NotFound,
        format!("no character export found in {} (/reload in game first)", base.display()),
    ))
}

// --- Market scan reader (Blizzard API .tsv.gz + Market archived .lua) ------------------------

#[derive(Clone, Debug, Default, PartialEq, Eq)]
struct ListingSummary {
    lowest_buyout: u64,
    units: u64,
    listings: u32,
    /// Bonus-list string -> (lowest_buyout, listing_count)
    variants: BTreeMap<String, (u64, u32)>,
}

impl ListingSummary {
    fn record(&mut self, each: u64, units: u64, bonus: &str) {
        if each == 0 || units == 0 {
            return;
        }
        if self.listings == 0 || each < self.lowest_buyout {
            self.lowest_buyout = each;
        }
        self.units = self.units.saturating_add(units);
        self.listings = self.listings.saturating_add(1);
        if !bonus.is_empty() {
            let entry = self.variants.entry(bonus.to_owned()).or_insert((each, 0));
            if each < entry.0 {
                entry.0 = each;
            }
            entry.1 = entry.1.saturating_add(1);
        }
    }
}

#[derive(Debug)]
struct MarketScan {
    id: String,
    house: String,
    taken: u64,
    items: BTreeMap<u32, ListingSummary>,
}

fn ruleset_house_id(base: &Path, house: &str) -> Option<u32> {
    let text = fs::read_to_string(base.join("blizzard.toml")).ok()?;
    let cfg = Settings::parse(&text).ok()?;
    let ruleset: u32 = cfg.get("ruleset")?.parse().ok()?;
    let idx = match house {
        "Alliance" => 0,
        "Horde" => 1,
        "Neutral" => 2,
        _ => return None,
    };
    RULESET_HOUSES.iter().find(|(r, _)| *r == ruleset).map(|(_, ids)| ids[idx])
}

fn latest_api_snap(base: &Path, house: &str, as_of: Option<u64>) -> io::Result<Option<(u64, u32, PathBuf)>> {
    let Some(house_id) = ruleset_house_id(base, house) else {
        return Ok(None);
    };
    let dir = base.join("api").join("snap").join(house_id.to_string());
    let entries = match fs::read_dir(&dir) {
        Ok(e) => e,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
    };
    let mut best: Option<(u64, PathBuf)> = None;
    for entry in entries {
        let path = entry?.path();
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else { continue };
        let Some(stem) = name.strip_suffix(".tsv.gz") else { continue };
        let Ok(ts) = stem.parse::<u64>() else { continue };
        if as_of.is_some_and(|cap| ts > cap) { continue }
        if best.as_ref().is_none_or(|(prev, _)| ts > *prev) {
            best = Some((ts, path));
        }
    }
    Ok(best.map(|(ts, path)| (ts, house_id, path)))
}

fn read_api_snap(house: &str, house_id: u32, taken: u64, path: &Path) -> io::Result<MarketScan> {
    let file = fs::File::open(path)?;
    let mut reader = io::BufReader::new(GzDecoder::new(file));
    let mut line = String::new();
    // Line 1: `before\t<ts>`
    if reader.read_line(&mut line)? == 0 {
        return Err(io::Error::new(io::ErrorKind::InvalidData, format!("empty snapshot {}", path.display())));
    }
    if !line.starts_with("before\t") {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("invalid snapshot header in {}", path.display()),
        ));
    }
    let mut items: BTreeMap<u32, ListingSummary> = BTreeMap::new();
    let mut seen_auctions: BTreeSet<u64> = BTreeSet::new();
    let mut line_no = 1usize;
    loop {
        line.clear();
        if reader.read_line(&mut line)? == 0 {
            break;
        }
        line_no += 1;
        let trimmed = line.trim_end_matches(['\r', '\n']);
        if trimmed.is_empty() { continue }
        let mut cols = trimmed.split('\t');
        let (Some(auction_id_str), Some(item_str), Some(bonuses), Some(units_str), Some(each_str)) =
            (cols.next(), cols.next(), cols.next(), cols.next(), cols.next())
        else {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("malformed snapshot row at {}:{}", path.display(), line_no),
            ));
        };
        let auction_id = auction_id_str.parse::<u64>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("bad auction ID at {}:{}", path.display(), line_no))
        })?;
        if !seen_auctions.insert(auction_id) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("duplicate auction ID {auction_id} at {}:{}", path.display(), line_no),
            ));
        }
        let item_id = item_str.parse::<u32>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("bad item ID at {}:{}", path.display(), line_no))
        })?;
        let units = units_str.parse::<u64>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("bad units at {}:{}", path.display(), line_no))
        })?;
        let each = each_str.parse::<u64>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("bad buyout at {}:{}", path.display(), line_no))
        })?;
        if each > 0 && units > 0 {
            items.entry(item_id).or_default().record(each, units, bonuses);
        }
    }
    Ok(MarketScan {
        id: format!("api:{house_id}@{taken}"),
        house: house.to_owned(),
        taken,
        items,
    })
}

#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum CanonicalLua {
    Nil,
    Bool(bool),
    Number(u64),
    Text(String),
    Bytes(Vec<u8>),
    Table(BTreeMap<CanonicalLua, CanonicalLua>),
}

impl CanonicalLua {
    fn from_lua(v: &Lua) -> Self {
        match v {
            Lua::Nil => Self::Nil,
            Lua::Bool(b) => Self::Bool(*b),
            Lua::Number(n) => {
                let norm = if *n == 0.0 { 0.0 } else { *n };
                Self::Number(norm.to_bits())
            }
            Lua::Text(s) => Self::Text(s.clone()),
            Lua::Bytes(b) => Self::Bytes(b.clone()),
            Lua::Table(entries) => {
                let mut map = BTreeMap::new();
                let mut idx = 1u64;
                for (k, val) in entries {
                    let key = match k {
                        Some(k) => Self::from_lua(k),
                        None => {
                            let k = Self::Number((idx as f64).to_bits());
                            idx += 1;
                            k
                        }
                    };
                    map.insert(key, Self::from_lua(val));
                }
                Self::Table(map)
            }
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct LuaScanObservation {
    unlinked: usize,
    /// Scan-wide band duration table (`scan["bands"]`), canonically normalized for equality.
    bands: Option<CanonicalLua>,
    /// Per-item decoded listings: `(count, total_buyout, band, bonus)`.
    rows: BTreeMap<u32, Vec<(u64, u64, String, String)>>,
}

struct SeenLuaScan {
    taken: u64,
    house: String,
    raw: String,
    decoded: Option<LuaScanObservation>,
}

fn latest_lua_scan_source(base: &Path, house: &str, as_of: Option<u64>) -> io::Result<Option<(u64, String, String)>> {
    let dir = base.join("market");
    let entries = match fs::read_dir(&dir) {
        Ok(e) => e,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
    };
    let mut files: Vec<PathBuf> = Vec::new();
    for entry in entries {
        let path = entry?.path();
        if path.extension().is_some_and(|ext| ext == "lua")
            && path.file_stem().and_then(|s| s.to_str()?.parse::<u64>().ok()).is_some()
        {
            files.push(path);
        }
    }
    files.sort();
    let mut best: Option<(u64, String, String)> = None;
    let mut seen_ids: BTreeMap<String, SeenLuaScan> = BTreeMap::new();
    for path in files {
        let text = savedvars::read(&path)?;
        savedvars::assignments(&text, |name, db| {
            if name != "WowCompanionMarketDB" {
                return savedvars::skip_value(db);
            }
            savedvars::table(db, &mut |key, value| {
                if key != Some(Lua::Text("scans".into())) {
                    return savedvars::skip_value(value);
                }
                savedvars::table(value, &mut |_, scan_src| {
                    let mut id = String::new();
                    let mut scan_house = String::new();
                    let mut taken = 0u64;
                    let after = savedvars::table(scan_src, &mut |k, v| match k {
                        Some(Lua::Text(ref field)) if field == "id" => {
                            let (val, rest) = Lua::parse(v)?;
                            id = val.text();
                            Ok(rest)
                        }
                        Some(Lua::Text(ref field)) if field == "house" => {
                            let (val, rest) = Lua::parse(v)?;
                            scan_house = val.text().trim().to_owned();
                            Ok(rest)
                        }
                        Some(Lua::Text(ref field)) if field == "taken" => {
                            let (val, rest) = Lua::parse(v)?;
                            taken = val.number().unwrap_or(0.0) as u64;
                            Ok(rest)
                        }
                        _ => savedvars::skip_value(v),
                    })?;
                    let raw_scan = &scan_src[..scan_src.len() - after.len()];
                    if scan_house.is_empty() && !id.is_empty() {
                        scan_house = id.split('@').next().unwrap_or("").split_whitespace().last().unwrap_or("").to_owned();
                    }
                    if !id.is_empty() && as_of.is_none_or(|cap| taken <= cap) {
                        if let Some(prev) = seen_ids.get_mut(&id) {
                            if prev.taken != taken || !prev.house.eq_ignore_ascii_case(&scan_house) {
                                return Err(format!("conflicting market scan {id}"));
                            }
                            if prev.raw != raw_scan {
                                if prev.decoded.is_none() {
                                    prev.decoded = Some(
                                        decode_lua_scan_source(&prev.raw, &id).map_err(|e| e.to_string())?,
                                    );
                                }
                                let current =
                                    decode_lua_scan_source(raw_scan, &id).map_err(|e| e.to_string())?;
                                if prev.decoded.as_ref() != Some(&current) {
                                    return Err(format!("conflicting market scan {id}"));
                                }
                            }
                        } else {
                            seen_ids.insert(
                                id.clone(),
                                SeenLuaScan {
                                    taken,
                                    house: scan_house.clone(),
                                    raw: raw_scan.to_owned(),
                                    decoded: None,
                                },
                            );
                        }
                    }
                    if scan_house.eq_ignore_ascii_case(house)
                        && taken > 0
                        && as_of.is_none_or(|cap| taken <= cap)
                        && best.as_ref().is_none_or(|(prev, _, _)| taken > *prev)
                    {
                        best = Some((taken, id, raw_scan.to_owned()));
                    }
                    Ok(after)
                })
            })
        })
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("{}: {e}", path.display())))?;
    }
    Ok(best)
}

fn decode_base64(input: &str) -> io::Result<Vec<u8>> {
    let val = |b: u8| -> Option<u8> {
        match b {
            b'A'..=b'Z' => Some(b - b'A'),
            b'a'..=b'z' => Some(b - b'a' + 26),
            b'0'..=b'9' => Some(b - b'0' + 52),
            b'+' => Some(62),
            b'/' => Some(63),
            _ => None,
        }
    };
    let bytes: Vec<u8> = input.bytes().filter(|b| !b.is_ascii_whitespace()).collect();
    if bytes.len() % 4 != 0 {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid base64 length"));
    }
    let mut out = Vec::with_capacity(bytes.len() * 3 / 4);
    for chunk in bytes.chunks_exact(4) {
        let a = val(chunk[0]).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "bad base64 char"))?;
        let b = val(chunk[1]).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "bad base64 char"))?;
        out.push((a << 2) | (b >> 4));
        if chunk[2] != b'=' {
            let c = val(chunk[2]).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "bad base64 char"))?;
            out.push((b << 4) | (c >> 2));
            if chunk[3] != b'=' {
                let d = val(chunk[3]).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "bad base64 char"))?;
                out.push((c << 6) | d);
            }
        }
    }
    Ok(out)
}

fn decode_market_page(encoded: &str) -> io::Result<String> {
    let compressed = decode_base64(encoded)?;
    let mut decoder = ZlibDecoder::new(&compressed[..]);
    let mut out = String::new();
    decoder.read_to_string(&mut out)?;
    Ok(out)
}

fn parse_lua_item_rows(item_id: u32, raw: &str) -> io::Result<Vec<(u64, u64, String, String)>> {
    if raw.is_empty() {
        return Err(io::Error::new(io::ErrorKind::InvalidData, format!("empty market listing row for item {item_id}")));
    }
    let mut out = Vec::new();
    for listing in raw.split(';') {
        let mut fields = listing.split(',');
        let (Some(count_str), Some(buyout_str)) = (fields.next(), fields.next()) else {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("malformed market listing for item {item_id}: {listing:?}"),
            ));
        };
        let band = fields.next().unwrap_or("").to_owned();
        let bonus = fields.next().unwrap_or("").to_owned();
        let count = count_str.parse::<u64>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("invalid listing count for item {item_id}: {count_str:?}"))
        })?;
        let total_buyout = buyout_str.parse::<u64>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("invalid listing buyout for item {item_id}: {buyout_str:?}"))
        })?;
        out.push((count, total_buyout, band, bonus));
    }
    Ok(out)
}

fn decode_lua_scan_value(scan: &Lua, target_id: &str) -> io::Result<LuaScanObservation> {
    let items_tbl = scan.get("items")
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "missing items table"))?;
    let has_unlinked = scan.get("unlinked").is_some();
    let has_pages = items_tbl.get("pages").is_some() || items_tbl.get("directory").is_some();
    let mut rows_by_item: BTreeMap<u32, Vec<(u64, u64, String, String)>> = BTreeMap::new();
    let mut seen_ids = BTreeSet::new();
    let mut total_listings = 0usize;
    let mut unlinked = 0usize;

    let mut ingest = |id: u32, raw: &str| -> io::Result<()> {
        if id == 0 && has_unlinked {
            unlinked += raw.split(';').count();
            return Ok(());
        }
        if id == 0 {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid market item ID 0"));
        }
        if !seen_ids.insert(id) {
            return Err(io::Error::new(io::ErrorKind::InvalidData, format!("duplicate market item ID {id}")));
        }
        let parsed = parse_lua_item_rows(id, raw)?;
        total_listings += parsed.len();
        rows_by_item.insert(id, parsed);
        Ok(())
    };

    if has_pages {
        let (Some(pages), Some(directory)) = (items_tbl.get("pages"), items_tbl.get("directory")) else {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "paged market scan missing pages or directory"));
        };
        let page_entries = pages.entries();
        let dir_entries = directory.entries();
        if page_entries.len() != dir_entries.len() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("mismatched market page/directory count ({} vs {})", page_entries.len(), dir_entries.len()),
            ));
        }
        for ((_, page_val), (_, dir_val)) in page_entries.iter().zip(dir_entries.iter()) {
            let page_text = decode_market_page(&page_val.text())?;
            let dir_text = decode_market_page(&dir_val.text())?;
            let rows: Vec<&str> = page_text.lines().collect();
            let keys: Vec<&str> = if dir_text.is_empty() { Vec::new() } else { dir_text.split(',').collect() };
            if rows.len() != keys.len() {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    format!("mismatched market page row/directory length ({} vs {})", rows.len(), keys.len()),
                ));
            }
            for (row, key) in rows.into_iter().zip(keys.into_iter()) {
                let Some((name, raw)) = row.split_once('\t') else {
                    return Err(io::Error::new(io::ErrorKind::InvalidData, "malformed market page row (missing tab)"));
                };
                if name != key {
                    return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid market page directory"));
                }
                let id = name.parse::<u32>().map_err(|_| {
                    io::Error::new(io::ErrorKind::InvalidData, format!("invalid market item ID {name:?}"))
                })?;
                ingest(id, raw)?;
            }
        }
    } else {
        for (k, v) in items_tbl.entries() {
            let id = match k {
                Some(Lua::Number(n)) if *n >= 0.0 && n.fract() == 0.0 => *n as u32,
                Some(Lua::Text(s)) => s.parse::<u32>().map_err(|_| {
                    io::Error::new(io::ErrorKind::InvalidData, format!("invalid market item ID {s:?}"))
                })?,
                _ => return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid market item key")),
            };
            ingest(id, &v.text())?;
        }
    }
    if has_pages || scan.get("n").is_some() {
        let expected = scan.get("n").and_then(Lua::number).ok_or_else(|| {
            io::Error::new(io::ErrorKind::InvalidData, format!("incomplete market scan {target_id}: missing listing count n"))
        })?;
        if expected.fract() != 0.0 || expected < 0.0 || (total_listings + unlinked) != expected as usize {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!(
                    "incomplete market scan {target_id}: decoded {} listings + {} unlinked, expected {expected}",
                    total_listings, unlinked
                ),
            ));
        }
    }
    let bands = scan.get("bands").map(CanonicalLua::from_lua);
    Ok(LuaScanObservation { unlinked, bands, rows: rows_by_item })
}

fn decode_lua_scan_source(raw_scan: &str, target_id: &str) -> io::Result<LuaScanObservation> {
    let (val, _) = Lua::parse(raw_scan)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("invalid market scan {target_id}: {e}")))?;
    decode_lua_scan_value(&val, target_id)
}

fn market_scan_from_lua(house: &str, target_id: &str, taken: u64, raw_scan: &str) -> io::Result<MarketScan> {
    let obs = decode_lua_scan_source(raw_scan, target_id)?;
    let mut items: BTreeMap<u32, ListingSummary> = BTreeMap::new();
    for (item_id, listings) in obs.rows {
        for (count, total_buyout, _, bonus) in listings {
            if count > 0 && total_buyout > 0 {
                // In Market's game scan rows, `buyout` is the whole listing's total (`agent/money.md`).
                let each = total_buyout / count;
                if each > 0 {
                    items.entry(item_id).or_default().record(each, count, &bonus);
                }
            }
        }
    }
    Ok(MarketScan {
        id: target_id.to_owned(),
        house: house.to_owned(),
        taken,
        items,
    })
}

fn load_newest_scan(base: &Path, house: &str, as_of: Option<u64>) -> io::Result<MarketScan> {
    let api = latest_api_snap(base, house, as_of)?;
    let lua = latest_lua_scan_source(base, house, as_of)?;
    match (api, lua) {
        (Some((api_ts, house_id, api_path)), Some((lua_ts, lua_id, lua_raw))) => {
            if api_ts >= lua_ts {
                read_api_snap(house, house_id, api_ts, &api_path)
            } else {
                market_scan_from_lua(house, &lua_id, lua_ts, &lua_raw)
            }
        }
        (Some((api_ts, house_id, api_path)), None) => read_api_snap(house, house_id, api_ts, &api_path),
        (None, Some((lua_ts, lua_id, lua_raw))) => market_scan_from_lua(house, &lua_id, lua_ts, &lua_raw),
        (None, None) => Err(io::Error::new(
            io::ErrorKind::NotFound,
            format!("no Market scans or Blizzard API snapshots found for {house} in {}", base.display()),
        )),
    }
}

// --- Item facts (direct in-process Rust reader: crate::items) --------------------------------

fn load_item_facts(scan_ids: &[u32], equipped_ids: &[u32]) -> io::Result<ItemCatalog> {
    items::load_gear_facts(scan_ids, equipped_ids)
}

// --- Usability filter (pure, DB2-sourced; separates verified eligibility from unverified candidates) --

#[derive(Clone, Debug, PartialEq, Eq)]
enum Eligibility {
    Verified,
    Unverified(Vec<String>),
    Ineligible,
}

/// Classify `item` for `character` (and whether the target slot requires dual-wield verification).
fn classify_ah_gear(item: &ItemFact, character: &CharacterExport, needs_dw_verify: bool) -> Eligibility {
    let (Some(cls), Some(sub), Some(inv)) = (item.cls, item.sub, item.inventory) else {
        return Eligibility::Ineligible;
    };
    if inv == 0 {
        return Eligibility::Ineligible;
    }
    // Binding (`Enum.ItemBind`): reject non-AH-tradable bindings:
    // 1 OnAcquire (BoP), 4 Quest, 7 ToWoWAccount, 8 ToBnetAccount.
    if matches!(item.bonding, Some(1 | 4 | 7 | 8)) {
        return Eligibility::Ineligible;
    }
    // Level requirement (`ItemSparse.RequiredLevel`).
    if let Some(req) = item.required_level
        && req > character.level
    {
        return Eligibility::Ineligible;
    }
    // Class bitmask (`ItemSparse.AllowableClass`, -1 or 0 = unrestricted).
    if let Some(mask) = item.allowable_class
        && mask != -1
        && mask != 0
        && (mask & character.class_bit) == 0
    {
        return Eligibility::Ineligible;
    }
    // Armor/Weapon proficiency from `SkillLineAbility.csv` (1.60.1.71427).
    let prof_mask = match cls {
        4 => armor_subclass_mask(sub),
        2 => weapon_subclass_mask(sub),
        _ => None,
    };
    let Some(prof_mask) = prof_mask else {
        return Eligibility::Ineligible;
    };
    if prof_mask != -1 && (prof_mask & character.class_bit) == 0 {
        return Eligibility::Ineligible;
    }

    let mut unverified = Vec::new();
    if item.required_level.is_none() {
        unverified.push("required level unknown".into());
    }
    if item.bonding.is_none() {
        unverified.push("bonding unknown".into());
    }
    if item.allowable_class.is_none() {
        unverified.push("class restriction unknown".into());
    }
    if needs_dw_verify {
        unverified.push("dual wield unknown in export".into());
    }

    // Skill requirement (`ItemSparse.RequiredSkill` / `RequiredSkillRank`).
    // Check known facts independently of missing ones: a known disqualifying rank excludes
    // the item even in a partial export, and a missing required rank never defaults to 1.
    match item.skill {
        None => unverified.push("skill requirement unknown".into()),
        Some(0) => {}
        Some(req_skill) => {
            let char_rank = match &character.skills {
                SkillsState::Complete(map) | SkillsState::Unknown { known: map, .. } => {
                    map.get(&req_skill).copied()
                }
            };
            if char_rank.is_none()
                && is_exported_profession(req_skill)
                && matches!(&character.skills, SkillsState::Complete(_))
            {
                return Eligibility::Ineligible;
            }
            match item.skill_rank {
                Some(req_rank) => {
                    if let Some(rank) = char_rank {
                        if rank < req_rank {
                            return Eligibility::Ineligible;
                        }
                    } else if is_exported_profession(req_skill) {
                        if let SkillsState::Unknown { reason, .. } = &character.skills {
                            unverified.push(format!("req skill {req_skill} ({req_rank}; skills unknown: {reason})"));
                        }
                    } else {
                        unverified.push(format!("req skill {req_skill} ({req_rank}; not in export)"));
                    }
                }
                None => {
                    unverified.push(format!("req skill {req_skill} (required rank unknown)"));
                }
            }
        }
    }

    // Reputation requirement (`ItemSparse.MinFactionID` / `MinReputation`) is not exported.
    match item.min_faction {
        None => unverified.push("reputation requirement unknown".into()),
        Some(0) => {}
        Some(fac) => {
            let rep = item.min_reputation.map_or_else(|| "unknown".into(), |r| r.to_string());
            unverified.push(format!("req faction {fac} rep {rep} (reputation not in export)"));
        }
    }

    if unverified.is_empty() {
        Eligibility::Verified
    } else {
        Eligibility::Unverified(unverified)
    }
}

fn matches_query_filters(item: &ItemFact, listing: &ListingSummary, slot: SlotGroup, query: &Query) -> bool {
    if let Some(min_q) = query.min_quality
        && item.quality.unwrap_or(0) < min_q
    {
        return false;
    }
    if let Some(min_ilvl) = query.min_ilvl
        && item.ilvl.unwrap_or(0) < min_ilvl
    {
        return false;
    }
    if let Some(max_buyout) = query.max_buyout
        && listing.lowest_buyout > max_buyout
    {
        return false;
    }
    if let Some(wanted_sub) = query.armor_type.subclass_id() {
        let cls = item.cls.unwrap_or(0);
        let sub = item.sub.unwrap_or(-1);
        if query.armor_type == ArmorFilter::Shield {
            if slot == SlotGroup::OffHand && !(cls == 4 && sub == 6) {
                return false;
            }
        } else if slot.is_armor_material_slot() && !(cls == 4 && sub == wanted_sub) {
            return false;
        }
    }
    true
}

// --- Formatting helpers (named coins, UTC timestamps, pure facts) ----------------------------

fn format_coins(copper: u64) -> String {
    let g = copper / 10_000;
    let s = (copper / 100) % 100;
    let c = copper % 100;
    let mut out = String::new();
    if g > 0 { out.push_str(&format!("{g}g")); }
    if s > 0 { out.push_str(&format!("{s}s")); }
    if c > 0 || out.is_empty() { out.push_str(&format!("{c}c")); }
    out
}

fn format_utc(epoch: u64) -> String {
    let days = (epoch / 86_400) as i64;
    let secs = epoch % 86_400;
    let (h, m, s) = (secs / 3600, (secs % 3600) / 60, secs % 60);
    // Howard Hinnant's civil_from_days algorithm (exact Gregorian calendar).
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
    format!("{y:04}-{mo:02}-{d:02} {h:02}:{m:02}:{s:02} UTC")
}

fn format_age(now: u64, taken: u64) -> String {
    let diff = now.saturating_sub(taken);
    if diff < 60 {
        format!("{diff}s ago")
    } else if diff < 3600 {
        format!("{}m ago", diff / 60)
    } else {
        format!("{}h {}m ago", diff / 3600, (diff % 3600) / 60)
    }
}

fn quality_tag(q: Option<u8>) -> &'static str {
    match q {
        Some(0) => "Poor",
        Some(1) => "Common",
        Some(2) => "Uncommon",
        Some(3) => "Rare",
        Some(4) => "Epic",
        Some(5) => "Legendary",
        Some(6) => "Artifact",
        _ => "?",
    }
}

fn binding_tag(b: Option<i64>) -> &'static str {
    match b {
        Some(0) => "NoBind",
        Some(1) => "BoP",
        Some(2) => "BoE",
        Some(3) => "BoU",
        Some(4) => "Quest",
        Some(7) => "ToWoWAccount",
        Some(8) => "ToBnetAccount",
        Some(9) => "ToBnetAccountUntilEquipped",
        _ => "Bind?",
    }
}

fn subtype_label(item: &ItemFact) -> &'static str {
    match (item.cls, item.sub) {
        (Some(4), Some(sub)) => armor_subclass_name(sub),
        (Some(2), Some(sub)) => weapon_subclass_name(sub),
        _ => "?",
    }
}

fn format_stats_inline(item: &ItemFact) -> String {
    let mut parts = Vec::new();
    if let Some(armor) = item.armor {
        if item.bonus_armor != 0 {
            parts.push(format!("Arm {armor} ({}+{}b)", item.base_armor.unwrap_or(0), item.bonus_armor));
        } else {
            parts.push(format!("Arm {armor}"));
        }
    }
    if let Some(d) = &item.damage {
        let tag = if d.caster_flagged { " [caster]" } else { "" };
        parts.push(format!("{}-{} dmg {:.2}s ({:.1} dps){tag}", d.min, d.max, d.speed, d.dps));
    }
    if !item.stats.is_empty() {
        let s: Vec<_> = item.stats.0.iter().map(|(k, v)| if *v > 0 { format!("+{v} {k}") } else { format!("{v} {k}") }).collect();
        parts.push(s.join(", "));
    }
    if !item.resistances.is_empty() {
        let r: Vec<_> = item.resistances.0.iter().map(|(k, v)| if *v > 0 { format!("+{v} {k}") } else { format!("{v} {k}") }).collect();
        parts.push(r.join(", "));
    }
    if !item.effects.is_empty() {
        let e: Vec<_> = item
            .effects
            .iter()
            .map(|e| {
                if e.cooldown_ms > 0 {
                    let secs = e.cooldown_ms / 1000;
                    let cd = if secs >= 60 && secs % 60 == 0 {
                        format!("{}m", secs / 60)
                    } else if secs >= 60 {
                        format!("{}m{}s", secs / 60, secs % 60)
                    } else {
                        format!("{secs}s")
                    };
                    format!("{}: {} ({}, cd {cd})", e.trigger, e.spell_name, e.spell_id)
                } else {
                    format!("{}: {} ({})", e.trigger, e.spell_name, e.spell_id)
                }
            })
            .collect();
        parts.push(e.join("; "));
    }
    if let Some(set) = &item.set {
        let b: Vec<_> = set.bonuses.iter().map(|b| format!("({}) {} ({})", b.threshold, b.spell_name, b.spell_id)).collect();
        if b.is_empty() {
            parts.push(format!("Set: {} ({})", set.name, set.id));
        } else {
            parts.push(format!("Set: {} ({}) [{}]", set.name, set.id, b.join("; ")));
        }
    }
    if !item.limits.is_empty() {
        parts.push(format!("caveat: {}", item.limits.join("; ")));
    }
    if parts.is_empty() {
        "(no base stats)".into()
    } else {
        parts.join(" | ")
    }
}

fn sort_candidates<'a>(list: &mut Vec<(&'a ItemFact, &'a ListingSummary, Vec<String>)>, sort: SortBy) {
    match sort {
        SortBy::Ilvl => list.sort_by(|(a, la, _), (b, lb, _)| {
            b.ilvl.unwrap_or(0).cmp(&a.ilvl.unwrap_or(0))
                .then_with(|| b.quality.unwrap_or(0).cmp(&a.quality.unwrap_or(0)))
                .then_with(|| la.lowest_buyout.cmp(&lb.lowest_buyout))
                .then_with(|| a.id.cmp(&b.id))
        }),
        SortBy::Price => list.sort_by(|(a, la, _), (b, lb, _)| {
            la.lowest_buyout.cmp(&lb.lowest_buyout)
                .then_with(|| b.ilvl.unwrap_or(0).cmp(&a.ilvl.unwrap_or(0)))
                .then_with(|| a.id.cmp(&b.id))
        }),
    }
}

fn format_listing_line(item: &ItemFact, listing: &ListingSummary, unverified: &[String]) -> String {
    let name = item.name.as_deref().unwrap_or("?");
    let ilvl = item.ilvl.map(|n| n.to_string()).unwrap_or_else(|| "?".into());
    let req = item.required_level.map(|n| n.to_string()).unwrap_or_else(|| "?".into());
    let mut extra = String::new();
    if !unverified.is_empty() {
        extra.push_str(&format!(" | unverified: {}", unverified.join("; ")));
    }
    if !listing.variants.is_empty() {
        let mut vars: Vec<_> = listing.variants.iter().collect();
        vars.sort_by(|(ka, (pa, _)), (kb, (pb, _))| pa.cmp(pb).then_with(|| ka.cmp(kb)));
        let all_vars: Vec<_> = vars
            .iter()
            .map(|(b, (p, c))| format!("{b}@{}({c})", format_coins(*p)))
            .collect();
        extra.push_str(&format!(
            " | variants (base stats above exclude variant bonuses): {}",
            all_vars.join(", ")
        ));
    }
    format!(
        "  [{} ilvl {ilvl} req {req} {} {}] {} {name} | {} ({} up) | {}{extra}\n",
        quality_tag(item.quality),
        subtype_label(item),
        binding_tag(item.bonding),
        item.id,
        format_coins(listing.lowest_buyout),
        listing.units,
        format_stats_inline(item),
    )
}

fn format_page_summary(offset: usize, shown: usize, total: usize, label: &str) -> String {
    if total == 0 {
        format!("0 {label}")
    } else if shown == 0 {
        format!("0 of {total} {label} at offset {offset}")
    } else {
        let start = offset + 1;
        let end = offset + shown;
        let next = if end < total { format!("; next offset: {end}") } else { String::new() };
        format!("{start}-{end} of {total} {label}{next}")
    }
}

fn render_report(
    character: &CharacterExport,
    scan: &MarketScan,
    catalog: &ItemCatalog,
    query: &Query,
    now: u64,
) -> io::Result<String> {
    let two_hand_equipped = character.equipped.get(&16).is_some_and(|e| e.two_hand);

    let mut verified_by_slot: BTreeMap<SlotGroup, Vec<(&ItemFact, &ListingSummary, Vec<String>)>> = BTreeMap::new();
    let mut unverified_by_slot: BTreeMap<SlotGroup, Vec<(&ItemFact, &ListingSummary, Vec<String>)>> = BTreeMap::new();

    for (&item_id, listing) in &scan.items {
        let Some(item) = catalog.items.get(&item_id) else { continue };
        let inv = item.inventory.unwrap_or(0);
        for &(slot, needs_dw_verify) in inventory_slots(inv, character.dual_wield) {
            if !query.slots.contains(&slot) {
                continue;
            }
            if !matches_query_filters(item, listing, slot, query) {
                continue;
            }
            match classify_ah_gear(item, character, needs_dw_verify) {
                Eligibility::Verified => verified_by_slot.entry(slot).or_default().push((item, listing, Vec::new())),
                Eligibility::Unverified(reasons) => {
                    unverified_by_slot.entry(slot).or_default().push((item, listing, reasons));
                }
                Eligibility::Ineligible => {}
            }
        }
    }

    let mut out = String::new();
    let skills_str = match &character.skills {
        SkillsState::Complete(_) if character.skills_display.is_empty() => "none learned".to_owned(),
        SkillsState::Complete(_) => character
            .skills_display
            .iter()
            .map(|(n, r)| format!("{n} {r}"))
            .collect::<Vec<_>>()
            .join(", "),
        SkillsState::Unknown { reason, .. } if character.skills_display.is_empty() => {
            format!("unknown ({reason})")
        }
        SkillsState::Unknown { reason, .. } => {
            let partial = character
                .skills_display
                .iter()
                .map(|(n, r)| format!("{n} {r}"))
                .collect::<Vec<_>>()
                .join(", ");
            format!("unknown ({reason}; partial: {partial})")
        }
    };
    let dw_str = match character.dual_wield {
        Some(true) => "yes",
        Some(false) => "no",
        None => "unknown",
    };
    out.push_str(&format!(
        "Character: {} (Level {} {} [id {}], {}, dual wield: {dw_str}; export {} from {}; skills: {})\n",
        character.name,
        character.level,
        character.class_name,
        character.class_id,
        character.faction.unwrap_or("unknown"),
        character.read_at.as_deref().unwrap_or("unknown"),
        character.source_file,
        skills_str,
    ));
    out.push_str(&format!(
        "Scan: {} {} taken {} ({})\n",
        scan.house,
        scan.id,
        format_utc(scan.taken),
        format_age(now, scan.taken),
    ));
    out.push_str(&format!("Items: {}\n", catalog.source));
    out.push_str("Note: Base item definitions only (no enchants, gems, random suffixes or bonus-list variants; check live tooltips for variants, enchants and set hotfixes).\n");

    for &slot in &query.slots {
        let verified = verified_by_slot.entry(slot).or_default();
        let unverified = unverified_by_slot.entry(slot).or_default();
        sort_candidates(verified, query.sort);
        sort_candidates(unverified, query.sort);

        let v_slice: Vec<_> = verified.iter().skip(query.offset).take(query.limit).collect();
        let u_slice: Vec<_> = unverified.iter().skip(query.offset).take(query.limit).collect();
        let v_summary = format_page_summary(query.offset, v_slice.len(), verified.len(), "verified usable");
        let u_summary = if unverified.is_empty() {
            String::new()
        } else {
            format!("; {}", format_page_summary(query.offset, u_slice.len(), unverified.len(), "unverified candidates"))
        };
        out.push_str(&format!("\n=== {} ({v_summary}{u_summary}) ===\n", slot.label()));
        out.push_str("Equipped:\n");
        for &eq_slot in slot.equip_slots() {
            if let Some(eq) = character.equipped.get(&eq_slot) {
                let stats_str = catalog.items.get(&eq.item_id)
                    .map(format_stats_inline)
                    .unwrap_or_else(|| "(definition unknown)".into());
                let two_h = if eq.two_hand { ", TWO-HAND" } else { "" };
                let variant = eq.link.as_deref()
                    .map(|l| format!(" | variant link (base stats above exclude enchant/suffix): {l}"))
                    .unwrap_or_default();
                out.push_str(&format!(
                    "  slot {} ({}): [{}] {} (ilvl {}{two_h}) | {stats_str}{variant}\n",
                    eq.slot,
                    eq.slot_name,
                    eq.item_id,
                    eq.name,
                    eq.ilvl.map(|n| n.to_string()).unwrap_or_else(|| "?".into()),
                ));
            } else if eq_slot == 17 && two_hand_equipped {
                out.push_str("  slot 17 (off hand): empty (two-hand weapon equipped in slot 16)\n");
            } else {
                out.push_str(&format!("  slot {eq_slot}: empty\n"));
            }
        }
        if verified.is_empty() && unverified.is_empty() {
            out.push_str("Verified usable AH listings: none matching filters\n");
            continue;
        }
        if !v_slice.is_empty() {
            out.push_str("Verified usable AH listings:\n");
            for &(item, listing, _) in &v_slice {
                out.push_str(&format_listing_line(item, listing, &[]));
            }
        } else if verified.is_empty() {
            out.push_str("Verified usable AH listings: none matching filters\n");
        } else {
            out.push_str(&format!("Verified usable AH listings: none at offset {} (total {})\n", query.offset, verified.len()));
        }
        if !u_slice.is_empty() {
            out.push_str("Class-compatible candidates (unverified requirements):\n");
            for (item, listing, reasons) in &u_slice {
                out.push_str(&format_listing_line(item, listing, reasons));
            }
        } else if !unverified.is_empty() {
            out.push_str(&format!(
                "Class-compatible candidates (unverified requirements): none at offset {} (total {})\n",
                query.offset,
                unverified.len()
            ));
        }
    }

    if out.len() > LIMIT {
        return Err(io::Error::other(format!(
            "Result is {} bytes (limit {LIMIT}). Narrow with slots, limit, offset, min_ilvl, min_quality, armor_type or max_buyout.",
            out.len()
        )));
    }
    Ok(out.trim_end_matches('\n').to_owned())
}

fn parse_replay_cutoff(raw: Option<String>) -> io::Result<Option<u64>> {
    match raw {
        None => Ok(None),
        Some(s) if s.is_empty() => Ok(None),
        Some(s) => s.parse::<u64>().map(Some).map_err(|_| {
            io::Error::new(
                io::ErrorKind::InvalidInput,
                format!("invalid WC_MARKET_AS_OF replay cutoff: {s:?} (expected unix timestamp in seconds)"),
            )
        }),
    }
}

fn execute(query: &Query) -> io::Result<String> {
    let base = settings::made_dir()?;
    let char_path = character_file(&base, query.conversation.as_deref())?;
    let char_text = fs::read_to_string(&char_path)?;
    let source_file = char_path.file_name().unwrap_or_default().to_string_lossy().into_owned();
    let character = parse_character_export(&char_text, source_file)?;

    let house = query.house.or(character.faction).ok_or_else(|| {
        io::Error::other("house not specified and character export has no faction (pass house: Horde, Alliance or Neutral)")
    })?;
    let as_of = parse_replay_cutoff(std::env::var("WC_MARKET_AS_OF").ok())?;
    let now = as_of.unwrap_or_else(|| {
        SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
    });
    let scan = load_newest_scan(&base, house, as_of)?;

    let scan_ids: Vec<u32> = scan.items.keys().copied().collect();
    let equipped_ids: Vec<u32> = character.equipped.values().map(|e| e.item_id).collect::<BTreeSet<_>>().into_iter().collect();
    let catalog = load_item_facts(&scan_ids, &equipped_ids)?;

    render_report(&character, &scan, &catalog, query, now)
}

#[cfg(test)]
mod tests {
    use super::*;
    use flate2::{Compression, write::{GzEncoder, ZlibEncoder}};
    use std::io::Write;

    const SAMPLE_EXPORT: &str = r#"-- WowCompanion context, 2025-01-15 12:00:00, client 1.60.1 build 70000
== character ==
-- read 2025-01-15 12:00:00; as it is now: WowCompanion_ExportText("character")
name: Testdruid
level: 58
class: Druid (11)
race: Night Elf
faction: Alliance
dual wield: no
== equipped ==
-- read 2025-01-15 12:00:00; as it is now: WowCompanion_ExportText("equipped")
 1 head: Synthetic Leather Helm (90001) ilvl 55, durability 45/50
 3 shoulder: Synthetic Leather Pauldrons (90003) ilvl 46, durability 38/40
11 finger1: Synthetic Gold Band (90011) ilvl 56
12 finger2: Synthetic Silver Ring of the Owl (90012) ilvl 42, link item:90012::::::::58:100:::1:5001::::::
16 main hand: Synthetic Oak Staff (90016) ilvl 58, TWO-HAND, link item:90016:1111:::::::58:100::14::1:28:5002:::::, durability 90/100
17 off hand: empty
18 ranged: Synthetic Grove Idol (90018) ilvl 30
== skills ==
-- professions and secondary skills, rank / max
Leatherworking (165) 210/300
Herbalism (182) 240/300
Cooking (185) 185/300
"#;

    fn sample_item(id: u32, name: &str, quality: u8, ilvl: u32, req: u32, inv: i64, cls: i64, sub: i64) -> ItemFact {
        ItemFact {
            id,
            name: Some(name.into()),
            state: "live".into(),
            source: "client".into(),
            quality: Some(quality),
            ilvl: Some(ilvl),
            required_level: Some(req),
            inventory: Some(inv),
            cls: Some(cls),
            sub: Some(sub),
            bonding: Some(2),
            skill: Some(0),
            skill_rank: Some(0),
            allowable_class: Some(-1),
            min_faction: Some(0),
            min_reputation: Some(0),
            armor: None,
            base_armor: None,
            bonus_armor: 0,
            stats: items::OrderedStats::default(),
            resistances: items::OrderedStats::default(),
            damage: None,
            set: None,
            effects: Vec::new(),
            limits: Vec::new(),
        }
    }

    fn encode_b64_zlib(s: &str) -> String {
        let mut z = ZlibEncoder::new(Vec::new(), Compression::default());
        z.write_all(s.as_bytes()).unwrap();
        let raw = z.finish().unwrap();
        const ALPH: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let mut out = String::new();
        for c in raw.chunks(3) {
            let b0 = c[0] as u32;
            let b1 = if c.len() > 1 { c[1] as u32 } else { 0 };
            let b2 = if c.len() > 2 { c[2] as u32 } else { 0 };
            let n = (b0 << 16) | (b1 << 8) | b2;
            out.push(ALPH[((n >> 18) & 63) as usize] as char);
            out.push(ALPH[((n >> 12) & 63) as usize] as char);
            out.push(if c.len() > 1 { ALPH[((n >> 6) & 63) as usize] as char } else { '=' });
            out.push(if c.len() > 2 { ALPH[(n & 63) as usize] as char } else { '=' });
        }
        out
    }

    #[test]
    fn parses_character_equipped_and_skills_from_stable_ids() {
        let ch = parse_character_export(SAMPLE_EXPORT, "character-test.txt".into()).unwrap();
        assert_eq!(ch.name, "Testdruid");
        assert_eq!(ch.level, 58);
        assert_eq!(ch.class_name, "Druid");
        assert_eq!(ch.class_id, 11);
        assert_eq!(ch.class_bit, 1 << 10);
        assert_eq!(ch.faction, Some("Alliance"));
        assert_eq!(ch.dual_wield, Some(false));
        assert_eq!(ch.read_at.as_deref(), Some("2025-01-15 12:00:00"));
        assert_eq!(ch.equipped[&1].item_id, 90001);
        assert_eq!(ch.equipped[&12].link.as_deref(), Some("item:90012::::::::58:100:::1:5001::::::"));
        assert!(ch.equipped[&16].two_hand);
        assert!(!ch.equipped.contains_key(&17));
        let SkillsState::Complete(ref map) = ch.skills else { panic!("expected complete skills") };
        assert_eq!(map.get(&165), Some(&210));
        assert_eq!(map.get(&182), Some(&240));
        assert_eq!(map.get(&202), None);

        // Localized non-English labels with stable numeric IDs parse cleanly without English matching.
        let localized = "\
== character ==
name: Lokal
level: 58
class: Druide (11)
faction: Horde
dual wield: no
== equipped ==
== skills ==
Lederverarbeitung (165) 210/300
";
        let loc = parse_character_export(localized, "de.txt".into()).unwrap();
        assert_eq!(loc.class_id, 11);
        assert_eq!(loc.class_bit, 1 << 10);
        let SkillsState::Complete(ref lmap) = loc.skills else { panic!("expected complete skills") };
        assert_eq!(lmap.get(&165), Some(&210));

        // Export lacking numeric class ID is rejected cleanly rather than matching English words.
        let no_id = "== character ==\nname: Old\nlevel: 60\nclass: Druid\n== skills ==\n";
        assert!(parse_character_export(no_id, "old.txt".into()).is_err());
    }

    #[test]
    fn unreadable_skills_and_unverified_requirements_are_kept_apart_from_verified() {
        let unreadable = "\
== character ==
name: Testeng
level: 60
class: Druid (11)
faction: Horde
== equipped ==
== skills ==
-- professions and secondary skills, rank / max
-- none read: ask with a lua step before claiming they lack one
";
        let ch = parse_character_export(unreadable, "unreadable.txt".into()).unwrap();
        assert!(matches!(ch.skills, SkillsState::Unknown { .. }));
        assert_eq!(ch.dual_wield, None);

        // Engineering trinket MUST NOT be dropped as rank 0 when skills export is unreadable.
        let mut eng_trinket = sample_item(91004, "Synthetic Reflector", 3, 52, 47, 12, 4, 0);
        eng_trinket.skill = Some(202);
        eng_trinket.skill_rank = Some(260);
        match classify_ah_gear(&eng_trinket, &ch, false) {
            Eligibility::Unverified(reasons) => {
                assert!(reasons.iter().any(|r| r.contains("req skill 202") && r.contains("skills unknown")), "{reasons:?}");
            }
            other => panic!("expected Unverified, got {other:?}"),
        }

        // Reputation-gated item is Unverified, never counted as Verified usable.
        let mut rep_item = sample_item(91005, "Reputation Mantle", 3, 58, 53, 3, 4, 2);
        rep_item.min_faction = Some(529);
        rep_item.min_reputation = Some(6);
        assert!(matches!(classify_ah_gear(&rep_item, &ch, false), Eligibility::Unverified(_)));

        // Non-exported skill requirement is Unverified even when profession export is Complete.
        let complete_ch = parse_character_export(SAMPLE_EXPORT, "c.txt".into()).unwrap();
        let mut riding_item = sample_item(91006, "Riding Boots", 3, 50, 40, 8, 4, 2);
        riding_item.skill = Some(762);
        riding_item.skill_rank = Some(75);
        assert!(matches!(classify_ah_gear(&riding_item, &complete_ch, false), Eligibility::Unverified(_)));

        // Dual wield unknown puts 1H off-hand into Unverified instead of assuming class eligibility.
        assert_eq!(inventory_slots(13, Some(false)), &[(SlotGroup::MainHand, false)]);
        assert_eq!(inventory_slots(13, Some(true)), &[(SlotGroup::MainHand, false), (SlotGroup::OffHand, false)]);
        assert_eq!(inventory_slots(13, None), &[(SlotGroup::MainHand, false), (SlotGroup::OffHand, true)]);
        let dagger = sample_item(91007, "Synthetic Dagger", 3, 55, 50, 13, 2, 15);
        assert!(matches!(classify_ah_gear(&dagger, &ch, true), Eligibility::Unverified(_)));

        // Missing required skill rank MUST NOT default to 1 (known rank 210 cannot verify unknown req rank).
        let mut missing_rank = sample_item(91008, "Unknown Rank Gloves", 3, 55, 50, 10, 4, 2);
        missing_rank.skill = Some(165);
        missing_rank.skill_rank = None;
        match classify_ah_gear(&missing_rank, &complete_ch, false) {
            Eligibility::Unverified(reasons) => {
                assert!(reasons.iter().any(|r| r.contains("req skill 165") && r.contains("required rank unknown")), "{reasons:?}");
            }
            other => panic!("expected Unverified for missing required skill rank, got {other:?}"),
        }
        // Complete export lacking the required skill is still Ineligible even when required rank is unknown.
        missing_rank.skill = Some(202);
        assert_eq!(classify_ah_gear(&missing_rank, &complete_ch, false), Eligibility::Ineligible);

        // Partial skills export: a known rank (210) below required (225) MUST be excluded as Ineligible,
        // while a known rank (210) meeting required (200) is Verified, and an absent profession stays Unverified.
        let partial = "\
== character ==
name: Partial
level: 58
class: Druid (11)
faction: Alliance
dual wield: no
== equipped ==
== skills ==
-- incomplete: some skills were not read
Leatherworking (165) 210/300
";
        let partial_ch = parse_character_export(partial, "partial.txt".into()).unwrap();
        assert!(matches!(partial_ch.skills, SkillsState::Unknown { .. }));
        let mut lw_high = sample_item(91009, "High LW Gloves", 3, 55, 50, 10, 4, 2);
        lw_high.skill = Some(165);
        lw_high.skill_rank = Some(225);
        assert_eq!(classify_ah_gear(&lw_high, &partial_ch, false), Eligibility::Ineligible);
        lw_high.skill_rank = Some(200);
        assert_eq!(classify_ah_gear(&lw_high, &partial_ch, false), Eligibility::Verified);
        assert!(matches!(classify_ah_gear(&eng_trinket, &partial_ch, false), Eligibility::Unverified(_)));

        // Malformed exported rank (`Mining (186) nil/75`) MUST be treated as unknown, NEVER excluded,
        // while valid known ranks in the same export remain enforced.
        let malformed = "\
== character ==
name: MalformedRank
level: 58
class: Druid (11)
faction: Alliance
dual wield: no
== equipped ==
== skills ==
-- professions and secondary skills, rank / max
Leatherworking (165) 210/300
Mining (186) nil/75
";
        let mal_ch = parse_character_export(malformed, "malformed.txt".into()).unwrap();
        assert!(matches!(mal_ch.skills, SkillsState::Unknown { .. }), "malformed rank must mark skills Unknown");
        let mut mining_item = sample_item(91010, "Mining Helm", 3, 55, 50, 1, 4, 2);
        mining_item.skill = Some(186);
        mining_item.skill_rank = Some(50);
        match classify_ah_gear(&mining_item, &mal_ch, false) {
            Eligibility::Unverified(reasons) => {
                assert!(reasons.iter().any(|r| r.contains("req skill 186") && r.contains("skills unknown")), "{reasons:?}");
            }
            other => panic!("malformed exported rank must yield Unverified, got {other:?}"),
        }
        lw_high.skill_rank = Some(225);
        assert_eq!(classify_ah_gear(&lw_high, &mal_ch, false), Eligibility::Ineligible);
        lw_high.skill_rank = Some(200);
        assert_eq!(classify_ah_gear(&lw_high, &mal_ch, false), Eligibility::Verified);
    }

    #[test]
    fn usability_enforces_slot_class_armor_weapon_level_skill_and_binding() {
        let ch = parse_character_export(SAMPLE_EXPORT, "character-test.txt".into()).unwrap();

        let leather_sh = sample_item(91001, "Synthetic Mantle", 3, 58, 53, 3, 4, 2);
        assert_eq!(classify_ah_gear(&leather_sh, &ch, false), Eligibility::Verified);

        let plate_sh = sample_item(1, "Plate Shoulders", 3, 58, 53, 3, 4, 4);
        assert_eq!(classify_ah_gear(&plate_sh, &ch, false), Eligibility::Ineligible);

        let polearm = sample_item(91002, "Synthetic Poleaxe", 3, 57, 52, 17, 2, 6);
        assert_eq!(classify_ah_gear(&polearm, &ch, false), Eligibility::Verified);

        let sword2h = sample_item(2, "Big Sword", 3, 58, 55, 17, 2, 8);
        assert_eq!(classify_ah_gear(&sword2h, &ch, false), Eligibility::Ineligible);

        let idol = sample_item(91003, "Synthetic Moon Idol", 3, 58, 55, 28, 4, 8);
        let libram = sample_item(3, "Libram of Hope", 3, 58, 55, 28, 4, 7);
        assert_eq!(classify_ah_gear(&idol, &ch, false), Eligibility::Verified);
        assert_eq!(classify_ah_gear(&libram, &ch, false), Eligibility::Ineligible);

        // With Complete skills, lacking Engineering (202) is verified Ineligible.
        let mut eng_trinket = sample_item(91004, "Synthetic Reflector", 3, 52, 47, 12, 4, 0);
        eng_trinket.skill = Some(202);
        eng_trinket.skill_rank = Some(260);
        assert_eq!(classify_ah_gear(&eng_trinket, &ch, false), Eligibility::Ineligible);

        // Leatherworking item at rank 200 vs 220 (Testdruid has 210)
        let mut lw_ok = sample_item(4, "LW Gloves", 3, 55, 50, 10, 4, 2);
        lw_ok.skill = Some(165);
        lw_ok.skill_rank = Some(200);
        assert_eq!(classify_ah_gear(&lw_ok, &ch, false), Eligibility::Verified);
        lw_ok.skill_rank = Some(220);
        assert_eq!(classify_ah_gear(&lw_ok, &ch, false), Eligibility::Ineligible);

        // Level > 58 rejected
        let high_lvl = sample_item(5, "Future Ring", 4, 65, 59, 11, 4, 0);
        assert_eq!(classify_ah_gear(&high_lvl, &ch, false), Eligibility::Ineligible);

        // BoP (bonding 1) rejected
        let mut bop = sample_item(6, "Soulbound Ring", 4, 58, 55, 11, 4, 0);
        bop.bonding = Some(1);
        assert_eq!(classify_ah_gear(&bop, &ch, false), Eligibility::Ineligible);

        // Class-restricted (Rogue only, bit 8) rejected
        let mut rogue_only = sample_item(7, "Rogue Mask", 3, 58, 55, 1, 4, 2);
        rogue_only.allowable_class = Some(1 << 3);
        assert_eq!(classify_ah_gear(&rogue_only, &ch, false), Eligibility::Ineligible);

        // Binding 9 named per Enum.ItemBind (ItemConstantsDocumentation.lua)
        assert_eq!(binding_tag(Some(9)), "ToBnetAccountUntilEquipped");
    }

    #[test]
    fn reads_newest_scan_and_rejects_inconsistent_generations_and_bad_cutoff() {
        assert_eq!(parse_replay_cutoff(None).unwrap(), None);
        assert_eq!(parse_replay_cutoff(Some(String::new())).unwrap(), None);
        assert_eq!(parse_replay_cutoff(Some("1700000000".into())).unwrap(), Some(1_700_000_000));
        assert!(parse_replay_cutoff(Some("not-a-timestamp".into())).is_err());
        assert!(parse_replay_cutoff(Some("-5".into())).is_err());

        let dir = std::env::temp_dir().join(format!("wc-mgear-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("api/snap/114")).unwrap();
        fs::create_dir_all(dir.join("market")).unwrap();
        fs::write(
            dir.join("blizzard.toml"),
            "client_id = \"a\"\nclient_secret = \"b\"\nregion = \"us\"\nruleset = \"2\"\n",
        ).unwrap();

        let snap_path = dir.join("api/snap/114/2000.tsv.gz");
        {
            let mut gz = GzEncoder::new(fs::File::create(&snap_path).unwrap(), Compression::fast());
            writeln!(gz, "before\t1900").unwrap();
            writeln!(gz, "1\t2246\t\t1\t630000\tLONG").unwrap();
            writeln!(gz, "2\t2246\t\t1\t650000\tLONG").unwrap();
            writeln!(gz, "3\t12027\t12741\t1\t29900\tVERY_LONG").unwrap();
            writeln!(gz, "4\t12027\t12739\t1\t34700\tLONG").unwrap();
            writeln!(gz, "5\t9999\t\t1\t0\tLONG").unwrap();
            gz.finish().unwrap();
        }
        fs::write(
            dir.join("market/1500.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@1500\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 1500,\n[\"n\"] = 2,\n[\"items\"] = {\n[2246] = \"1,700000,3;2,1600000,4\",\n},\n},\n},\n}\n",
        ).unwrap();

        let newest = load_newest_scan(&dir, "Horde", None).unwrap();
        assert_eq!(newest.id, "api:114@2000");
        assert_eq!(newest.items[&2246].lowest_buyout, 630_000);
        assert_eq!(newest.items[&2246].units, 2);
        assert_eq!(newest.items[&12027].variants["12741"], (29_900, 1));
        assert!(!newest.items.contains_key(&9999));

        let older = load_newest_scan(&dir, "Horde", Some(1800)).unwrap();
        assert_eq!(older.id, "Horde@1500");
        assert_eq!(older.items[&2246].lowest_buyout, 700_000);
        assert_eq!(older.items[&2246].units, 3);

        // Complete paged scan with matching n=1 passes.
        let page = encode_b64_zlib("2246\t1,550000,3\n");
        let dir_b64 = encode_b64_zlib("2246");
        fs::write(
            dir.join("market/2500.lua"),
            format!(
                "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@2500\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 2500,\n[\"n\"] = 1,\n[\"items\"] = {{\n[\"pages\"] = {{\"{page}\"}},\n[\"directory\"] = {{\"{dir_b64}\"}},\n}},\n}},\n}},\n}}\n"
            ),
        ).unwrap();
        let paged = load_newest_scan(&dir, "Horde", None).unwrap();
        assert_eq!(paged.id, "Horde@2500");
        assert_eq!(paged.items[&2246].lowest_buyout, 550_000);

        // Partial paged scan (n=2 when only 1 listing decoded) MUST fail!
        fs::write(
            dir.join("market/2600.lua"),
            format!(
                "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@2600\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 2600,\n[\"n\"] = 2,\n[\"items\"] = {{\n[\"pages\"] = {{\"{page}\"}},\n[\"directory\"] = {{\"{dir_b64}\"}},\n}},\n}},\n}},\n}}\n"
            ),
        ).unwrap();
        let err = load_newest_scan(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("incomplete market scan"), "{err}");

        // Mismatched page vs directory count MUST fail!
        fs::write(
            dir.join("market/2600.lua"),
            format!(
                "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@2600\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 2600,\n[\"n\"] = 1,\n[\"items\"] = {{\n[\"pages\"] = {{\"{page}\", \"{page}\"}},\n[\"directory\"] = {{\"{dir_b64}\"}},\n}},\n}},\n}},\n}}\n"
            ),
        ).unwrap();
        let err = load_newest_scan(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("mismatched market page/directory"), "{err}");

        // Duplicate item ID across pages MUST fail!
        fs::write(
            dir.join("market/2600.lua"),
            format!(
                "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@2600\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 2600,\n[\"n\"] = 2,\n[\"items\"] = {{\n[\"pages\"] = {{\"{page}\", \"{page}\"}},\n[\"directory\"] = {{\"{dir_b64}\", \"{dir_b64}\"}},\n}},\n}},\n}},\n}}\n"
            ),
        ).unwrap();
        let err = load_newest_scan(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("duplicate market item ID"), "{err}");

        // Conflicting scan ID across files with differing headers MUST fail!
        fs::write(
            dir.join("market/2600.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@1500\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 1501,\n[\"items\"] = {},\n},\n},\n}\n",
        ).unwrap();
        let err = load_newest_scan(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("conflicting market scan"), "{err}");

        // Equal-header archives with conflicting prices for the same scan ID MUST fail!
        let _ = fs::remove_file(dir.join("market/2500.lua"));
        let _ = fs::remove_file(dir.join("market/2600.lua"));
        fs::write(
            dir.join("market/90.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"items\"] = {\n[2246] = \"1,100,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        fs::write(
            dir.join("market/91.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"items\"] = {\n[2246] = \"1,200,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        let err = load_newest_scan(&dir, "Horde", Some(100)).unwrap_err();
        assert!(err.to_string().contains("conflicting market scan Horde@90"), "{err}");

        // Equal-header archives with identical observations (even paged vs unpaged) MUST pass!
        let page90 = encode_b64_zlib("2246\t1,100,2\n");
        let dir90 = encode_b64_zlib("2246");
        fs::write(
            dir.join("market/91.lua"),
            format!(
                "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"items\"] = {{\n[\"pages\"] = {{\"{page90}\"}},\n[\"directory\"] = {{\"{dir90}\"}},\n}},\n}},\n}},\n}}\n"
            ),
        ).unwrap();
        let ok90 = load_newest_scan(&dir, "Horde", Some(100)).unwrap();
        assert_eq!(ok90.id, "Horde@90");
        assert_eq!(ok90.items[&2246].lowest_buyout, 100);

        // Conflicting scan-wide band durations for the same scan ID MUST fail, while reordered identical bands pass.
        fs::write(
            dir.join("market/90.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"bands\"] = { [0] = 30, [1] = 120 },\n[\"items\"] = {\n[2246] = \"1,100,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        fs::write(
            dir.join("market/91.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"bands\"] = { [0] = 30, [1] = 180 },\n[\"items\"] = {\n[2246] = \"1,100,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        let err = load_newest_scan(&dir, "Horde", Some(100)).unwrap_err();
        assert!(err.to_string().contains("conflicting market scan Horde@90"), "{err}");

        fs::write(
            dir.join("market/91.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"bands\"] = { [1] = 120, [0] = 30 },\n[\"items\"] = {\n[2246] = \"1,100,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        let reordered = load_newest_scan(&dir, "Horde", Some(100)).unwrap();
        assert_eq!(reordered.taken, 90);
        assert_eq!(reordered.items[&2246].lowest_buyout, 100);
        let _ = fs::remove_file(dir.join("market/90.lua"));
        let _ = fs::remove_file(dir.join("market/91.lua"));

        // Replay cutoff MUST keep the exact selected observation when the same ID appears at 120 then 90.
        fs::write(
            dir.join("market/92.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@dup\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 120,\n[\"n\"] = 1,\n[\"items\"] = {\n[2246] = \"1,200,2\",\n},\n},\n{\n[\"id\"] = \"Horde@dup\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"items\"] = {\n[2246] = \"1,100,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        let replay = load_newest_scan(&dir, "Horde", Some(100)).unwrap();
        assert_eq!(replay.id, "Horde@dup");
        assert_eq!(replay.taken, 90);
        assert_eq!(replay.items[&2246].lowest_buyout, 100);
        let _ = fs::remove_file(dir.join("market/92.lua"));

        // Duplicate auction ID in API snapshot MUST fail!
        let dup_snap = dir.join("api/snap/114/2100.tsv.gz");
        {
            let mut gz = GzEncoder::new(fs::File::create(&dup_snap).unwrap(), Compression::fast());
            writeln!(gz, "before\t2000").unwrap();
            writeln!(gz, "77\t2246\t\t1\t100\tLONG").unwrap();
            writeln!(gz, "77\t2246\t\t1\t200\tLONG").unwrap();
            gz.finish().unwrap();
        }
        let err = load_newest_scan(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("duplicate auction ID 77"), "{err}");

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn renders_facts_only_report_with_caveats_unverified_candidates_and_paging() {
        let ch = parse_character_export(SAMPLE_EXPORT, "character-test.txt".into()).unwrap();
        let mut scan_items = BTreeMap::new();
        let mut l1 = ListingSummary::default();
        l1.record(906_490, 6, "");
        scan_items.insert(91001, l1);
        let mut l2 = ListingSummary::default();
        l2.record(630_000, 6, "");
        scan_items.insert(91011, l2);
        let mut l2b = ListingSummary::default();
        l2b.record(400_000, 2, "101");
        l2b.record(410_000, 1, "102");
        l2b.record(420_000, 1, "103");
        l2b.record(430_000, 1, "104");
        l2b.record(440_000, 1, "105");
        scan_items.insert(91012, l2b);
        let mut l3 = ListingSummary::default();
        l3.record(500_000, 1, "");
        scan_items.insert(99999, l3); // Plate shoulders -> excluded for Druid
        let mut l4 = ListingSummary::default();
        l4.record(750_000, 1, "");
        scan_items.insert(91020, l4); // Reputation-gated -> unverified candidate
        let scan = MarketScan { id: "api:114@1700000000".into(), house: "Alliance".into(), taken: 1_700_000_000, items: scan_items };

        let mut items = BTreeMap::new();
        let mut cur_sh = sample_item(90003, "Synthetic Leather Pauldrons", 3, 46, 41, 3, 4, 2);
        cur_sh.armor = Some(104);
        cur_sh.stats.0.push(("Stamina".into(), 7));
        items.insert(90003, cur_sh);

        let mut ah_sh = sample_item(91001, "Synthetic Mantle", 3, 58, 53, 3, 4, 2);
        ah_sh.armor = Some(129);
        ah_sh.stats.0.push(("Stamina".into(), 20));
        ah_sh.stats.0.push(("Strength".into(), 13));
        ah_sh.limits.push("caster-flagged weapon: live damage scales lower".into());
        items.insert(91001, ah_sh);

        let mut rep_sh = sample_item(91020, "Faction Mantle", 4, 58, 55, 3, 4, 2);
        rep_sh.min_faction = Some(529);
        rep_sh.min_reputation = Some(6);
        items.insert(91020, rep_sh);

        let mut cur_r1 = sample_item(90011, "Synthetic Gold Band", 4, 56, 56, 11, 4, 0);
        cur_r1.stats.0.push(("Stamina".into(), 11));
        items.insert(90011, cur_r1);

        let cur_r2 = sample_item(90012, "Synthetic Silver Ring", 2, 42, 37, 11, 4, 0);
        items.insert(90012, cur_r2);

        let mut ah_r = sample_item(91011, "Synthetic Signet", 4, 58, 53, 11, 4, 0);
        ah_r.stats.0.push(("Stamina".into(), 17));
        items.insert(91011, ah_r);

        let mut ah_r2 = sample_item(91012, "Synthetic Loop", 3, 55, 50, 11, 4, 0);
        ah_r2.stats.0.push(("Intellect".into(), 9));
        items.insert(91012, ah_r2);

        let plate_sh = sample_item(99999, "Plate Pauldrons", 4, 58, 55, 3, 4, 4);
        items.insert(99999, plate_sh);

        let catalog = ItemCatalog { source: "test census".into(), items };
        let query = Query {
            house: Some("Alliance"),
            slots: vec![SlotGroup::Shoulder, SlotGroup::Finger, SlotGroup::OffHand],
            armor_type: ArmorFilter::All,
            min_quality: None,
            min_ilvl: None,
            max_buyout: None,
            limit: 10,
            offset: 0,
            sort: SortBy::Ilvl,
            conversation: None,
        };
        let text = render_report(&ch, &scan, &catalog, &query, 1_700_000_600).unwrap();
        assert!(text.contains("Character: Testdruid (Level 58 Druid [id 11], Alliance, dual wield: no"));
        assert!(text.contains("=== Shoulder (1-1 of 1 verified usable; 1-1 of 1 unverified candidates) ==="));
        assert!(text.contains("slot 3 (shoulder): [90003] Synthetic Leather Pauldrons (ilvl 46) | Arm 104 | +7 Stamina"));
        assert!(text.contains("caveat: caster-flagged weapon: live damage scales lower"));
        assert!(text.contains("Class-compatible candidates (unverified requirements):"));
        assert!(text.contains("91020 Faction Mantle"));
        assert!(text.contains("unverified: req faction 529 rep 6"));
        assert!(!text.contains("Plate Pauldrons"));
        assert!(text.contains("variant link (base stats above exclude enchant/suffix): item:90012::::::::58:100:::1:5001::::::"));
        // All 5 variants shown (no arbitrary 4-variant cap) with base-stat caveat.
        assert!(text.contains("105@44g(1)"));
        assert!(text.contains("variants (base stats above exclude variant bonuses):"));
        assert!(text.contains("slot 17 (off hand): empty (two-hand weapon equipped in slot 16)"));
        assert!(!text.to_ascii_lowercase().contains("upgrade"));
        assert!(!text.to_ascii_lowercase().contains("score"));

        // Paging: page 1 (limit=1, offset=0) shows next offset 1; page 2 (limit=1, offset=1) shows item 2.
        let page1 = Query {
            house: Some("Alliance"),
            slots: vec![SlotGroup::Finger],
            armor_type: ArmorFilter::All,
            min_quality: None,
            min_ilvl: None,
            max_buyout: None,
            limit: 1,
            offset: 0,
            sort: SortBy::Ilvl,
            conversation: None,
        };
        let t1 = render_report(&ch, &scan, &catalog, &page1, 1_700_000_600).unwrap();
        assert!(t1.contains("=== Finger (1-1 of 2 verified usable; next offset: 1) ==="), "{t1}");
        assert!(t1.contains("91011 Synthetic Signet"));
        assert!(!t1.contains("91012 Synthetic Loop"));

        let page2 = Query { offset: 1, ..page1 };
        let t2 = render_report(&ch, &scan, &catalog, &page2, 1_700_000_600).unwrap();
        assert!(t2.contains("=== Finger (2-2 of 2 verified usable) ==="), "{t2}");
        assert!(!t2.contains("91011 Synthetic Signet"));
        assert!(t2.contains("91012 Synthetic Loop"));
    }

    #[test]
    fn formats_named_coins_and_utc_timestamps() {
        assert_eq!(format_coins(0), "0c");
        assert_eq!(format_coins(75), "75c");
        assert_eq!(format_coins(310), "3s10c");
        assert_eq!(format_coins(630_000), "63g");
        assert_eq!(format_coins(906_490), "90g64s90c");
        assert_eq!(format_coins(100_098), "10g98c");
        assert_eq!(format_utc(0), "1970-01-01 00:00:00 UTC");
        assert_eq!(format_utc(1_704_067_200), "2024-01-01 00:00:00 UTC");
    }

    #[test]
    fn validates_schema_arguments_strictly() {
        assert!(prepare(json!({}).as_object().unwrap().clone()).is_ok());
        assert!(prepare(json!({"house":"horde","slots":["head","finger"],"armor_type":"leather","min_quality":3,"min_ilvl":50,"max_buyout":5000000,"limit":10,"offset":20,"sort":"price"}).as_object().unwrap().clone()).is_ok());
        assert!(prepare(json!({"house":"bogus"}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"slots":[]}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"slots":["bogus"]}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"armor_type":"mithril"}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"min_quality":7}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"limit":0}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"offset":-1}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"sort":"score"}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"unknown":1}).as_object().unwrap().clone()).is_err());
    }
}
