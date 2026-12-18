use super::*;
use image::Image;
use std::collections::BTreeSet;

static STORAGE: std::sync::LazyLock<wc_nav::casc::Storage> =
    std::sync::LazyLock::new(|| wc_nav::casc::Storage::open(None).unwrap());
fn texture(id: u32) -> Vec<u8> {
    STORAGE
        .read(id)
        .unwrap()
        .unwrap_or_else(|| panic!("CASC texture {id}"))
}

#[test]
fn assets() {
    #[derive(serde::Deserialize)]
    struct Index {
        manifest: BTreeMap<String, u32>,
        atlases: BTreeMap<String, serde::de::IgnoredAny>,
    }
    let cache = pack::cache_dir();
    let index: Index = serde_pickle::from_slice(
        &fs::read(cache.join(format!("db2_indexes_v2-{UI_BUILD_KEY}.pkl"))).unwrap(),
        Default::default(),
    )
    .unwrap();
    assert!(index.manifest.len() > 100000 && index.atlases.len() > 15000);
    let meta: V = serde_json::from_slice(
        &fs::read(cache.join(format!("ui_source_meta-{UI_BUILD_KEY}.json"))).unwrap(),
    )
    .unwrap();
    let fonts = &meta["font_objects"];
    assert!(fonts.as_object().unwrap().len() >= 100);
    let files = fs::read_dir(cache.join("fonts"))
        .unwrap()
        .map(|f| f.unwrap().file_name().to_string_lossy().to_lowercase())
        .collect::<BTreeSet<_>>();
    assert!(files.iter().filter(|n| n.ends_with(".ttf")).count() >= 4);
    for key in [
        r"GameFontNormal",
        r"GameFontNormalSmall",
        r"GameFontNormalLarge",
        r"GameFontHighlight",
        r"GameFontHighlightSmall",
        r"GameFontHighlightLarge",
        r"GameFontHighlightMed2",
        r"GameFontDisableSmall",
        r"ChatFontNormal",
        r"NumberFontNormal",
    ] {
        let name = fonts[key]["font"]
            .as_str()
            .unwrap()
            .rsplit(['\\', '/'])
            .next()
            .unwrap()
            .to_lowercase();
        assert!(files.contains(&name), "{key}: {name}");
    }
    let normal = &fonts["GameFontNormal"];
    assert!(
        normal["font"]
            .as_str()
            .unwrap()
            .to_uppercase()
            .contains("FRIZQT")
    );
    assert!(normal["height"].as_f64().unwrap() >= 11.);
    let c = &normal["color"];
    assert!(
        c[0].as_f64().unwrap() > 0.9
            && c[1].as_f64().unwrap() > 0.7
            && c[2].as_f64().unwrap() < 0.1
    );
    for i in 0..3 {
        assert_eq!(fonts["GameFontHighlight"]["color"][i].as_f64(), Some(1.));
    }
    session(&root(), &[], |s| {
        let mut art = Assets::default();
        for addon in ["WowCompanion", "WowCompanion_Window"] {
            for f in fs::read_dir(root().join(addon).join("Art")).unwrap() {
                let p = f.unwrap().path();
                if p.extension().is_some_and(|x| x == "tga") {
                    let key = format!(
                        r"Interface\AddOns\{addon}\Art\{}",
                        p.file_stem().unwrap().to_str().unwrap()
                    );
                    assert!(s.sim.assets().get(&key).is_some(), "{key}");
                }
            }
        }
        for path in [
            r"Interface\Tooltips\UI-Tooltip-Background",
            r"Interface\DialogFrame\UI-DialogBox-Background-Dark",
            r"Interface\DialogFrame\UI-DialogBox-Border",
            r"Interface\MoneyFrame\UI-GoldIcon",
            r"Interface\MoneyFrame\UI-SilverIcon",
            r"Interface\MoneyFrame\UI-CopperIcon",
            r"Interface\Icons\UI_Chat",
            r"Interface\Icons\INV_Misc_QuestionMark",
            r"Interface\Buttons\CheckButtonHilight",
            r"Interface\Common\spacer",
            r"Interface\Minimap\MinimapArrow",
            r"Interface\Minimap\UI-Minimap-Background",
            r"Interface\Minimap\MiniMap-TrackingBorder",
        ] {
            let id = index.manifest[&format!("{path}.blp").to_lowercase()];
            art.decode(&id.to_string(), &texture(id)).unwrap();
            assert!(art.get(&id.to_string()).is_some(), "{path} {id}");
        }
        let mut names = [
            r"CircleMask",
            r"FlightMaster",
            r"UI-QuestTracker-Secondary-Objective-Header",
            r"Waypoint-MapPin-Untracked",
            r"common-icon-backarrow",
            r"common-icon-checkmark",
            r"common-icon-forwardarrow",
            r"common-icon-redx",
            r"common-search-clearbutton",
            r"common-search-magnifyingglass",
            r"communities-icon-notification",
            r"uitools-icon-chevron-right",
            r"voicechat-icon-mic",
        ]
        .map(str::to_lowercase)
        .to_vec();
        for k in [
            r"PAD1",
            r"PAD2",
            r"PAD3",
            r"PAD4",
            r"PADLSHOULDER",
            r"PADRSHOULDER",
            r"PADLTRIGGER",
            r"PADRTRIGGER",
            r"DIRPADVERTICAL",
            r"DIRPADHORIZONTAL",
        ] {
            let v = s.lua(&format!(
                "return InputIconTextureSetUtility.GetNormalActiveInputIconButtonTexture('{k}')"
            ));
            let name = v.as_str().unwrap().to_lowercase();
            if k == "PAD1" {
                assert_eq!(name, "gamepad-ps-buttoncrox-normal");
            }
            names.push(name)
        }
        for name in names {
            assert!(index.atlases.contains_key(&name), "{name}");
            let pix = s
                .sim
                .assets()
                .get(&name)
                .unwrap_or_else(|| panic!("{name}"));
            assert!(pix.width() > 0 && pix.height() > 0);
        }
    })
}

