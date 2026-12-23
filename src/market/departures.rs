//! What left a house between two of Blizzard's snapshots, told apart by auction ID.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    io,
};

use super::{SnapRow, invalid, least_band, pack::{Bytes, put}};

/// Why an auction of the earlier snapshot is not whole in the later one.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) enum Outcome {
    /// Partly bought: it stayed with fewer units.
    Filled,
    /// Gone before it could expire, at or under the cheapest that stayed.
    Cheap,
    /// Gone before it could expire, above a cheaper one that stayed.
    Dear,
    /// Gone before it could expire, with none of its item staying to compare.
    Alone,
    /// Gone before it could expire, without a buyout.
    Unpriced,
    /// Gone when it could have expired.
    Late,
}

const OUTCOMES: [Outcome; 6] =
    [Outcome::Filled, Outcome::Cheap, Outcome::Dear, Outcome::Alone, Outcome::Unpriced, Outcome::Late];

pub(super) struct Departure<'a> {
    pub(super) outcome: Outcome,
    pub(super) relisted: bool,
    pub(super) row: &'a SnapRow,
    pub(super) units: u64,
}

pub(super) fn derive<'a>(a_rows: &'a [SnapRow], b_rows: &[SnapRow], span: Option<i64>) -> Vec<Departure<'a>> {
    let b_units: HashMap<u64, u64> = b_rows.iter().map(|r| (r.id, r.units)).collect();
    let a_ids: HashSet<u64> = a_rows.iter().map(|r| r.id).collect();
    let mut fresh: HashMap<(u32, &str, u64, u64), usize> = HashMap::new();
    for r in b_rows {
        if !a_ids.contains(&r.id) {
            *fresh.entry((r.item, r.bonuses.as_str(), r.units, r.each)).or_insert(0) += 1;
        }
    }
    let mut cheapest: HashMap<u32, u64> = HashMap::new();
    for r in a_rows {
        if b_units.contains_key(&r.id) && r.each > 0 {
            let low = cheapest.entry(r.item).or_insert(r.each);
            *low = r.each.min(*low);
        }
    }
    let mut out = Vec::new();
    for r in a_rows {
        if let Some(&remaining) = b_units.get(&r.id) {
            if remaining < r.units {
                out.push(Departure { outcome: Outcome::Filled, relisted: false, row: r, units: r.units - remaining });
            }
            continue;
        }
        let outcome = if span.is_none_or(|sp| least_band(&r.band) <= sp) {
            Outcome::Late
        } else if r.each == 0 {
            Outcome::Unpriced
        } else {
            match cheapest.get(&r.item) {
                None => Outcome::Alone,
                Some(&low) if r.each <= low => Outcome::Cheap,
                Some(_) => Outcome::Dear,
            }
        };
        let relisted = fresh.get_mut(&(r.item, r.bonuses.as_str(), r.units, r.each)).is_some_and(|n| {
            let any = *n > 0;
            *n -= usize::from(any);
            any
        });
        out.push(Departure { outcome, relisted, row: r, units: r.units });
    }
    out
}

/// Auctions of one item that left alike at one price each.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Left {
    pub(crate) outcome: Outcome,
    pub(crate) relisted: bool,
    pub(crate) each: u64,
    pub(crate) units: u64,
    pub(crate) auctions: u64,
}

/// An item between two snapshots.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(crate) struct Change {
    /// The later one's lowest price each, 0 without one.
    pub(crate) low: u64,
    /// The earlier one's units, and those of them that could not expire in between.
    pub(crate) stock: u64,
    pub(crate) eligible: u64,
    /// Whether it is a commodity, when the snapshot says.
    pub(crate) commodity: Option<bool>,
    pub(crate) left: Vec<Left>,
}

impl Change {
    pub(super) fn encode(&self) -> Vec<u8> {
        let mut out = Vec::new();
        for n in [self.low, self.stock, self.eligible, self.commodity.map_or(0, |c| 1 + u64::from(c))] {
            put(&mut out, n);
        }
        for l in &self.left {
            put(&mut out, (l.outcome as u64) << 1 | u64::from(l.relisted));
            for n in [l.each, l.units, l.auctions] {
                put(&mut out, n);
            }
        }
        out
    }

    pub(super) fn decode(record: &[u8]) -> io::Result<Self> {
        let mut b = Bytes(record);
        let mut change = Change {
            low: b.number()?,
            stock: b.number()?,
            eligible: b.number()?,
            commodity: b.number()?.checked_sub(1).map(|c| c == 1),
            left: Vec::new(),
        };
        while !b.0.is_empty() {
            let kind = b.number()?;
            let outcome = *OUTCOMES.get((kind >> 1) as usize).ok_or_else(|| invalid("unknown auction outcome".into()))?;
            change.left.push(Left { outcome, relisted: kind & 1 == 1, each: b.number()?, units: b.number()?, auctions: b.number()? });
        }
        Ok(change)
    }
}

