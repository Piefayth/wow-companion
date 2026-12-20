//! Inspect the same solved, clipped geometry used for hit testing and paint.
use crate::tree::{Kind, LAYERS, NodeId, Rect, STRATA, Tree, Widget};
use serde_json::{Value, json};
use slotmap::Key;
use std::collections::BTreeSet;

fn bounds(r: Rect) -> [f32; 4] {
    [r.l, r.b, r.r, r.t]
}
fn id(i: NodeId) -> u64 {
    i.data().as_ffi()
}

pub fn region(t: &Tree, i: NodeId) -> Value {
    let w = &t[i];
    let s = w.solved();
    let r = s.rect;
    let h = t[t.root()].solved().rect.t;
    let text = &w.spec().text;
    let owner = if w.kind.region() {
        w.parent().unwrap_or(i)
    } else {
        i
    };
    json!({"id":id(i),"parent":w.parent().map(id),"name":w.name,"kind":format!("{:?}",w.kind),
        "strata":STRATA[t[owner].solved().strata],"level":t[owner].solved().level,"layer":LAYERS[w.paint.layer],
        "alpha":s.alpha,"visible":s.visible,"mouse":w.mouse,"scale":s.scale,
        "wow_rect":[r.l,r.b,r.width(),r.height()],"screen_box":[r.l,h-r.t,r.r,h-r.b],"clip_rect":bounds(s.clip),
        "anchors":w.spec().anchors.iter().map(|a|a.point.name()).collect::<Vec<_>>(),
        "text":text.value,"font":text.face,"asset":w.paint.texture,
        "ink":ink(w).map(bounds),
        "baseline":w.lines().map(|l|l.baseline),
        "links":w.lines().map(|l|l.rows.iter().flat_map(|row| &row.pieces).filter_map(|p|p.link.as_deref()).collect::<std::collections::BTreeSet<_>>()),
        "faces":w.lines().map(|l|l.rows.iter().flat_map(|row| &row.pieces).filter_map(|p|match &p.ink {crate::text::Ink::Glyph(_,g)=>Some(g.face),_=>None}).collect::<std::collections::BTreeSet<_>>()),
        "truncated":w.lines().is_some_and(|l|l.truncated)})
}
pub fn stack(t: &Tree, x: f32, y: f32) -> Value {
    let mut hits: Vec<_> = t
        .widgets()
        .filter(|(_, w)| {
            let s = w.solved();
            s.visible && s.rect.contains(x, y) && s.clip.contains(x, y)
        })
        .collect();
    hits.sort_unstable_by_key(|(i, w)| {
        let f = if w.kind.region() {
            &t[w.parent().unwrap_or(*i)]
        } else {
            w
        };
        std::cmp::Reverse((
            f.solved().strata,
            f.solved().level,
            w.paint.layer,
            w.paint.sub,
            *i,
        ))
    });
    json!({"wow_xy":[x,y],"screen_xy":[x,t[t.root()].solved().rect.t-y],"count":hits.len(),
        "stack":hits.into_iter().map(|(i,_)|region(t,i)).collect::<Vec<_>>()})
}
fn ink(w: &Widget) -> Option<Rect> {
    let s = w.solved();
    if w.kind != Kind::FontString
        || !s.visible
        || s.alpha < 0.05
        || w.spec().text.value.trim().is_empty()
    {
        return None;
    }
    let lines = w.lines()?;
    let r = s.rect;
    let width = lines.width.min(r.width());
    let height = lines.height.min(r.height());
    let l = r.l + (r.width() - width) * w.paint.align[0];
    let b = r.b + (r.height() - height) * (1. - w.paint.align[1]);
    let ink = Rect {
        l,
        b,
        r: l + width,
        t: b + height,
    }
    .intersect(s.clip);
    (ink.width() > 0.5 && ink.height() > 0.5).then_some(ink)
}
pub fn audit(t: &Tree) -> Value {
    let labels: Vec<_> = t
        .widgets()
        .filter_map(|(i, w)| Some((i, w, ink(w)?)))
        .collect();
    let mut overlaps = vec![];
    let mut overflows = vec![];
    for (index, &(i, w, a)) in labels.iter().enumerate() {
        let s = w.solved();
        let scale = s.scale.max(1.);
        let text = &w.spec().text.value;
        if let Some(p) = w.parent() {
            let parent = t[p].solved();
            let r = parent.rect;
            if r.width() >= 40. * scale
                && parent.clip != r
                && r.width() < t[t.root()].solved().rect.width() * 0.99
                && w.lines().is_some_and(|l| !l.truncated)
                && (a.l < r.l - 6. * scale || a.r > r.r + 6. * scale)
                && a.r > r.l + scale
                && a.l < r.r - scale
                && w.spec()
                    .anchors
                    .iter()
                    .all(|anchor| anchor.target == Some(p))
            {
                overflows.push(json!({"node_id":id(i),"text":text,"text_box":bounds(a),"parent_box":bounds(r)}));
            }
        }
        for &(j, v, b) in &labels[index + 1..] {
            if s.clip != v.solved().clip {
                continue;
            }
            let common = a.intersect(b);
            let tol = 3. * s.scale.min(v.solved().scale).max(1.);
            if common.width() > tol && common.height() > tol {
                overlaps.push(json!({"a_id":id(i),"a_text":text,"a_box":bounds(a),"b_id":id(j),
                   "b_text":v.spec().text.value,"b_box":bounds(b),"overlap_px":[common.width(),common.height()]}))
            }
        }
    }
    json!({"frame_count":t.widgets().count(),"visible_fontstrings":labels.len(),"overlap_count":overlaps.len(),"overlaps":overlaps,"overflow_count":overflows.len(),"overflows":overflows})
}

