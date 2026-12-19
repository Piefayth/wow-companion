use mlua::{Function, Lua, Result, String as Bytes, Table};
use std::{
    fs,
    io::{Read, Write},
    path::Path,
};
#[path = "../../../crates/wowsim-core/tests/shared/random.rs"]
#[allow(dead_code)]
mod random;
use random::Random;

const SCALES: [f64; 12] = [
    0.53, 0.60, 0.64, 0.71, 0.75, 0.85, 0.90, 1., 1.10, 1.15, 1.25, 1.33,
];
fn checksum(mut v: Vec<u8>) -> Vec<u8> {
    v.extend(crc32fast::hash(&v).to_be_bytes());
    v
}
fn compress(raw: &[u8], level: u32) -> Vec<u8> {
    let mut z = flate2::write::ZlibEncoder::new(vec![], flate2::Compression::new(level));
    z.write_all(raw).unwrap();
    z.finish().unwrap()
}
fn addon(lua: &Lua, name: &str) -> Result<()> {
    lua.load(Path::new("addon").join(format!("WowCompanion{name}.lua")))
        .exec()
}
fn case(lua: &Lua, name: &str) -> Result<()> {
    lua.load(Path::new("src/stream/channel").join(format!("{name}.lua")))
        .exec()
}
fn run(lua: &Lua, src: &str) -> Result<()> {
    lua.load(src).exec()
}
fn channel() -> Result<Lua> {
    let lua = Lua::new();
    let g = lua.globals();
    g.set("ramp", lua.create_string(checksum((0..=255).collect()))?)?;
    g.set(
        "bxor",
        lua.create_function(|_, (a, b): (i64, i64)| Ok((a ^ b) as i32))?,
    )?;
    g.set(
        "checksum",
        lua.create_function(|l, b: Bytes| l.create_string(checksum(b.as_bytes().to_vec())))?,
    )?;
    g.set(
        "zlib",
        lua.create_function(|l, b: Bytes| l.create_string(compress(&b.as_bytes(), 6)))?,
    )?;
    run(
        &lua,
        "bit={bxor=bxor,bnot=function(a) return bxor(a,-1) end,rshift=function(a,n) return math.floor(a%2^32/2^n) end}; WC={}",
    )?;
    let startup = include_str!("../../../addon/WowCompanion/Startup.lua");
    run(
        &lua,
        startup
            .split_once("-- kept >>>")
            .unwrap()
            .1
            .split_once('\n')
            .unwrap()
            .1
            .split_once("-- <<< kept")
            .unwrap()
            .0,
    )?;
    case(&lua, "mock")?;
    for name in ["Catalog", "Wire", "Inflate", "StreamDecode", "Stream"] {
        addon(&lua, &format!("_Link/{name}"))?
    }
    let catalog = include_str!("../../../addon/WowCompanion_Link/Catalog.lua");
    let keys = catalog
        .split_once("local keys = ")
        .unwrap()
        .1
        .lines()
        .next()
        .unwrap();
    run(
        &lua,
        &format!("keys={{}} for i,k in ipairs({keys}) do keys[k]=i end"),
    )?;
    case(&lua, "packet")?;
    Ok(lua)
}
fn link() -> Result<Lua> {
    let lua = channel()?;
    addon(&lua, "_Link/Link")?;
    Ok(lua)
}

