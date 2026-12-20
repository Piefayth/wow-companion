use super::*;
use std::io::BufReader;
use std::process::{Child, ChildStdout, Command, Stdio};
use storyboard::stream::linked;

struct Pipe {
    process: Child,
    reader: BufReader<ChildStdout>,
}
impl Pipe {
    fn start(dir: &Path, args: &[&str]) -> Self {
        let program = root().join("../target/debug/wow-companion.exe");
        let mut process = Command::new(&program)
            .args(args)
            .env("LOCALAPPDATA", dir)
            .env_remove("WOW_COMPANION_DATA")
            .env("WOW_COMPANION_EXE", program)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let reader = BufReader::new(process.stdout.take().unwrap());
        Self { process, reader }
    }
    fn read(&mut self) -> V {
        let mut line = String::new();
        self.reader.read_line(&mut line).unwrap();
        let reply: V = serde_json::from_str(&line).unwrap();
        assert!(
            reply["error"].is_null() && reply["result"]["isError"] != true,
            "{reply}"
        );
        reply
    }
    fn send(&mut self, v: V) -> V {
        writeln!(self.process.stdin.as_mut().unwrap(), "{v}").unwrap();
        self.read()
    }
    fn emit(&mut self, session: &mut Session, request: V) {
        let reply = self.send(request);
        let batches = reply["emitted"].as_array().unwrap();
        assert!(!batches.is_empty(), "{reply}");
        for batch in batches {
            let mut frames = json!({});
            for frame in batch["frames"].as_array().unwrap() {
                let file = Path::new(frame["file"].as_str().unwrap());
                frames[frame["slot"].to_string()] = widths(file);
            }
            session
                .sim
                .call_host_chunk_json("Pending=...", "@frames", &json!([batch["seq"], frames]))
                .unwrap();
            deliver(session).unwrap();
        }
    }
}
impl Drop for Pipe {
    fn drop(&mut self) {
        let _ = self.process.kill();
        let _ = self.process.wait();
    }
}

fn widths(path: &Path) -> V {
    use freetype::face::LoadFlag;
    let lib = freetype::Library::init().unwrap();
    let face = lib.new_face(path, 0).unwrap();
    face.set_pixel_sizes(0, 64).unwrap();
    let width = |i| {
        face.load_char(i, LoadFlag::DEFAULT).unwrap();
        face.glyph().advance().x as f64 / 64.
    };
    let tail = width(0xe002);
    json!(
        (0xe000..0xe000 + 1046)
            .map(|i| width(i) + tail)
            .collect::<Vec<_>>()
    )
}
fn connect<T>(dir: &Path, join: &V, saves: &V, run: impl FnOnce(&mut Session) -> T) -> T {
    let _permit = vm_permit();
    linked(
        &root(),
        0,
        saves,
        |s| {
            s.sim.call_host_chunk_json(
                include_str!("fonts.lua"),
                "@fonts",
                &json!([join, widths(&dir.join("Cal.ttf"))]),
            )?;
            Ok(())
        },
        |s| Ok(run(s)),
    )
    .unwrap()
}
fn strip(s: &Session) -> Vec<u8> {
    let tree = s.sim.tree();
    let (strip, _) = tree
        .widgets()
        .find(|(_, w)| w.name.as_deref() == Some("WowCompanionStrip"))
        .unwrap();
    let mut cells = BTreeMap::new();
    for (_, w) in tree
        .widgets()
        .filter(|(_, w)| w.parent() == Some(strip) && w.spec().shown)
    {
        let [x, y] = w.spec().anchors[0].offset;
        let [r, g, b, _] = w.paint.solid.unwrap().map(|v| (v * 255.).round() as usize);
        cells.insert((x / 4. + y * 64.) as usize, (r << 16) | (g << 8) | b);
    }
    assert_eq!((cells[&32], cells[&33]), (0xc0ffee, 0x123456));
    let mut a = 0;
    let mut b = 0;
    let bytes = (0..cells[&34])
        .map(|i| {
            let v = (cells[&(37 + i / 3)] >> (16 - 8 * (i % 3))) & 255;
            a = (a + v) & 0xffffff;
            b = (b + a) & 0xffffff;
            v as u8
        })
        .collect();
    assert_eq!((a, b), (cells[&35], cells[&36]));
    bytes
}
#[test]
fn panel() {
    let dir = Temp::new("panel");
    let mut pump = Pipe::start(&dir.0, &["sim-stream", dir.0.to_str().unwrap()]);
    let mut join = pump.read()["join"].take();
    let mut mcp = Pipe::start(&dir.0, &["mcp"]);
    mcp.send(json!({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"wowsim","version":"1"}}}));
    let requests: V = serde_json::from_str(include_str!("panels.json")).unwrap();
    let mut draft = |i: usize| {
        mcp.send(json!({"jsonrpc":"2.0","id":2+i,"method":"tools/call","params":{"name":"panel_draft","arguments":requests[i]}}));
        assert!(wowsim_core::record::is_file(dir.0.join("wow-companion/panels/main.json")));
    };
    let (saved, slot, seq) = connect(&dir.0, &join, &json!({}), |s| {
        s.do_op(json!({"op":"goto","screen":"chat"}));
        draft(0);
        pump.emit(s, json!({"op":"poll"}));
        s.lua("assert(WC.Panel.Title('')=='Full-Stack Live Panel' and #Active().sections==3)");
        s.run_until_settled(0.05, 120).unwrap();
        let png = dir.0.join("panel.png");
        s.render(1, None, Some(&png)).unwrap();
        let image = image::Image::read(&png).unwrap();
        assert_eq!((image.w, image.h), (1280, 800));
        assert!(image.pixels.iter().any(|p| *p != image.pixels[0]));
        draft(1);
        pump.emit(s, json!({"op":"poll"}));
        s.lua("assert(Active().sections[1].label=='Build Status (Patched)' and #Active().sections==2)");
        s.clean();
        (
            s.lua("return WowCompanionPanelsDB"),
            s.lua("return WC.Stream.State().next_slot"),
            s.lua("return WC.Stream.State().next_seq"),
        )
    });
    join["next_slot"] = slot;
    join["next_seq"] = seq;
    connect(&dir.0, &join, &json!({"WowCompanionPanelsDB":saved}), |s| {
        s.lua("assert(Active().sections[1].label=='Build Status (Patched)')");
        draft(2);
        pump.emit(s, json!({"op":"poll"}));
        s.lua("assert(WowCompanionPanelsDB.panels[''].open)");
        pump.emit(s, json!({"op":"strip","bytes":strip(s)}));
        s.lua("assert(not WowCompanionPanelsDB.panels[''].open)");
        s.clean();
    })
}
#[test]
fn view() {
    let dir = Temp::new("view");
    let mut pump = Pipe::start(&dir.0, &["sim-stream", dir.0.to_str().unwrap()]);
    connect(&dir.0, &pump.read()["join"], &json!({}), |s| {
        s.lua(
            "WC.Jobs.Model():Mail{{kind='job',state='running',slot='',job=555,lead=555,attempt=1}}",
        );
        let text = "Hello **from real Rust** over FreeType TTF!";
        pump.emit(s,json!({"op":"view","slot":"main","lead":555,"attempt":1,"round":0,"revision":1,"phase":1,"detail":"Checking bags","caption":"Inspecting","preview":text}));
        assert_eq!(
            s.lua("return WC.Jobs.Model().views[''].detail"),
            "Checking bags"
        );
        assert_eq!(s.lua("return WC.Jobs.Model():Job(555).reply.text"), text);
        s.clean()
    })
}