/// Hash draw operations in paint order. IDs break ties but never enter the digest.
pub fn fingerprint(t: &mut Tree) -> String {
    t.fingerprint(paint_hash)
}

fn paint_hash(t: &Tree) -> String {
    let mut bytes = Vec::new();
    paint_bytes(t, &mut bytes, |_, _, _| {});
    blake3::hash(&bytes).to_hex().to_string()
}

fn paint_bytes(
    t: &Tree,
    bytes: &mut Vec<u8>,
    mut draw: impl FnMut(NodeId, crate::render::Op, &[u8]),
) {
    let height = t[t.root()].solved().rect.t;
    for (strata, level, id, op) in crate::render::paint_order(t) {
        let start = bytes.len();
        let w = &t[id];
        let masks = w.paint.masks.iter().map(|&id| {
            let m = &t[id];
            (m.solved().rect, &m.paint)
        });
        let state = (
            op,
            strata,
            level,
            w.kind,
            w.solved(),
            &w.spec().text,
            &w.paint,
            t.line_points(w, height),
            masks.len(),
        );
        bincode::serialize_into(&mut *bytes, &state).unwrap();
        for mask in masks {
            bincode::serialize_into(&mut *bytes, &mask).unwrap();
        }
        draw(id, op, &bytes[start..]);
    }
}

// IDs (including the parent that orders regions) are stable across a snapshot fork.
type Draw = (NodeId, crate::render::Op, Option<NodeId>, [u8; 32]);

/// Compare the draws removed and added on a tick, independent of the rest of the screen.
#[derive(Clone, Default)]
pub struct PaintChanges {
    screen: String,
    draws: BTreeSet<Draw>,
}

impl PaintChanges {
    pub fn update(&mut self, t: &mut Tree) -> Option<impl PartialEq + use<>> {
        let screen = fingerprint(t);
        if self.screen == screen {
            return None;
        }
        self.screen = screen;
        let mut next = BTreeSet::new();
        paint_bytes(t, &mut Vec::new(), |id, op, bytes| {
            next.insert((id, op, t[id].parent(), *blake3::hash(bytes).as_bytes()));
        });
        let prior = std::mem::replace(&mut self.draws, next);
        Some((
            prior.difference(&self.draws).copied().collect::<Vec<_>>(),
            self.draws.difference(&prior).copied().collect::<Vec<_>>(),
        ))
    }
}