#[test]
fn records() -> Result<()> {
    case(&channel()?, "records")
}
#[test]
fn inflate() -> Result<()> {
    let lua = channel()?;
    let inflate = lua.globals().get::<Function>("inflate")?;
    let mut rng = Random::new(71346);
    let mut kinds = 0;
    let mut wire = vec![];
    let reject = |data: &[u8], n: usize| -> Result<()> {
        assert_eq!(
            inflate.call::<String>((lua.create_string(data)?, n, 1))?,
            "reject"
        );
        Ok(())
    };
    for i in 0..128 {
        let raw = (0..1 + 8 * i)
            .map(|_| rng.below(4 + i % 32) as u8)
            .collect::<Vec<_>>();
        wire = compress(&raw, i % 10);
        kinds |= 1 << ((wire[2] >> 1) & 3);
        for (cost, slice) in [(0., 5), (0.125, 1)] {
            lua.globals().set("cost", cost)?;
            let (s, v) =
                inflate.call::<(String, Bytes)>((lua.create_string(&wire)?, raw.len(), slice))?;
            assert_eq!(s, "done");
            assert_eq!(&*v.as_bytes(), raw);
        }
        reject(&wire[..wire.len() - 1], raw.len())?;
        let mut bad = wire.clone();
        *bad.last_mut().unwrap() ^= 1;
        reject(&bad, raw.len())?;
    }
    assert_eq!(kinds, 7);
    let n = 1 + 8 * 127;
    reject(&compress(&[0; 1025], 6), 1025)?;
    reject(&wire.repeat(2), n)?;
    reject(&[&wire[..], b"!"].concat(), n)?;
    reject(&compress(&vec![0; 100000], 6), 1024)?;
    reject(&wire, n - 1)?;
    reject(b"\x78\x9c\x03\x02\0\0\0\0\0", 3)?;
    for head in [b"\x78\x20", b"\x88\x1c"] {
        reject(&[head, &wire[2..]].concat(), n)?;
    }
    Ok(())
}
#[test]
fn schedules() -> Result<()> {
    let mut rng = Random::new(1600171346);
    let l = channel()?;
    for i in 0..500 {
        run(&l, "reset()")?;
        addon(&l, "_Link/Stream")?;
        let q = rng.int(1, 1024);
        let size = rng.int(1, 6);
        let k = rng.int(q, 1 + (q - 1) * 6);
        let end = k + size - 1;
        let g = l.globals();
        g.set("k", k)?;
        g.set("q", q)?;
        g.set("last", end)?;
        g.set("cost", rng.pick(&[0., 0.01, 0.05, 0.1]))?;
        g.set("scale", rng.pick(&SCALES))?;
        run(
            &l,
            "for i=k,last do files[i]=packet(record(i-k,{detail=('abc'):rep(50)}),i,q,last,true) end",
        )?;
        case(&l, "schedule")?;
        match i % 10 {
            0 => {
                run(&l, "files[k]=string.rep(string.char(0),4)")?;
                case(&l, "gap")?;
                run(
                    &l,
                    "files[last+1]=packet(nil,last+1,q+1) play(true) play(true) drain(q+1) assert(#views==1 and #binds==2)",
                )?
            }
            1..=3 => {
                g.set("failed", if i % 10 == 3 { rng.int(k, end) } else { k })?;
                run(
                    &l,
                    if i % 10 == 2 {
                        "files[failed]='FSB1'..files[failed]:sub(5)"
                    } else {
                        "local f=files[failed] files[failed]=f:sub(1,-2)..string.char(bxor(f:byte(-1),1))"
                    },
                )?;
                run(
                    &l,
                    "play(true) drain(q) assert(not WC.Stream.State().armed and #binds==failed-k+1 and #views==failed-k)",
                )?
            }
            4 => case(&l, "advance")?,
            5 => {
                run(&l, "t=t+.26 tick()")?;
                run(
                    &l,
                    rng.pick(&[
                        "stale=true",
                        "volume='0'",
                        "sound='0'",
                        "bg='0' focus=false",
                        "frames[1]:OnEvent('LOADING_SCREEN_ENABLED')",
                        "failSound=true",
                    ]),
                )?;
                case(&l, "muted")?
            }
            6 => run(
                &l,
                "play(true,.51) assert(not WC.Stream.State().armed and #binds==0)",
            )?,
            7 => case(&l, "scale")?,
            _ => case(&l, "admitted")?,
        }
    }
    Ok(())
}
#[test]
fn delivery() -> Result<()> {
    let l = channel()?;
    run(
        &l,
        "files[1]=packet(nil,1,1,2) files[2]=packet(record(1),2,1)",
    )?;
    case(&l, "join")?;
    let l = channel()?;
    run(&l, "files[1]=packet()")?;
    case(&l, "closed")?;
    let l = channel()?;
    run(
        &l,
        "files[1]=packet() files[2]=packet(chat('before reload'),2,2)",
    )?;
    case(&l, "before")?;
    let floor = l
        .load("return WowCompanionLinkDB.stream.spent")
        .eval::<u32>()?;
    let l = channel()?;
    l.globals().set("floor", floor)?;
    run(&l, "files[3]=packet(chat('new draft'),3,3)")?;
    case(&l, "after")?;
    let l = channel()?;
    run(&l, "for i=1,18 do files[i]=packet(nil,i,i) end")?;
    case(&l, "wrap")?;
    run(
        &l,
        "files[8192]=packet(nil,8192,8192) assert(start(8192,8192)) play(true) play(true) drain(8192) assert(not WC.Stream.State().armed and #binds==19) reset()",
    )?;
    addon(&l, "_Link/Stream")?;
    run(
        &l,
        "WowCompanionLinkDB.stream={generation=1,spent=1} assert(not start(1,1) and start(2,2))",
    )
}
#[test]
fn frame_budget_and_cancellation() -> Result<()> {
    let l = channel()?;
    run(&l, "Enum={}")?;
    addon(&l, "/Perf")?;
    run(&l, "files[1]=packet()")?;
    case(&l, "budget")?;
    let l = channel()?;
    run(&l, "wire=zlib(('hello'):rep(60))")?;
    case(&l, "cancel")
}
#[test]
fn preview_and_ownership() -> Result<()> {
    let l = channel()?;
    addon(&l, "_Agent/JobsModel")?;
    run(
        &l,
        "files[1]=packet() files[2]=packet(record(0,{caption='Working',revision=2}),2,2)",
    )?;
    case(&l, "idle")?;
    let l = channel()?;
    addon(&l, "_Agent/TaintAudit")?;
    run(&l, "files[1]=packet()")?;
    case(&l, "taint")
}
#[test]
fn cursor() -> Result<()> {
    for (bell, slots, shown) in [
        (Some(0), 512, true),
        (None, 512, true),
        (Some(510), 512, true),
        (Some(511), 512, false),
        (Some(512), 512, false),
        (Some(0), 0, false),
        (Some(0), 1, false),
    ] {
        let l = link()?;
        l.globals().set("BELL", bell)?;
        l.globals().set("SLOTS", slots)?;
        case(&l, "cursor")?;
        run(
            &l,
            if shown {
                "assert(shown.kind=='position' and shown.owner=='Player-1' and shown.loads==1 and shown.read==BELL)"
            } else {
                "assert(not shown and asked==1)"
            },
        )?;
        case(&l, "logout")?
    }
    Ok(())
}
#[test]
fn admission_and_reload() -> Result<()> {
    for test in ["dead", "proof", "incompatible"] {
        case(&link()?, test)?;
    }
    let l = link()?;
    case(&l, "broken")?;
    addon(&l, "_Link/Strip")?;
    case(&l, "display")?;
    let l = link()?;
    case(&l, "link")?;
    for file in ["_Link/Inflate", "_Link/StreamDecode", "_Link/Stream"] {
        addon(&l, file)?
    }
    case(&l, "rejoin")?;
    run(&l, "files[3]=packet(nil,3,3)")?;
    case(&l, "reload")
}