/// Everything two snapshots tell together.
pub(super) struct Changes {
    pub(super) previous: i64,
    pub(super) span: Option<i64>,
    pub(super) departed: i64,
    pub(super) items: BTreeMap<u32, Change>,
}

pub(super) fn between(
    previous: i64, a_rows: &[SnapRow], b_rows: &[SnapRow], span: Option<i64>, commodities: Option<&BTreeSet<u32>>,
) -> Changes {
    let mut items: BTreeMap<u32, Change> = BTreeMap::new();
    for r in b_rows.iter().filter(|r| r.each > 0) {
        let low = &mut items.entry(r.item).or_default().low;
        *low = if *low == 0 { r.each } else { r.each.min(*low) };
    }
    for r in a_rows {
        let item = items.entry(r.item).or_default();
        item.stock += r.units;
        if span.is_some_and(|sp| least_band(&r.band) > sp) {
            item.eligible += r.units;
        }
    }
    let left = derive(a_rows, b_rows, span);
    let mut alike: BTreeMap<(u32, Outcome, bool, u64), (u64, u64)> = BTreeMap::new();
    for d in &left {
        let (units, auctions) = alike.entry((d.row.item, d.outcome, d.relisted, d.row.each)).or_default();
        *units += d.units;
        *auctions += 1;
    }
    for ((item, outcome, relisted, each), (units, auctions)) in alike {
        items.get_mut(&item).unwrap().left.push(Left { outcome, relisted, each, units, auctions });
    }
    for (item, change) in &mut items {
        change.commodity = commodities.map(|c| c.contains(item));
    }
    Changes { previous, span, departed: left.len() as i64, items }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::market::{band_num, snapshot_bands};

    fn row(id: u64, item: u32, bonuses: &str, units: u64, each: u64, band: &str) -> SnapRow {
        SnapRow { id, item, bonuses: bonuses.into(), units, each, band: band.into() }
    }

    #[test]
    fn derive_splits_early_late_relisted_and_filled() {
        let a = vec![
            row(1, 100, "", 10, 500, "LONG"),      // partially filled -> 4 lost
            row(2, 100, "", 5, 500, "LONG"),       // gone early, cheap (<= 500)
            row(3, 100, "", 5, 700, "LONG"),       // gone early, dear (> 500)
            row(4, 100, "", 5, 600, "MEDIUM"),     // gone late (1800 <= 3600)
            row(5, 100, "", 2, 550, "LONG"),       // relisted (new id 9 has same item/bonuses/units/each)
            row(6, 200, "", 1, 900, "VERY_LONG"),  // gone early, alone (no 200 stayed)
        ];
        let b = vec![
            row(1, 100, "", 6, 500, "LONG"),
            row(9, 100, "", 2, 550, "LONG"),
        ];
        let deps = derive(&a, &b, Some(3600));
        assert_eq!(deps.len(), 6);
        assert_eq!(deps[0].outcome, Outcome::Filled);
        assert_eq!(deps[0].units, 4);
        assert_eq!(deps[1].outcome, Outcome::Cheap);
        assert_eq!(deps[2].outcome, Outcome::Dear);
        assert_eq!(deps[3].outcome, Outcome::Late);
        assert!(deps[4].relisted);
        assert_eq!(deps[5].outcome, Outcome::Alone);
    }

    #[test]
    fn shifted_bands_rule_matches_derive_across_lags_and_gaps() {
        let bands = ["SHORT", "MEDIUM", "LONG", "VERY_LONG"];
        let lags = [None, Some(0), Some(60), Some(900), Some(1800), Some(7000), Some(50000)];
        let gaps = [60, 1799, 1800, 3600, 6300, 7200, 9000, 42300, 43200, 90000];
        for &lag in &lags {
            for &gap in &gaps {
                for &band in &bands {
                    let first = 100_000;
                    let before = lag.map_or(0, |l| first - l);
                    let shifted = snapshot_bands(first, before)[usize::from(band_num(band) - 1)].1;
                    let scans_rule = shifted > gap;
                    let span = lag.map(|l| gap + l);
                    let derive_rule = derive(&[row(1, 1, "", 1, 1, band)], &[], span)[0].outcome != Outcome::Late;
                    assert_eq!(scans_rule, derive_rule, "lag={lag:?} gap={gap} band={band}");
                }
            }
        }
    }
}
