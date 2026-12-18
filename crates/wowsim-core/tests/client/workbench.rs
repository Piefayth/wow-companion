use super::*;
use std::{
    io::{Read, Write},
    net::TcpStream,
    time::Duration,
};

#[test]
fn assets() {
    client(|py| {
        let store = py
            .import("wowsim.pack_assets")?
            .getattr("AssetStore")?
            .call0()?;
        let audit = store.call_method0("audit_companion_assets")?;
        assert!(audit.get_item("total_missing")?.eq(0)?, "{audit}");
        for (key, n) in [
            ("extracted_ttf_count", 4),
            ("font_objects_total", 100),
            ("manifest_entries", 100001),
            ("atlas_entries", 15001),
        ] {
            assert!(audit.get_item(key)?.ge(n)?, "{audit}");
        }
        let normal = store.call_method1("get_font_spec", ("GameFontNormal",))?;
        assert!(
            normal
                .getattr("font")?
                .extract::<String>()?
                .to_uppercase()
                .contains("FRIZQT")
        );
        assert!(normal.getattr("height")?.ge(11.)?);
        let color = normal.getattr("color")?.extract::<Vec<f64>>()?;
        assert!(color[0] > 0.9 && color[1] > 0.7 && color[2] < 0.1);
        let light = store.call_method1("get_font_spec", ("GameFontHighlight",))?;
        assert_eq!(
            &light.getattr("color")?.extract::<Vec<f64>>()?[..3],
            &[1.; 3]
        );
        let cross = store.call_method1("get_gamepad_atlas", ("PAD1", "Shapes"))?;
        assert!(cross.eq("gamepad-ps-buttoncrox-normal")?);
        let pair = store.call_method1("load_atlas_image", (cross,))?;
        assert!(!pair.get_item(1)?.is_none());
        let (w, h): (u32, u32) = pair.get_item(0)?.getattr("size")?.extract()?;
        assert!(w > 0 && h > 0);
        Ok(())
    })
}