fn short(data: &[u8], offset: usize) -> usize {
    u16::from_be_bytes(data[offset..offset + 2].try_into().unwrap()) as usize
}
fn word(data: &[u8], offset: usize) -> u32 {
    u32::from_be_bytes(data[offset..offset + 4].try_into().unwrap())
}
fn fonts(dir: &Path) -> Result<()> {
    use freetype::face::LoadFlag;
    let lib = freetype::Library::init().unwrap();
    let lua = channel()?;
    for key in ["Cal", "0", "37", "1043", "Batch"] {
        let data = fs::read(dir.join(format!("{key}.ttf")))?;
        assert_eq!(data.len(), 9996);
        let sum = (0..9996)
            .step_by(4)
            .fold(0u32, |s, i| s.wrapping_add(word(&data, i)));
        assert_eq!(sum, 0xb1b0afba);
        let entry = |name: &[u8]| {
            (12..12 + 16 * short(&data, 4))
                .step_by(16)
                .find(|&i| &data[i..i + 4] == name)
                .unwrap()
        };
        let d = entry(b"cmap");
        let cmap = word(&data, d + 8) as usize;
        assert_eq!(word(&data, d + 12), 2144);
        assert_eq!(
            [0, 4, 8, 12, 16].map(|i| word(&data, cmap + i)),
            [2, 3, 20, 0x30001, 20]
        );
        let head = word(&data, entry(b"head") + 8) as usize;
        let mut original = data.clone();
        for r in [d + 4..d + 8, head + 8..head + 12, cmap + 58..cmap + 2144] {
            original[r.clone()].copy_from_slice(&super::ttf::BLANK[r]);
        }
        assert_eq!(original, super::ttf::BLANK);
        let actual = (0..1046)
            .map(|i| u8::try_from(short(&data, cmap + 52 + i * 2) - 1).unwrap())
            .collect::<Vec<_>>();
        assert_eq!(&actual[..3], b"\0\xff\x10");
        let frame = &actual[3..];
        if key == "Batch" {
            assert_eq!(&frame[..15], b"FSB2\x01\0\0\0\x01\0\x01\0\x01\0\x01");
            let end = 19 + short(frame, 17);
            assert_eq!(crc32fast::hash(&frame[..end]), word(frame, end));
            let mut raw = vec![];
            flate2::read::ZlibDecoder::new(&frame[19..end]).read_to_end(&mut raw)?;
            assert_eq!(raw.len(), short(frame, 15));
            assert_eq!(
                raw,
                &*lua.load("return batch()").eval::<Bytes>()?.as_bytes()
            );
        } else {
            let mut expected = if key == "Cal" {
                checksum((0..=255).collect())
            } else {
                (0..key.parse::<usize>().unwrap())
                    .map(|i| i as u8)
                    .collect()
            };
            expected.resize(1043, 0);
            assert_eq!(frame, expected)
        }
        let face = lib.new_memory_face(data, 0).unwrap();
        for scale in SCALES {
            face.set_pixel_sizes(0, (64. * scale).round() as u32)
                .unwrap();
            let width = |i| {
                face.load_char(0xe000 + i, LoadFlag::DEFAULT).unwrap();
                face.glyph().advance().x as f64 / 64.
            };
            let tail = width(2);
            let widths = (0..1046usize).map(|i| width(i) + tail).collect::<Vec<_>>();
            for (w, &byte) in widths.iter().zip(&actual) {
                assert_eq!(
                    ((w - widths[0]) * 255. / (widths[1] - widths[0])).round(),
                    f64::from(byte)
                );
            }
            if key == "Batch" {
                lua.globals().set("widths", widths)?;
                lua.globals().set("frame", lua.create_string(frame)?)?;
                run(
                    &lua,
                    "local s,v=decode(frame,5) assert(s=='done' and #v==6)",
                )?
            }
        }
    }
    Ok(())
}

