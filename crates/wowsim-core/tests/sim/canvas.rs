use super::*;
use image::Image;

#[test]
fn chart_reload() {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"probe","per_ms":1 << 17}));
        s.do_op(json!({"op":"boot","fixtures":s.pack.fixtures()}));
        s.do_op(json!({"op":"goto","screen":"compendium:home"}));
        let before = number(&s.lua("return debug.instructions()"));
        s.sim
            .exec_file_named(
                &root().join("WowCompanion/Chart.lua"),
                "@WowCompanion/Chart.lua",
            )
            .unwrap();
        s.tick(0.05, 2).unwrap();
        let instructions = number(&s.lua("return debug.instructions()")) - before;
        assert!(instructions > 0.);
        println!("chart_reload_instructions={instructions}");
        s.clean();
    })
}

fn canvas(w: u32, h: u32, f: impl FnOnce(&mut Session)) {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"display","width":w,"height":h}));
        s.lua(
            r#"bg=UIParent:CreateTexture(nil,"BACKGROUND")
bg:SetColorTexture(0,0,0,1)
bg:SetAllPoints()"#,
        );
        f(s)
    });
}
fn paint(s: &mut Session) -> Image {
    s.sim.tree_mut().solve();
    s.paint.render(s.sim.tree());
    Image::from_rgba(&s.paint.frame(None))
}
fn region(s: &mut Session, name: &str) -> V {
    s.do_op(json!({"op":"region","name":name}))
}
fn number(v: &V) -> f64 {
    v.as_f64().unwrap()
}
fn near(v: &V, n: f64, e: f64) {
    assert!((number(v) - n).abs() <= e, "{v} vs {n}")
}
fn rect(v: &V) -> [f64; 4] {
    std::array::from_fn(|i| number(&v[i]))
}
#[test]
fn anchors() {
    canvas(1000, 800, |s| {
        s.lua(include_str!("canvas/anchors.lua"));
        for (name, want) in [
            ("box", [200, 150, 600, 500]),
            ("stretch", [212, 172, 572, 460]),
            ("fill", [212, 172, 572, 460]),
            ("hbar", [210, 385, 570, 30]),
            ("sib2", [305, 600, 60, 40]),
        ] {
            assert_eq!(
                rect(&s.lua(&format!("return {{{name}:GetRect()}}"))),
                want.map(f64::from)
            );
        }
        for (r, y) in [("TOP", 630.), ("", 390.), ("BOTTOM", 150.)] {
            for (c, x) in [("LEFT", 200.), ("", 480.), ("RIGHT", 760.)] {
                let mut p = format!("{r}{c}");
                if p.is_empty() {
                    p.push_str("CENTER")
                }
                assert_eq!(
                    rect(&s.lua(&format!("return {{kids.{p}:GetRect()}}"))),
                    [x, y, 40., 20.]
                );
            }
        }
    })
}
#[test]
fn scale_scroll_clip_and_size_cycle() {
    canvas(1200, 800, |s| {
        s.lua(include_str!("canvas/scroll.lua"));
        s.frames(1);
        s.lua("assert(row:GetTop()==630 and sf:GetVerticalScrollRange()==640 and sizeFires>=1 and sizeFires<=4) sf:SetVerticalScroll(120)");
        s.frames(1);
        s.lua("assert(row:GetTop()==750)");
        assert_eq!(
            rect(&region(s, "row")["clip_rect"]),
            [110., 420., 490., 680.]
        );
        s.lua("assert(scaledChild:GetEffectiveScale()==.25) osc:SetScript('OnSizeChanged',nil) assert(sizeFires<=8)");
    })
}
#[test]
fn markup_and_wrapping() {
    canvas(1000, 800, |s| {
        s.lua(include_str!("canvas/markup.lua"));
    })
}
#[test]
fn layout_audit() {
    canvas(800, 600, |s| {
        s.lua(include_str!("canvas/audit.lua"));
        let a = s.do_op(json!({"op":"audit"}));
        assert_eq!(a["overlap_count"], 0);
        assert_eq!(a["overflow_count"], 0);
        s.lua("b:ClearAllPoints() b:SetPoint('TOPLEFT',panel,'TOPLEFT',15,-12)");
        assert_eq!(s.do_op(json!({"op":"audit"}))["overlap_count"], 1);
    })
}
#[test]
fn hits() {
    canvas(800, 600, |s| {
        s.lua(include_str!("canvas/hits.lua"));
        fn click(s: &mut Session, x: i32, y: i32) -> V {
            s.do_op(json!({"op":"mouse","action":"click","x":x,"y":y}));
            s.lua("return LOG")
        }
        let has = |v: &V, k: &str| v.as_array().unwrap().contains(&json!(k));
        let log = click(s, 150, 150);
        assert!(has(&log, "enter:high") && has(&log, "click:high") && !has(&log, "click:low"));
        let log = click(s, 110, 110);
        assert!(has(&log, "leave:high") && has(&log, "enter:low") && has(&log, "click:low"));
        assert!(s.do_op(json!({"op":"hit","x":305,"y":105})).is_null());
        assert!(has(&click(s, 350, 150), "click:inset"));
        assert!(s.do_op(json!({"op":"hit","x":550,"y":240})).is_null());
        s.lua("sf:SetVerticalScroll(100)");
        assert!(has(&click(s, 550, 145), "click:scRow"));
    })
}
#[test]
fn compositor() {
    canvas(240, 160, |s| {
        s.lua(include_str!("canvas/blend.lua"));
        let img = paint(s);
        let p = |x: usize, y: usize| img.pixels[y * img.w + x];
        assert_eq!(p(15, 15), [255, 0, 0]);
        assert_eq!(p(25, 25), [0, 0, 255]);
        assert!((118..=138).contains(&p(80, 25)[0]));
        assert_eq!(p(120, 25), [255; 3]);
        assert!(matches!(p(170, 25), [195..=212, 120..=136, 0]));
        assert_eq!(p(30, 100), [0, 255, 0]);
        assert_eq!(p(70, 100), [0; 3]);
        assert!((80..120).any(|y| (120..160).any(|x| p(x, y) != [0; 3])));
    });
    canvas(240, 160, |s| {
        s.lua(include_str!("canvas/layers.lua"));
        let img = paint(s);
        let p = |x: usize, y: usize| img.pixels[y * img.w + x];
        assert_eq!(p(25, 25), [0, 0, 255]);
        assert!(matches!(p(75, 25), [122..=134, 58..=70, 58..=70]));
        assert!(p(120, 30)[1] > 200 && p(101, 11)[1] < 20);
        assert!(
            (10..40)
                .filter(|&y| (150..180).any(|x| p(x, y)[0] > 150))
                .count()
                >= 15
        );
        assert_eq!(p(25, 85), [0; 3]);
    });
    canvas(140, 50, |s| {
        s.lua(
            r#"label=UIParent:CreateFontString()
label:SetFont("Fonts\\FRIZQT__.TTF",20,"")
label:SetTextColor(1,1,1)
label:SetPoint("TOPLEFT",11,-11)
label:SetText("Home")
label:SetShadowColor(0,0,0,0)
label:SetAlpha(.9)"#,
        );
        let shadow = paint(s);
        s.lua(
            r#"label:SetPoint("TOPLEFT",10,-10)
label:SetAlpha(1)
label:SetShadowOffset(1,-1)
label:SetShadowColor(1,1,1,.9)"#,
        );
        let combined = paint(s);
        assert!(shadow.pixels.iter().any(|p| p[0] > 150));
        assert!(
            shadow
                .pixels
                .iter()
                .zip(combined.pixels)
                .all(|(a, b)| a[0].saturating_sub(b[0]) <= 3)
        );
    });
}
#[test]
fn font_parity() {
    canvas(220, 60, |s| {
        s.lua(include_str!("canvas/label.lua"));
        s.lua(include_str!("canvas/faces.lua"));
        let info = region(s, "symbols");
        assert!(info["faces"].as_array().unwrap().len() >= 2);
        near(&info["baseline"], 12.8, 0.16);
        let img = paint(s);
        let bottom = |x: usize| {
            (0usize..34)
                .rfind(|&y| {
                    img.pixels[y * 220 + x..y * 220 + x + 90]
                        .iter()
                        .any(|p| p[0] > 40)
                })
                .unwrap()
        };
        assert!(bottom(10).abs_diff(bottom(110)) <= 1);
        assert!(img.pixels[35 * 220..].iter().any(|p| p[0] > 0));
    });
    canvas(140, 50, |s| {
        s.lua(include_str!("canvas/label.lua"));
        s.lua(include_str!("canvas/wrap.lua"));
        fn samples(s: &mut Session, flag: &str) -> Vec<u8> {
            s.lua(&format!(
                "if ink then ink:Hide() end ink=label('Orgrimmar',10,10,16,'{flag}')"
            ));
            paint(s).pixels.into_iter().map(|p| p[0]).collect()
        }
        let unique = |mut v: Vec<u8>| {
            v.sort_unstable();
            v.dedup();
            v
        };
        assert_eq!(unique(samples(s, "MONOCHROME")), [0, 255]);
        assert!(unique(samples(s, "")).len() > 4);
        s.lua("bg:SetColorTexture(.5,.5,.5,1)");
        let [thick, outline, plain] = ["THICKOUTLINE", "OUTLINE", ""].map(|flag| {
            let v = samples(s, flag);
            v.iter().filter(|p| p.abs_diff(v[0]) > 10).count()
        });
        assert!(thick > outline && outline > plain);
    });
}
#[test]
fn hidpi() {
    canvas(3840, 2160, |s| {
        s.do_op(json!({"op":"display","width":3840,"height":2160,"scale":0.71,"hidpi":true}));
        s.lua(include_str!("canvas/hidpi.lua"));
        for f in ["UIParent", "win"] {
            near(
                &s.lua(&format!("return {f}:GetEffectiveScale()")),
                0.71,
                1e-4,
            );
        }
        let scale = 0.71 * 2160. / 768.;
        for (i, w) in [(2, 760.), (3, 520.)] {
            near(&s.lua("return {win:GetRect()}")[i], w, 0.05);
            near(&region(s, "win")["wow_rect"][i], w * scale, 0.5);
        }
        near(
            &s.lua("return wLua"),
            number(&region(s, "fs")["wow_rect"][2]) / scale,
            0.15,
        );
        let img = paint(s);
        assert_eq!((img.w, img.h), (3840, 2160));
        let [l, t, r, b] = rect(&region(s, "line")["screen_box"]).map(|x| x as usize);
        let lit = (t - 2..b + 3)
            .filter(|&y| (l + 10..r - 10).any(|x| img.pixels[y * 3840 + x][0] > 150))
            .count();
        assert!((1..=2).contains(&lit));
        let [l, t, r, b] = rect(&region(s, "btn")["screen_box"]);
        s.do_op(json!({"op":"mouse","action":"click","x":(l+r)/2.,"y":(t+b)/2.}));
        s.lua("assert(CLICKED==1)");
        let xy = s.lua("return {GetCursorPosition()}");
        let [x, y, w, h] = rect(&s.lua("return {btn:GetRect()}"));
        near(&xy[0], (x + w / 2.) * 0.71, 0.355);
        near(&xy[1], (y + h / 2.) * 0.71, 0.355);
    });
}
#[test]
fn status_bar_and_draw_layers() {
    canvas(640, 480, |s| {
        s.lua(include_str!("canvas/bars.lua"));
        let img = paint(s);
        let p = |x: usize, y: usize| img.pixels[y * 640 + x];
        s.lua(include_str!("canvas/fill.lua"));
        assert_eq!(region(s, "emptyFill")["visible"], false);
        assert!(p(80, 50)[1] > 180 && p(80, 50)[0] < 80);
        assert!(p(140, 50)[0] > 220 && p(140, 50)[1] > 200);
        assert_eq!(p(200, 50), [0; 3]);
        assert!(matches!(p(60, 140), [255, _, 0]));
        assert!(matches!(p(100, 140), [_, 255, 0]));
        s.lua(
            r#"ts = UIParent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
ts:SetText("Compendium")
wFull = ts:GetUnboundedStringWidth()
ts:SetTextScale(0.75)
wScaled = ts:GetUnboundedStringWidth()"#,
        );
        near(&s.lua("return wScaled/wFull"), 0.75, 0.05);
        s.lua(
            r#"dlg = CreateFrame("Frame", "TestGlowDlg", UIParent, "GamepadBaseDialogTemplate")
dlg:SetFrameLevel(20)
glowLvl = dlg.FrameGlow:GetFrameLevel()"#,
        );
        s.lua("assert(glowLvl==19)");
    })
}
