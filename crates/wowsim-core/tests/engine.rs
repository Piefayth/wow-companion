#[macro_use]
extern crate wc_tickets;

use wowsim_core::{
    assets::Assets,
    render::Renderer,
    text::{Fonts, Ink, Text},
    tree::{
        Anchor,
        Kind::*,
        Point::{self, *},
        Rect, Tree,
    },
};

fn fonts() -> Fonts {
    static FONT: std::sync::OnceLock<ab_glyph::FontArc> = std::sync::OnceLock::new();
    let font = FONT.get_or_init(|| {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../addon/WowCompanion_Fonts/Fonts/BarlowSemiCondensed.ttf");
        ab_glyph::FontArc::try_from_vec(wowsim_core::record::read_addon(&path).unwrap()).unwrap()
    });
    Fonts::new(font.clone())
}
fn scene() -> Tree {
    Tree::new(200, 120, fonts())
}
fn rect(l: f32, b: f32, r: f32, t: f32) -> Rect {
    Rect { l, b, r, t }
}

#[test]
fn all_point_pairs_scale_offsets_in_the_child_coordinate_system() {
    let mut t = scene();
    let root = t.root();
    t.edit(root, |w| w.scale = 1.5);
    let id = t.create(Frame, None, Some(root));
    for (i, a) in Point::ALL.into_iter().enumerate() {
        for (j, b) in Point::ALL.into_iter().enumerate() {
            t.edit(id, |w| {
                w.size = [20., 10.];
                w.scale = 2.;
                w.anchors = vec![Anchor::new(a, None, b, 5., -1.)]
            });
            let x = (j % 3) as f32 * 100. + 15. - (i % 3) as f32 * 30.;
            let y = (j / 3) as f32 * 60. - 3. - (i / 3) as f32 * 15.;
            assert_eq!(
                t.geometry(id).rect,
                rect(x, y, x + 60., y + 30.),
                "{a:?} {b:?}"
            );
        }
    }
}
#[test]
fn explicit_edges_win_and_reversed_edges_collapse() {
    let mut t = scene();
    let id = t.create(Button, None, Some(t.root()));
    t.edit(id, |w| {
        w.size = [1., 36.];
        w.point(Anchor::new(TopLeft, None, TopLeft, 5., -7.));
        w.point(Anchor::new(Right, None, Right, -3., 0.))
    });
    assert_eq!(t.geometry(id).rect, rect(5., 77., 197., 113.));
    t.edit(id, |w| w.point(Anchor::new(Right, None, Left, -20., 0.)));
    assert_eq!(t[id].spec().anchors.len(), 2);
    assert_eq!(t.geometry(id).rect, rect(5., 77., 5., 113.));
    t.edit(id, |w| w.all(None));
    assert_eq!(t.geometry(id).rect, rect(0., 0., 200., 120.));
}
#[test]
fn later_siblings_and_cycles_have_a_finite_parent_fallback() {
    let mut t = scene();
    let root = t.root();
    let a = t.create(Frame, None, Some(root));
    let b = t.create(Frame, None, Some(root));
    t.edit(a, |n| n.all(Some(b)));
    t.edit(b, |n| {
        n.size = [22., 16.];
        n.point(Anchor::new(Center, None, Center, 1., 0.))
    });
    assert!(t.solve());
    assert_eq!(t[a].solved().rect, rect(90., 52., 112., 68.));
    t.edit(b, |n| n.all(Some(a)));
    assert!(t.solve());
    assert_eq!(t[a].solved().rect, t[root].solved().rect);
    assert!(t.reparent(root, Some(a)).is_err());
    assert!(t.reparent(a, Some(a)).is_err());
}
#[test]
fn scrolling_nested_clips_and_hit_testing() {
    let mut t = scene();
    let root = t.root();
    let f = t.create(ScrollFrame, None, Some(root));
    let c = t.create(Button, None, Some(f));
    t.edit(f, |n| {
        n.size = [80., 40.];
        n.scale = 2.;
        n.scroll = [3., 7.];
        n.scroll_child = Some(c);
        n.point(Anchor::new(Center, None, Center, 0., 0.))
    });
    t.edit(c, |n| n.size[1] = 80.);
    let s = t.geometry(c);
    assert_eq!(s.rect, rect(14., -46., 174., 114.));
    assert_eq!(s.clip, rect(20., 20., 180., 100.));
    assert_eq!(t.hit(15., 36.), None);
    assert_eq!(t.hit(21., 36.), Some(c));
    let nested = t.create(Frame, None, Some(c));
    t.edit(nested, |n| {
        n.clip = true;
        n.size = [5., 5.]
    });
    assert_eq!(t.geometry(nested).clip, rect(20., 20., 24., 20.));
    t.reparent(c, Some(root)).unwrap();
    assert_eq!(t[f].spec().scroll_child, None);
}
#[test]
fn status_fill_follows_range_and_orientation() {
    let mut t = scene();
    let root = t.root();
    let bar = t.create(StatusBar, None, Some(root));
    let fill = t.create(Texture, None, Some(bar));
    t.edit(bar, |n| {
        n.all(None);
        n.fill = Some(fill);
        n.range = [2., 6., 3.]
    });
    assert_eq!(t.geometry(fill).rect, rect(0., 0., 50., 120.));
    t.edit(bar, |n| n.vertical = true);
    assert_eq!(t.geometry(fill).rect, rect(0., 0., 200., 30.));
    t.edit(bar, |n| n.range[2] = 99.);
    assert_eq!(t.geometry(fill).rect, t[root].solved().rect);
    for range in [[1., 1., 2.], [1., 2., 0.]] {
        t.edit(bar, |n| n.range = range);
        assert!(!t.geometry(fill).visible)
    }
}
#[test]
fn visibility_order_alpha_and_no_op_edits() {
    let mut t = scene();
    let p = t.create(Frame, None, Some(t.root()));
    let c = t.create(Texture, None, Some(p));
    assert!(!t.geometry(c).visible);
    t.edit(c, |n| {
        n.all(None);
        n.size = [10., 10.]
    });
    assert!(t.solve());
    t.edit(c, |n| n.size = [10., 10.]);
    t.paint(c).tint = [0.; 4];
    t.style(c, |s| s.alpha = 0.5);
    t.style(p, |s| {
        s.alpha = 0.4;
        s.level = Some(11);
        s.strata = Some(5)
    });
    let s = t[c].solved();
    assert_eq!((s.alpha, s.strata, s.level), (0.2, 5, 13));
    t.style(c, |s| s.ignore_alpha = true);
    assert_eq!(t[c].solved().alpha, 0.5);
    assert!(!t.solve());
    t.edit(p, |n| n.shown = false);
    assert!(t.solve());
    assert!(!t[c].solved().visible);
    t.edit(p, |n| n.shown = true);
    assert!(t.geometry(c).visible);
}
#[test]
fn intrinsic_regions_and_wrapping_use_solved_width() {
    let mut t = scene();
    let root = t.root();
    let id = t.create(FontString, None, Some(root));
    assert!(!t.geometry(id).visible);
    t.edit(id, |w| {
        w.text.value = "word word".into();
        w.text.spacing = 2.;
        w.point(Anchor::new(TopLeft, None, TopLeft, 0., 0.))
    });
    let natural = t.geometry(id).rect;
    assert_eq!(natural.height(), 12.);
    let width = natural.width() / 2.;
    t.edit(id, |w| w.point(Anchor::new(Right, None, Left, width, 0.)));
    assert_eq!(t.geometry(id).rect, rect(0., 94., width, 120.));
    t.edit(id, |w| w.text.max_lines = 1);
    assert_eq!(t.geometry(id).rect.height(), 12.);
    t.edit(id, |w| w.text.value.clear());
    assert_eq!(t.geometry(id).rect.height(), 12.);
    let icon = t.create(Texture, None, Some(root));
    t.edit(icon, |w| {
        w.atlas_size = [5., 8.];
        w.point(Anchor::new(BottomRight, None, BottomRight, 0., 0.))
    });
    assert_eq!(t.geometry(icon).rect, rect(195., 0., 200., 8.));
}
#[test]
fn inline_image_scale_offset_crop_and_tint() {
    let text = Text {
        value: "|Ticon:8:12:2:-1:64:32:16:48:0:16:255:0:51|t".into(),
        ..Text::default()
    };
    let lines = fonts().shape(&text, 2., 0.);
    let p = &lines.rows[0].pieces[0];
    assert_eq!((lines.width, p.height), (28., 16.));
    assert_eq!(p.color, Some([1., 0., 0.2, 1.]));
    let Ink::Image(_, offset, Some(uv)) = &p.ink else {
        panic!()
    };
    assert_eq!(*offset, [4., -2.]);
    assert_eq!(*uv, [[0.25, 0.], [0.25, 0.5], [0.75, 0.], [0.75, 0.5]]);
}

