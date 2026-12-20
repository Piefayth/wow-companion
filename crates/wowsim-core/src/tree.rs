use crate::text::{Fonts, Lines, Text};
use slotmap::{SlotMap, new_key_type};
use std::rc::Rc;

new_key_type! {pub struct NodeId;}
pub type Color = [f32; 4];
pub type Pair = [f32; 2];

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub enum Point {
    BottomLeft,
    Bottom,
    BottomRight,
    Left,
    Center,
    Right,
    TopLeft,
    Top,
    TopRight,
}
impl Point {
    pub const ALL: [Self; 9] = [
        Self::BottomLeft,
        Self::Bottom,
        Self::BottomRight,
        Self::Left,
        Self::Center,
        Self::Right,
        Self::TopLeft,
        Self::Top,
        Self::TopRight,
    ];
    pub fn name(self) -> &'static str {
        [
            "BOTTOMLEFT",
            "BOTTOM",
            "BOTTOMRIGHT",
            "LEFT",
            "CENTER",
            "RIGHT",
            "TOPLEFT",
            "TOP",
            "TOPRIGHT",
        ][self as usize]
    }
    pub(crate) fn axes(self) -> [usize; 2] {
        [self as usize % 3, self as usize / 3]
    }
}
#[derive(Debug, Copy, Clone, PartialEq)]
pub struct Anchor {
    pub point: Point,
    pub target: Option<NodeId>,
    pub relative: Point,
    pub offset: [f64; 2],
}
impl Anchor {
    pub fn new(point: Point, target: Option<NodeId>, relative: Point, x: impl Into<f64>, y: impl Into<f64>) -> Self {
        Self {
            point,
            target,
            relative,
            offset: [x.into(), y.into()],
        }
    }
}
#[derive(Default, Debug, Copy, Clone, PartialEq)]
#[cfg_attr(feature = "lua", derive(serde::Serialize))]
pub struct Rect {
    pub l: f32,
    pub b: f32,
    pub r: f32,
    pub t: f32,
}
impl Rect {
    pub fn width(self) -> f32 {
        self.r - self.l
    }
    pub fn height(self) -> f32 {
        self.t - self.b
    }
    pub fn at(self, p: Point) -> Pair {
        let [x, y] = p.axes();
        [
            self.l + self.width() * x as f32 * 0.5,
            self.b + self.height() * y as f32 * 0.5,
        ]
    }
    pub fn intersect(self, o: Self) -> Self {
        let l = self.l.max(o.l);
        let b = self.b.max(o.b);
        Self {
            l,
            b,
            r: self.r.min(o.r).max(l),
            t: self.t.min(o.t).max(b),
        }
    }
    pub fn contains(self, x: f32, y: f32) -> bool {
        x >= self.l && x < self.r && y >= self.b && y < self.t
    }
}
#[derive(Default, Debug, Copy, Clone, PartialEq)]
#[cfg_attr(feature = "lua", derive(serde::Serialize))]
pub struct Solved {
    pub ui_size: Pair,
    pub rect: Rect,
    pub clip: Rect,
    pub scale: f32,
    pub alpha: f32,
    pub visible: bool,
    pub level: i32,
    pub strata: usize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[cfg_attr(feature = "lua", derive(serde::Serialize))]
pub enum Kind {
    Frame,
    Button,
    CheckButton,
    ItemButton,
    AuraButton,
    AuraContainer,
    EditBox,
    ScrollFrame,
    Slider,
    StatusBar,
    Cooldown,
    GameTooltip,
    Texture,
    FontString,
    Line,
}
impl Kind {
    pub fn region(self) -> bool {
        matches!(self, Self::Texture | Self::FontString | Self::Line)
    }
}
pub const STRATA: [&str; 9] = [
    "WORLD",
    "BACKGROUND",
    "LOW",
    "MEDIUM",
    "HIGH",
    "DIALOG",
    "FULLSCREEN",
    "FULLSCREEN_DIALOG",
    "TOOLTIP",
];
pub const LAYERS: [&str; 5] = ["BACKGROUND", "BORDER", "ARTWORK", "OVERLAY", "HIGHLIGHT"];
#[derive(Clone, Debug, PartialEq)]
pub struct Spec {
    pub size: Pair,
    pub scale: f64,
    pub ignore_parent_scale: bool,
    pub shown: bool,
    pub clip: bool,
    pub anchors: Vec<Anchor>,
    pub scroll_child: Option<NodeId>,
    pub scroll: Pair,
    pub fill: Option<NodeId>,
    pub range: [f32; 3],
    pub vertical: bool,
    pub reverse_fill: bool,
    pub atlas_size: Pair,
    pub text: Text,
}
impl Default for Spec {
    fn default() -> Self {
        Self {
            size: [0.; 2],
            scale: 1.,
            ignore_parent_scale: false,
            shown: true,
            clip: false,
            anchors: vec![],
            scroll_child: None,
            scroll: [0.; 2],
            fill: None,
            range: [0., 1., 0.],
            vertical: false,
            reverse_fill: false,
            atlas_size: [0.; 2],
            text: Text::default(),
        }
    }
}
impl Spec {
    pub fn point(&mut self, a: Anchor) {
        self.anchors.retain(|old| old.point != a.point);
        self.anchors.push(a);
    }
    pub fn all(&mut self, target: Option<NodeId>) {
        self.anchors = [Point::TopLeft, Point::BottomRight]
            .map(|p| Anchor::new(p, target, p, 0., 0.))
            .into();
    }
}
#[derive(Clone, Default)]
#[cfg_attr(feature = "lua", derive(serde::Serialize))]
pub struct Backdrop {
    pub bg: Option<String>,
    pub edge: Option<String>,
    pub insets: [f32; 4],
    pub thickness: f32,
    pub color: Color,
    pub border: Color,
}
#[derive(Clone, Default)]
#[cfg_attr(feature = "lua", derive(serde::Serialize))]
pub struct Paint {
    pub layer: usize,
    pub sub: i32,
    pub texture: Option<String>,
    pub solid: Option<Color>,
    pub tint: Color,
    pub rotation: f32,
    pub uv: Option<[Pair; 4]>,
    pub offsets: [Pair; 4],
    pub tile: [bool; 2],
    pub backdrop: Option<Backdrop>,
    pub thickness: f32,
    // The fingerprint resolves line and mask references to their paint inputs.
    #[cfg_attr(feature = "lua", serde(skip))]
    pub ends: [Option<Anchor>; 2],
    pub align: Pair,
    pub highlight: bool,
    pub mask_only: bool,
    #[cfg_attr(feature = "lua", serde(skip))]
    pub masks: Vec<NodeId>,
    pub desaturation: f32,
    pub add: bool,
    pub shadow: Color,
    pub shadow_offset: Pair,
    pub gradient: Option<(bool, Color, Color)>,
}
#[derive(Clone, Copy, PartialEq)]
pub struct Style {
    pub alpha: f32,
    pub ignore_alpha: bool,
    pub level: Option<i32>,
    pub strata: Option<usize>,
}
#[derive(Clone)]
pub struct Widget {
    pub(crate) children: Vec<NodeId>,
    pub(crate) style: Style,
    pub kind: Kind,
    pub name: Option<String>,
    pub(crate) parent: Option<NodeId>,
    pub(crate) spec: Spec,
    pub paint: Paint,
    pub mouse: bool,
    pub hit_insets: [f32; 4],
    pub protected: bool,
    pub(crate) solved: Solved,
    pub(crate) epoch: u64,
    pub(crate) visiting: bool,
    pub(crate) lines: Option<Rc<Lines>>,
}
impl Widget {
    pub fn spec(&self) -> &Spec {
        &self.spec
    }
    pub fn lines(&self) -> Option<&Lines> {
        self.lines.as_deref()
    }
    pub fn parent(&self) -> Option<NodeId> {
        self.parent
    }
    pub fn solved(&self) -> Solved {
        self.solved
    }
}
#[derive(Clone)]
#[cfg_attr(feature = "lua", derive(serde::Serialize, serde::Deserialize))]
pub struct Map {
    pub name: String,
    pub kind: u32,
    pub parent: u32,
    /// instance, then left, right, bottom, top: UiMapAssignment's region, float columns as the client holds them
    pub bounds: Option<(i32, [f32; 4])>,
}
#[derive(Clone, Default)]
pub struct World {
    pub maps: std::collections::BTreeMap<u32, Map>,
    pub position: (u32, f64, f64),
    pub hardware: bool,
    pub cursor: Pair,
    pub hover: Option<NodeId>,
    pub focus: Option<NodeId>,
}
pub struct Tree {
    pub(crate) nodes: SlotMap<NodeId, Widget>,
    pub(crate) root: NodeId,
    pub(crate) epoch: u64,
    pub(crate) complete: u64,
    #[cfg(feature = "lua")]
    fingerprint: Option<(u64, Option<NodeId>, String)>,
    pub fonts: Fonts,
    pub world: World,
    pub(crate) pixel_ratio: f32,
}
impl std::ops::Index<NodeId> for Tree {
    type Output = Widget;
    fn index(&self, id: NodeId) -> &Widget {
        &self.nodes[id]
    }
}
#[derive(Clone)]
pub struct TreeSnapshot {
    nodes: SlotMap<NodeId, Widget>,
    root: NodeId,
    epoch: u64,
    complete: u64,
    world: World,
    pixel_ratio: f32,
}
impl Tree {
    pub fn snapshot(&self) -> TreeSnapshot {
        let Self {
            nodes,
            root,
            epoch,
            complete,
            #[cfg(feature = "lua")]
            fingerprint: _,
            fonts: _,
            world,
            pixel_ratio,
        } = self;
        TreeSnapshot {
            nodes: nodes.clone(),
            root: *root,
            epoch: *epoch,
            complete: *complete,
            world: world.clone(),
            pixel_ratio: *pixel_ratio,
        }
    }
    pub fn restore(&mut self, snap: &TreeSnapshot) {
        self.invalidate_paint();
        self.nodes = snap.nodes.clone();
        self.root = snap.root;
        self.epoch = snap.epoch;
        self.complete = snap.complete;
        self.world = snap.world.clone();
        self.pixel_ratio = snap.pixel_ratio;
    }
    pub fn new(width: u32, height: u32, fonts: Fonts) -> Self {
        let mut t = Self {
            nodes: SlotMap::with_key(),
            pixel_ratio: 1.,
            root: NodeId::default(),
            epoch: 1,
            complete: 0,
            #[cfg(feature = "lua")]
            fingerprint: None,
            fonts,
            world: World {
                position: (1454, 0.50, 0.65),
                ..World::default()
            },
        };
        t.root = t.create(Kind::Frame, Some("UIParent".into()), None);
        t.nodes[t.root].spec.size = [width as f32, height as f32];
        t
    }
    pub fn display(&mut self, width: u32, height: u32, scale: f32, hidpi: bool) {
        self.pixel_ratio = if hidpi { height as f32 / 768. } else { 1. };
        self.epoch += 1;
        self.edit(self.root(), |r| {
            r.scale = scale.into();
            r.size = [width as f32, height as f32]
        });
    }
    pub fn root(&self) -> NodeId {
        self.root
    }
    pub fn widgets(&self) -> impl Iterator<Item = (NodeId, &Widget)> {
        self.nodes.iter()
    }
    /// Follow live parent and anchor links (docs/taint-model.md, FloatingChatFrame and CombatProbe 1A).
    pub fn is_protected(&self, id: NodeId) -> bool {
        if self[id].protected {
            return true;
        }
        let mut work: Vec<_> = self.widgets().filter_map(|(i, w)| w.protected.then_some(i)).collect();
        let mut seen = std::collections::HashSet::new();
        while let Some(i) = work.pop() {
            if i == id {
                return true;
            }
            if seen.insert(i) {
                let w = &self[i];
                work.extend(w.parent);
                work.extend(w.spec.anchors.iter().filter_map(|a| a.target));
            }
        }
        false
    }
    pub(crate) fn line_points(&self, w: &Widget, height: f32) -> Option<[Pair; 2]> {
        let [Some(a), Some(b)] = w.paint.ends else {
            return None;
        };
        Some([a, b].map(|a| {
            let [x, y] = self[a.target.or(w.parent).unwrap_or(self.root)]
                .solved
                .rect
                .at(a.relative);
            [
                x + a.offset[0] as f32 * w.solved.scale,
                height - y - a.offset[1] as f32 * w.solved.scale,
            ]
        }))
    }
    pub fn create(&mut self, kind: Kind, name: Option<String>, parent: Option<NodeId>) -> NodeId {
        self.complete = 0;
        let id = self.nodes.insert(Widget {
            children: vec![],
            style: Style {
                alpha: 1.,
                ignore_alpha: false,
                level: None,
                strata: None,
            },
            kind,
            name,
            parent,
            spec: Spec::default(),
            paint: Paint {
                layer: if kind == Kind::FontString { 3 } else { 2 },
                tint: [1.; 4],
                thickness: 1.,
                align: [0., 0.5],
                ..Paint::default()
            },
            mouse: matches!(
                kind,
                Kind::Button | Kind::CheckButton | Kind::ItemButton | Kind::AuraButton | Kind::EditBox
            ),
            hit_insets: [0.; 4],
            protected: false,
            solved: Solved::default(),
            epoch: 0,
            visiting: false,
            lines: None,
        });
        if let Some(p) = parent {
            self.nodes[p].children.push(id)
        }
        self.inherit(id);
        id
    }
    pub fn reparent(&mut self, id: NodeId, parent: Option<NodeId>) -> Result<(), &'static str> {
        if self[id].parent == parent {
            return Ok(());
        }
        if id == self.root {
            return Err("cannot reparent UIParent");
        }
        let mut cur = parent;
        while let Some(p) = cur {
            if p == id {
                return Err("cyclic parent");
            }
            cur = self[p].parent
        }
        if let Some(p) = self[id].parent {
            let w = &mut self.nodes[p];
            w.children.retain(|c| *c != id);
            if w.spec.scroll_child == Some(id) {
                w.spec.scroll_child = None
            }
            if w.spec.fill == Some(id) {
                w.spec.fill = None
            }
        }
        if let Some(p) = parent {
            self.nodes[p].children.push(id)
        }
        self.nodes[id].parent = parent;
        self.epoch += 1;
        self.inherit(id);
        Ok(())
    }
    pub fn style(&mut self, id: NodeId, f: impl FnOnce(&mut Style)) {
        let prev = self[id].style;
        f(&mut self.nodes[id].style);
        if prev != self[id].style {
            self.inherit(id)
        }
    }
    fn inherit(&mut self, id: NodeId) {
        self.invalidate_paint();
        let mut pending = vec![id];
        while let Some(i) = pending.pop() {
            let parent = self[i].parent.map(|p| self[p].solved);
            let n = &mut self.nodes[i];
            let v = n.style;
            n.solved.level = (parent.map_or(0, |p| p.level) + v.level.unwrap_or(1)).max(0);
            n.solved.strata = v.strata.or(parent.map(|p| p.strata)).unwrap_or(3);
            n.solved.alpha = if i == self.root {
                1.
            } else {
                (v.alpha
                    * if v.ignore_alpha {
                        1.
                    } else {
                        parent.map_or(1., |p| p.alpha)
                    })
                .clamp(0., 1.)
            };
            pending.extend_from_slice(&n.children);
        }
    }
    fn invalidate_paint(&mut self) {
        #[cfg(feature = "lua")]
        {
            self.fingerprint = None;
        }
    }
    // Layout advances the epoch. Style and paint changes invalidate directly.
    #[cfg(feature = "lua")]
    pub(crate) fn fingerprint(&mut self, compute: impl FnOnce(&Tree) -> String) -> String {
        if let Some((epoch, hover, value)) = &self.fingerprint
            && *epoch == self.epoch && *hover == self.world.hover
        {
            return value.clone();
        }
        self.solve();
        let value = compute(self);
        self.fingerprint = Some((self.epoch, self.world.hover, value.clone()));
        value
    }
    pub fn paint(&mut self, id: NodeId) -> &mut Paint {
        self.invalidate_paint();
        &mut self.nodes[id].paint
    }
    pub(crate) fn set<T: PartialEq>(
        &mut self,
        id: NodeId,
        field: impl FnOnce(&mut Spec) -> &mut T,
        v: T,
    ) -> bool {
        let w = &mut self.nodes[id];
        let slot = field(&mut w.spec);
        if *slot == v {
            return false;
        }
        *slot = v;
        self.epoch += 1;
        w.lines = None;
        true
    }
    pub fn edit(&mut self, id: NodeId, f: impl FnOnce(&mut Spec)) {
        let mut spec = self[id].spec.clone();
        f(&mut spec);
        self.set(id, |s| s, spec);
    }
    pub fn visible(&self, id: NodeId) -> bool {
        let mut cur = Some(id);
        while let Some(i) = cur {
            if !self[i].spec.shown {
                return false;
            }
            cur = self[i].parent
        }
        true
    }
}
