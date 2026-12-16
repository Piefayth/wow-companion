//! Inspect the same solved, clipped geometry used for hit testing and paint.
use crate::tree::{Kind, LAYERS, NodeId, Rect, STRATA, Tree, Widget};
use serde_json::{Value, json};
use slotmap::Key;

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

/// Hash the solved geometry, alpha, text, texture and tint of every visible node under `roots`.
pub fn fingerprint(t: &mut Tree, roots: &[NodeId]) -> u64 {
    fn mix_u64(h: &mut u64, v: u64) {
        *h ^= v;
        *h = h.wrapping_mul(0x100000001b3);
    }
    fn mix_f32(h: &mut u64, v: f32) {
        let bits = if v == 0.0 { 0 } else { v.to_bits() };
        mix_u64(h, bits as u64);
    }
    fn mix_str(h: &mut u64, s: &str) {
        mix_u64(h, s.len() as u64);
        for &b in s.as_bytes() {
            mix_u64(h, b as u64);
        }
    }
    t.solve();
    let mut h: u64 = 0xcbf29ce484222325;
    let mut stack: Vec<NodeId> = Vec::with_capacity(64);
    for &root in roots.iter().rev() {
        stack.push(root);
    }
    while let Some(id) = stack.pop() {
        let w = &t[id];
        let s = w.solved();
        if !s.visible {
            continue;
        }
        let r = s.rect;
        let inv = if s.scale != 0.0 { 1.0 / s.scale } else { 1.0 };
        mix_f32(&mut h, r.l * inv);
        mix_f32(&mut h, r.b * inv);
        mix_f32(&mut h, r.width() * inv);
        mix_f32(&mut h, r.height() * inv);
        mix_f32(&mut h, w.style.alpha);
        if !w.spec().text.value.is_empty() {
            mix_u64(&mut h, 1);
            mix_str(&mut h, &w.spec().text.value);
        }
        if let Some(tex) = &w.paint.texture {
            mix_u64(&mut h, 2);
            mix_str(&mut h, tex);
        }
        if let Some(solid) = w.paint.solid {
            mix_u64(&mut h, 3);
            for c in solid {
                mix_f32(&mut h, c);
            }
        }
        for c in w.paint.tint {
            mix_f32(&mut h, c);
        }
        for &child in w.children.iter().rev() {
            stack.push(child);
        }
    }
    h & ((1u64 << 52) - 1)
}