#[test]
fn markup_preserves_colors_icons_links_and_hard_breaks() {
    let mut f = fonts();
    let mut t = Text {
        value: "|cffff0000A|r||B|n|Ticon:15:20|t|A:atlas:8:9|a|Hitem:1|hX|h".into(),
        ..Default::default()
    };
    let l = f.shape(&t, 2., 0.);
    assert_eq!(l.rows.len(), 2);
    assert_eq!(l.height, 54.);
    let p = &l.rows[0].pieces;
    assert_eq!(p.len(), 3);
    assert_eq!(p[0].color, Some([1., 0., 0., 1.]));
    assert_eq!(p[1].color, None);
    let p = &l.rows[1].pieces;
    assert_eq!(p[0].width, 40.);
    assert!(matches!(&p[1].ink,Ink::Image(k,_,_) if k=="atlas"));
    assert_eq!(p.len(), 3);
    assert_eq!(p[2].link.as_deref(), Some("item:1"));
    t.value = "abcdefghij".into();
    t.split = true;
    assert!(f.shape(&t, 1., 18.).rows.len() > 1);
    t.wrap = false;
    assert!(f.shape(&t, 1., 18.).truncated);
}
#[test]
fn compositing_is_clipped_sorted_and_repaints_pixels() {
    let mut t = scene();
    let r = t.root();
    let f = t.create(Frame, None, Some(r));
    t.edit(f, |n| {
        n.clip = true;
        n.size = [100., 60.]
    });
    for (layer, c) in [
        (3, [1., 0., 0., 1.]),
        (0, [0., 0., 1., 1.]),
        (4, [0., 1., 0., 1.]),
    ] {
        let i = t.create(Texture, None, Some(f));
        t.edit(i, |n| n.all(Some(r)));
        t.paint(i).layer = layer;
        t.paint(i).solid = Some(c);
    }
    t.solve();
    let a = Assets::default();
    let mut renderer = Renderer::new(&a, 200, 120);
    let rgba = renderer.render(&t);
    assert_eq!(&rgba[..4], &[14, 15, 18, 255]);
    assert_eq!(&rgba[80000..80004], &[255, 0, 0, 255]);
    t.paint(f).highlight = true;
    assert_eq!(&renderer.render(&t)[80000..80004], &[0, 255, 0, 255]);
    let mut png = vec![];
    wowsim_core::render::png(&renderer.frame(None), &mut png).unwrap();
    let mut copy = Assets::default();
    copy.decode("image", &png).unwrap();
    assert_eq!(copy.get("IMAGE").unwrap().data(), renderer.rgba());
}
#[test]
fn raw_and_rle_tga_and_blp_blocks() {
    let mut a = Assets::default();
    let mut data = vec![0; 18];
    data[2] = 2;
    data[12] = 1;
    data[14] = 1;
    data[16] = 32;
    data.extend([0, 0, 255, 255]);
    a.decode("red", &data).unwrap();
    assert_eq!(a.get("red").unwrap().data(), [255, 0, 0, 255]);
    data[2] = 10;
    data[12] = 2;
    data.insert(18, 129);
    a.decode("pair", &data).unwrap();
    assert_eq!(a.get("pair").unwrap().data(), [255, 0, 0, 255].repeat(2));
    let mut data = vec![0; 96];
    data[..4].copy_from_slice(b"BLP2");
    data[8] = 2;
    data[12] = 4;
    data[16] = 4;
    data[20] = 88;
    data[84] = 8;
    data[89] = 248;
    a.decode("block", &data).unwrap();
    assert_eq!(a.get("block").unwrap().data(), [255, 0, 0, 255].repeat(16));
    assert!(a.decode("bad", &data[..95]).is_err());
}
#[test]
fn degenerate_text_scale_canvas_and_line_coords_do_not_panic() {
    let mut f = fonts();
    let mut text = Text {
        value: "Hello".into(),
        ..Default::default()
    };
    for bad in [0., -1., f32::NAN, f32::INFINITY] {
        text.scale = bad;
        let lines = f.shape(&text, 1., 100.);
        assert!(lines.rows.is_empty());
        assert_eq!((lines.width, lines.height, lines.baseline), (0., 0., 0.));
    }
    let mut t = scene();
    let root = t.root();
    let line = t.create(Line, None, Some(root));
    t.paint(line).ends = [
        Some(Anchor::new(Center, Some(root), Center, f32::NAN, 0.)),
        Some(Anchor::new(Center, Some(root), Center, f32::INFINITY, 0.)),
    ];
    t.solve();
    let assets = Assets::default();
    let mut tiny = Renderer::new(&assets, 0, 0);
    assert_eq!(tiny.render(&t).len(), 4);
    let mut normal = Renderer::new(&assets, 200, 120);
    assert_eq!(normal.render(&t).len(), 200 * 120 * 4);
}