pub(super) fn fixtures(dir: &Path) -> Result<()> {
    fonts(dir)?;
    let l = channel()?;
    run(&l, r#"files[1]=packet(part("\1\0\1",1))"#)?;
    l.globals()
        .get::<Table>("files")?
        .set(2, l.create_string(fs::read(dir.join("close.bin"))?)?)?;
    case(&l, "resync")?;
    for (name, test, expected) in [
        ("panels", "panels", String::new()),
        ("prefix-ascii", "prefix", "ab".repeat(2475)),
        ("prefix-utf8", "prefix", "界".repeat(1650)),
        ("drafts", "drafts", "Growing 🚀\n".repeat(180)),
    ] {
        let l = channel()?;
        let data = fs::read(dir.join(format!("{name}.bin")))?;
        let mut frames = &data[..];
        let files = l.globals().get::<Table>("files")?;
        while !frames.is_empty() {
            let (frame, rest) = frames.split_at(short(frames, 17) + 23);
            files.push(l.create_string(frame)?)?;
            frames = rest;
        }
        if name == "drafts" {
            assert!((1..=6).contains(&files.raw_len()))
        }
        l.globals().set("expected", expected)?;
        run(&l, "cost=.02")?;
        addon(&l, "_Agent/JobsModel")?;
        case(&l, test)?
    }
    let l = channel()?;
    let frame = fs::read(dir.join("activity.bin"))?;
    for off in [15, 17] {
        assert_eq!(short(&frame, off), frame.len() - 23)
    }
    l.globals().set("frame", l.create_string(frame)?)?;
    run(
        &l,
        r#"local s,views=decode(frame,5) assert(s=="done")
 local v=views[1]
 assert(v.total==65535 and v.active==1 and v.helpers==1 and #v.steps==8)
 assert(v.detail==("x"):rep(160) and v.caption==("c"):rep(112) and v.thought==("🚀"):rep(35))
 local h=v.steps[1]
 assert(h.tool==6 and h.status==1 and h.secs==65535 and h.helper.id==42 and h.label=="Researcher" and h.helper.child==("é"):rep(32))
 for i=2,8 do local x=v.steps[i] assert(x.tool==1 and x.status==(i==2 and 3 or 2) and x.secs==65535 and x.label==("é"):rep(32)) end"#,
    )
}