struct Server<'py> {
    app: Obj<'py>,
    server: Obj<'py>,
    port: u16,
}
impl Drop for Server<'_> {
    fn drop(&mut self) {
        let _ = self.app.call_method0("stop");
        let _ = self.server.call_method0("shutdown");
        let _ = self.server.call_method0("server_close");
    }
}
impl Server<'_> {
    fn request(&self, route: &str, body: Option<V>) -> Vec<u8> {
        let port = self.port;
        self.app.py().detach(move || {
            let mut conn = TcpStream::connect(("127.0.0.1", port)).unwrap();
            conn.set_read_timeout(Some(Duration::from_secs(15))).unwrap();
            let method = if body.is_some() { "POST" } else { "GET" };
            let data = body.map(|v| v.to_string()).unwrap_or_default();
            write!(
                conn,
                "{method} {route} HTTP/1.0\r\nHost: localhost\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{data}",
                data.len()
            ).unwrap();
            let mut bytes = Vec::new();
            conn.read_to_end(&mut bytes).unwrap();
            let start = bytes.windows(4).position(|w| w == b"\r\n\r\n").unwrap() + 4;
            assert!(bytes.starts_with(b"HTTP/1.0 200"), "{route}: {}", String::from_utf8_lossy(&bytes));
            bytes.split_off(start)
        })
    }
    fn post(&self, op: &str, v: V) -> V {
        serde_json::from_slice(&self.request(&format!("/api/{op}"), Some(v))).unwrap()
    }
    fn state(&self) -> V {
        serde_json::from_slice(&self.request("/api/state", None)).unwrap()
    }
    fn frame(&self) -> Vec<u8> {
        self.request("/api/frame?crop=1", None)
    }
    fn go(&self, page: &str) -> V {
        self.post("goto", json!({"screen":page}))
    }
    fn pad(&self, button: &str) -> V {
        self.post("pad", json!({"button":button,"action":"press"}))
    }
    fn tick(&self, seconds: f64) -> V {
        self.post("tick", json!({"seconds":seconds}))
    }
    fn compendium(&self) {
        self.post("mode", json!({"mode":"controller"}));
        self.go("compendium:home");
        let home = self.frame();
        self.pad("DOWN");
        assert_eq!(self.pad("CROSS")["live"]["comp_top"], "list:zone:1454");
        assert!(self.frame() != home);
        assert_eq!(self.pad("CIRCLE")["live"]["comp_top"], "home");
        self.post("mode", json!({"mode":"mouse"}));
        self.go("compendium:home");
        let home = self.frame();
        self.post("mouse", json!({"action":"click","x":488,"y":201}));
        self.post("key", json!({"text":"Rugged"}));
        self.tick(0.3);
        let st = self.state();
        assert!(
            st["live"]["editbox_text"] == "Rugged"
                || st["live"]["comp_query"]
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
    fn counter(&self) {
        self.post("mode", json!({"mode":"controller"}));
        self.go("counter:sell");
        self.tick(0.6);
        let sell = self.frame();
        assert_eq!(
            self.post(
                "pad",
                json!({"button":"CROSS","action":"press","hold_s":0.3})
            )["live"]["posted_count"],
            0
        );
        self.post("pad", json!({"button":"CROSS","action":"down"}));
        self.tick(0.45);
        assert!(self.frame() != sell);
        self.tick(0.5);
        assert!(
            self.post("pad", json!({"button":"CROSS","action":"up"}))["live"]["posted_count"]
                .as_u64()
                .unwrap()
                >= 1
        );
        self.go("counter:buy_item");
        assert!(self.frame() != sell);
        for (page, rows) in [("inbox", 4), ("send", 7), ("bids", 1), ("posts", 2)] {
            let st = self.go(&format!("counter:{page}"));
            assert_eq!(
                st["live"]["counter_id"],
                if page == "posts" { "yours" } else { page }
            );
            assert_eq!(st["live"]["counter_rows"], rows);
            assert_eq!(st["missing_assets"], 0);
        }
    }
    fn panel(&self) -> PyResult<()> {
        self.go("chat");
        let meters=self.app.getattr("sessions")?.get_item(0)?.call_method1("script",("local f=WC.WindowStore.Built() local m=f.usageMeters return {f.modelBadge:IsVisible(),m.context,m.five,m.week}",))?;
        assert!(meters.eq(data(self.app.py(), json!([true, 79, 64, 82]))?)?);
        for screen in ["settings", "compendium:recipe"] {
            let st = self.go(screen);
            assert_eq!(st["lua_errors"], json!([]));
            assert_eq!(st["missing_assets"], 0);
        }
        self.post("mode", json!({"mode":"controller"}));
        self.go("panel");
        let chat = self.frame();
        assert_eq!(self.pad("R2")["live"]["panel_focused"], true);
        let panel = self.frame();
        assert!(panel != chat);
        self.pad("TRIANGLE");
        assert_eq!(self.tick(0.25)["live"]["menu_open"], true);
        assert!(self.request("/api/frame", None) != panel);
        self.pad("CIRCLE");
        assert_eq!(self.pad("L2")["live"]["panel_focused"], false);
        self.go("compendium:home");
        let normal = self.frame();
        assert_eq!(self.post("combat", json!({"combat":true}))["combat"], true);
        assert!(self.frame() != normal);
        self.post("combat", json!({"combat":false}));
        for (size, w) in [("small", 560), ("medium", 760), ("large", 980)] {
            let st = self.post("size", json!({"size":size}));
            assert_eq!(st["live"]["win_w"], w);
            assert_eq!(st["overlaps"], 0);
        }
        self.post("size", json!({"size":"medium"}));
        Ok(())
    }
    fn inspect(&self) {
        self.go("compendium:home");
        let insp = self.post("inspect", json!({"x":640,"y":400}));
        assert!(insp["count"].as_u64().unwrap() > 0);
        for k in ["strata", "wow_rect"] {
            assert!(insp["stack"][0].get(k).is_some())
        }
        for (preset, size, hidpi) in [
            ("1080p", [1920, 1080], true),
            ("default", [1280, 800], false),
        ] {
            let st = self.post("display", json!({"preset":preset}));
            assert_eq!(st["canvas_size"], json!(size));
            assert_eq!(st["hidpi"], hidpi);
            if hidpi {
                assert_eq!(st["overlaps"], 0);
            }
        }
        let rl = self.post(
            "reload",
            json!({"files":[root().join("addon/WowCompanion/Chart.lua")]}),
        );
        assert_eq!(rl["errors"], json!([]));
        assert_eq!(rl["reloaded"], json!(["addon/WowCompanion/Chart.lua"]));
        assert!(rl["hot_reload_instructions"].as_f64().unwrap() > 0.);
        let once = self.state();
        assert!(once["render_calls"].as_u64().unwrap() <= once["frame_seq"].as_u64().unwrap());
        assert_eq!(self.state()["render_calls"], once["render_calls"]);
        let snap = self.post(
            "snapshot",
            json!({"name":format!("e2e_verify_{}",std::process::id())}),
        );
        let p = Path::new(snap["saved"].as_str().unwrap());
        assert!(
            p.is_file()
                && p.to_string_lossy()
                    .to_lowercase()
                    .starts_with(r"s:\wc-think\offline-ui-goal")
        );
        fs::remove_file(p).unwrap();
        let compare = self.request("/api/frame?which=compare", None);
        let diff = self.request("/api/frame?which=diff", None);
        assert!(compare.len() > 1000 && diff.len() > 1000 && compare != diff);
        let end = self.state();
        assert_eq!(end["compare_enabled"], true);
        assert_eq!(end["lua_error_count"], 0);
        assert_eq!(end["missing_assets"], 0);
    }
}
#[test]
fn live() {
    client(|py| {
        let wb = py.import("ui_workbench")?;
        let app = wb.getattr("WorkbenchApp")?.call(
            (),
            kw!(
                py,
                compare_worktree = wb.getattr("WORKTREE_ROOT")?,
                watch = false
            )
            .as_ref(),
        )?;
        let (server, port): (Obj, u16) = wb
            .call_method1("start_server", (&app, "127.0.0.1", 0))?
            .extract()?;
        let thread = py.import("threading")?.getattr("Thread")?.call(
            (),
            kw!(py, target = server.getattr("serve_forever")?, daemon = true).as_ref(),
        )?;
        thread.call_method0("start")?;
        let http = Server { app, server, port };
        assert!(
            String::from_utf8(http.request("/", None))
                .unwrap()
                .contains("WoW Companion Offline UI Workbench")
        );
        http.compendium();
        http.counter();
        http.panel()?;
        http.inspect();
        Ok(())
    })
}