struct Workbench<'a, 'b, 'c> {
    main: &'a mut Session<'b>,
    compare: &'a mut Session<'c>,
    changes: usize,
    rendered: usize,
    last: String,
}
impl Workbench<'_, '_, '_> {
    fn post(&mut self, op: &str, mut q: V) -> V {
        q["op"] = json!(op);
        self.main.do_op(q.clone());
        self.compare.do_op(q);
        self.changes += 1;
        self.state()
    }
    fn state(&mut self) -> V {
        let s = &mut self.main;
        let key = inspect::fingerprint(s.sim.tree_mut());
        if key != self.last {
            s.render(1, None, None).unwrap();
            self.rendered += 1;
            self.last = key;
        }
        s.clean();
        assert!(s.paint.missing.is_empty(), "{:?}", s.paint.missing);
        s.lua("return Live()")
    }
    fn frame(&mut self) -> Vec<[u8; 3]> {
        self.main
            .render(1, Some(0.), None)
            .unwrap()
            .1
            .unwrap()
            .pixels
    }
    fn go(&mut self, page: &str) -> V {
        self.post("goto", json!({"screen":page}))
    }
    fn pad(&mut self, button: &str) -> V {
        self.post("pad", json!({"button":button,"action":"press"}))
    }
    fn tick(&mut self, seconds: f64) -> V {
        self.post("advance", json!({"seconds":seconds}))
    }
    fn compendium(&mut self) {
        self.post("mode", json!({"mode":"controller"}));
        self.go("compendium:home");
        let home = self.frame();
        self.pad("DOWN");
        assert_eq!(self.pad("CROSS")["comp_top"], "list:zone:1454");
        assert!(self.frame() != home);
        assert_eq!(self.pad("CIRCLE")["comp_top"], "home");
        self.post("mode", json!({"mode":"mouse"}));
        self.go("compendium:home");
        let home = self.frame();
        self.post("mouse", json!({"action":"click","x":488,"y":201}));
        self.post("key", json!({"text":"Rugged"}));
        self.tick(0.3);
        let st = self.state();
        assert!(
            st["editbox_text"] == "Rugged"
                || st["comp_query"]
                    .as_str()
                    .unwrap()
                    .eq_ignore_ascii_case("rugged")
        );
        assert!(self.frame() != home);
        self.post("key", json!({"key":"Escape"}));
        self.post("mode", json!({"mode":"mouse"}));
        self.go("compendium:item");
        let item = self.frame();
        self.post("mouse", json!({"action":"move","x":436,"y":449}));
        self.post(
            "mouse",
            json!({"action":"wheel","x":436,"y":449,"delta":-1}),
        );
        assert!(self.frame() != item);
    }
    fn counter(&mut self) {
        self.post("mode", json!({"mode":"controller"}));
        self.go("counter:sell");
        self.tick(0.6);
        let sell = self.frame();
        assert_eq!(
            self.post(
                "pad",
                json!({"button":"CROSS","action":"press","hold_s":0.3})
            )["posted_count"],
            0
        );
        self.post("pad", json!({"button":"CROSS","action":"down"}));
        self.tick(0.45);
        assert!(self.frame() != sell);
        self.tick(0.5);
        assert!(
            self.post("pad", json!({"button":"CROSS","action":"up"}))["posted_count"]
                .as_u64()
                .unwrap()
                >= 1
        );
        self.go("counter:buy_item");
        assert!(self.frame() != sell);
        for (page, rows) in [("inbox", 4), ("send", 7), ("bids", 1), ("posts", 2)] {
            let st = self.go(&format!("counter:{page}"));
            assert_eq!(
                st["counter_id"],
                if page == "posts" { "yours" } else { page }
            );
            assert_eq!(st["counter_rows"], rows);
        }
    }
    fn panel(&mut self) {
        self.go("chat");
        let meters=self.main.lua("local f=WC.WindowStore.Built() local m=f.usageMeters return {f.modelBadge:IsVisible(),m.context,m.five,m.week}");
        assert_eq!(meters, json!([true, 79, 64, 82]));
        for screen in ["settings", "compendium:recipe"] {
            self.go(screen);
        }
        self.post("mode", json!({"mode":"controller"}));
        self.go("panel");
        let chat = self.frame();
        assert_eq!(self.pad("R2")["panel_focused"], true);
        let panel = self.frame();
        assert!(panel != chat);
        self.pad("TRIANGLE");
        assert_eq!(self.tick(0.25)["menu_open"], true);
        assert!(self.frame() != panel);
        self.pad("CIRCLE");
        assert_eq!(self.pad("L2")["panel_focused"], false);
        self.go("compendium:home");
        let normal = self.frame();
        self.post("combat", json!({"combat":true}));
        assert!(self.main.sim.tree().world.combat);
        assert!(self.frame() != normal);
        self.post("combat", json!({"combat":false}));
        for (size, w) in [("small", 560), ("medium", 760), ("large", 980)] {
            let st = self.post("size", json!({"size":size}));
            assert_eq!(st["win_w"], w);
            assert_eq!(self.main.do_op(json!({"op":"audit"}))["overlap_count"], 0);
        }
        self.post("size", json!({"size":"medium"}));
    }
    fn inspect(&mut self) {
        self.go("compendium:home");
        let insp = self.main.do_op(json!({"op":"inspect","x":640,"y":400}));
        assert!(insp["count"].as_u64().unwrap() > 0);
        for k in ["strata", "wow_rect"] {
            assert!(insp["stack"][0].get(k).is_some())
        }
        for (size, hidpi) in [([1920, 1080], true), ([1280, 800], false)] {
            self.post(
                "display",
                json!({"width":size[0],"height":size[1],"scale":1.,"hidpi":hidpi}),
            );
            assert_eq!([self.main.width, self.main.height], size);
            assert_eq!(
                self.main.lua("return {GetPhysicalScreenSize()}"),
                json!(size)
            );
            let tree = self.main.sim.tree();
            assert_eq!(
                tree[tree.root()].solved().scale,
                if hidpi { size[1] as f32 / 768. } else { 1. }
            );
            if hidpi {
                assert_eq!(self.main.do_op(json!({"op":"audit"}))["overlap_count"], 0);
            }
        }

        let chart = root().join("WowCompanion/Chart.lua");
        let before = self
            .main
            .lua("oldChart = WC.ChartLayout return debug.instructions()")
            .as_u64()
            .unwrap();
        self.main.sim.exec_file(&chart).unwrap();
        self.main
            .lua("assert(type(WC.ChartLayout)=='function' and WC.ChartLayout~=oldChart)");
        self.main.tick(0.05, 2).unwrap();
        assert!(
            self.main
                .lua("return debug.instructions()")
                .as_u64()
                .unwrap()
                > before
        );
        self.changes += 1;
        self.state();
        let once = self.rendered;
        assert!(once <= self.changes);
        self.state();
        assert_eq!(self.rendered, once);
        let path = Path::new(r"S:\wc-think\offline-ui-goal\proof\snapshots");
        fs::create_dir_all(path).unwrap();
        let tmp = Temp::create(path, "workbench").unwrap();
        let p = tmp.0.join("snapshot.png");
        self.main.render(1, Some(0.), Some(&p)).unwrap();
        assert!(p.is_file() && p.starts_with(path));
        let compare = tmp.0.join("compare.png");
        self.compare.render(1, None, Some(&compare)).unwrap();
        self.main.render(1, None, None).unwrap();
        let current = Image::from_rgba(&self.main.paint.frame(None));
        let other = Image::read(&compare).unwrap();
        let (_, heat) = current.diff(&other);
        let diff = tmp.0.join("diff.png");
        image::sheet(&diff, 1, &[("Difference".into(), Some(&heat))]).unwrap();
        let bytes = fs::read(compare).unwrap();
        let diff = fs::read(diff).unwrap();
        assert!(bytes.len() > 1000 && diff.len() > 1000 && bytes != diff);
        self.state();
        self.compare.clean();
        assert!(self.main.paint.missing.is_empty());
    }
}
#[test]
fn live() {
    let mut pack = pack::Pack::load(&root(), &[]).unwrap();
    for id in [133604, 134355] {
        pack.texture(id, &texture(id)).unwrap();
    }
    prepared(&pack, |main| {
        prepared(&pack, |compare| {
            let mut app = Workbench {
                main,
                compare,
                changes: 0,
                rendered: 0,
                last: String::new(),
            };
            app.post("boot", json!({"fixtures":pack.fixtures()}));
            app.post("size", json!({"size":"medium"}));
            app.compendium();
            app.counter();
            app.panel();
            app.inspect()
        })
    })
}
