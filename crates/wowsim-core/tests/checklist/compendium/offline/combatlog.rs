use super::*;
use pyo3::exceptions::{PyOSError, PyPermissionError, PyValueError};
use std::io::Write;
const TS: &str = "12/2/2026 20:31:03.123-5  ";
const ME: &str = "Player-1-0A1B2C3D,Me-Realm,0x511,0x0";
const OTHER: &str = "Player-1-0A1B2C3E,Someone-Realm,0x548,0x0";
const NONE: &str = "0000000000000000,nil,0x80000000,0x80000000";
fn header(advanced: bool) -> String {
    format!(
        "{TS}COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,{},BUILD_VERSION,11.2.0,PROJECT_ID,1\n",
        u8::from(advanced)
    )
}
fn mob(npc: u32, id: u32, name: &str) -> String {
    let name = if name.contains([' ', ',']) {
        format!("\"{name}\"")
    } else {
        name.into()
    };
    format!("Creature-0-4372-0-17-{npc}-{id:010X},{name},0xa48,0x0")
}
fn block(unit: &str, cur: u32, max: u32) -> String {
    let guid = unit.split(',').next().unwrap();
    format!(",{guid},0000000000000000,{cur},{max},0,0,0,0,1,0,0,0,-8829.37,621.26,84,3.8930,10")
}
fn hit(src: &str, dst: &str, amount: u32, over: i32, adv: &str, swing: bool) -> String {
    let (event, spell) = if swing {
        ("SWING_DAMAGE", "")
    } else {
        ("SPELL_DAMAGE", ",1464,\"Arcane Shot\",0x40")
    };
    format!("{TS}{event},{src},{dst}{spell}{adv},{amount},{amount},{over},1,0,0,0,nil,nil,nil,ST\n")
}
fn damage(dst: &str, n: u32, k: i32) -> String {
    hit(ME, dst, n, k, "", false)
}
fn died(dst: &str) -> String {
    format!("{TS}UNIT_DIED,{NONE},{dst},0,0\n")
}
fn heal(src: &str, dst: &str, n: u32, over: u32, adv: &str) -> String {
    format!("{TS}SPELL_HEAL,{src},{dst},2061,\"Flash Heal\",0x2{adv},{n},{n},{over},0,nil\n")
}
fn spell(event: &str, src: &str, dst: &str, id: u32, name: &str, adv: &str) -> String {
    let extra = if event == "AURA_APPLIED" {
        ",DEBUFF"
    } else {
        ""
    };
    format!("{TS}SPELL_{event},{src},{dst},{id},{name},0x1{adv}{extra}\n")
}
#[test]
fn reader() {
    offline(|py| {
        let log = py.import("combatlog")?;
        let run = |advanced: bool, events: Vec<String>| -> PyResult<Value> {
            let state = data(
                py,
                json!({"files":{"f":{"offset":0,"version":null,"advanced":false,"units":{}}},"creatures":{},"playerCasts":{}}),
            )?;
            let r = log.call_method1("Reader", (&state, "f"))?;
            for line in std::iter::once(header(advanced)).chain(events) {
                assert!(r.call_method1("line", (&line,))?.is_truthy()?, "{line}")
            }
            let state = value(&state)?;
            assert_eq!(state["files"]["f"]["advanced"], advanced);
            Ok(state)
        };
        let mut events = vec![];
        for (project, id) in [(1, 10), (18, 11)] {
            events.extend([
                header(false).replace("PROJECT_ID,1", &format!("PROJECT_ID,{project}")),
                spell("CAST_SUCCESS", OTHER, NONE, id, "Craft", ""),
                spell("CAST_START", ME, NONE, 12, "Craft", ""),
                spell(
                    "CAST_SUCCESS",
                    &mob(100, 1, "Kobold Vermin"),
                    ME,
                    13,
                    "Craft",
                    "",
                ),
            ]);
        }
        assert_eq!(
            run(false, events)?["playerCasts"],
            json!({"11":"2026-12-03"})
        );
        assert_eq!(
            log.call_method1("utc_day", ("1/1/2026", "00", "+2"))?
                .extract::<String>()?,
            "2025-12-31"
        );
        let a = &mob(100, 1, "Kobold, the Vermin");
        let healer = &mob(101, 9, "Kobold Vermin");
        let s = run(
            false,
            vec![
                spell("AURA_APPLIED", ME, a, 1130, "\"Hunter's Mark\"", ""),
                damage(a, 300, -1),
                hit(OTHER, a, 300, -1, "", true),
                heal(healer, a, 250, 50, ""),
                damage(a, 500, 100),
                died(a),
            ],
        )?;
        let c = &s["creatures"]["100"];
        assert_eq!(c["name"], "Kobold, the Vermin");
        assert_eq!(c["kills"], 1);
        assert_eq!(c["sums"], json!([800]));
        assert_eq!(s["files"]["f"]["units"], json!({}));
        let b = &mob(100, 2, "Kobold Vermin");
        for (events, sums) in [
            (
                vec![heal(healer, b, 100, 0, ""), damage(b, 900, 0), died(b)],
                json!([]),
            ),
            (
                vec![heal(healer, b, 100, 100, ""), damage(b, 900, 50), died(b)],
                json!([850]),
            ),
            (
                vec![
                    damage(b, 100, -1),
                    spell("INSTAKILL", ME, b, 5, "\"Death Touch\"", ""),
                    died(b),
                ],
                json!([]),
            ),
        ] {
            let c = &run(false, events)?["creatures"]["100"];
            assert_eq!(c["kills"], 1);
            assert_eq!(c["sums"], sums);
        }
        let (one, two) = (&mob(200, 1, "Defias Thug"), &mob(200, 2, "Defias Thug"));
        let c = &run(
            true,
            vec![
                hit(ME, one, 300, -1, &block(one, 400, 1000), false),
                hit(ME, one, 500, 100, &block(one, 0, 1000), false),
                died(one),
                hit(two, ME, 50, -1, &block(two, 1000, 1000), true),
                hit(ME, two, 700, -1, &block(two, 300, 1000), false),
                heal(two, two, 200, 0, &block(NONE, 0, 0)),
                hit(ME, two, 600, 100, &block(ME, 5000, 5000), false),
                died(two),
            ],
        )?["creatures"]["200"];
        assert_eq!(c["health"], json!({"1000":2}));
        assert_eq!(c["kills"], 2);
        assert_eq!(c["sums"], json!([700, 1000]));
        for flags in ["0x1101", "0x300", "0", "nil"] {
            let t = &mob(301, 1, "Kobold Vermin").replace("0xa48", flags);
            assert_eq!(
                run(
                    true,
                    vec![
                        spell("CAST_SUCCESS", t, ME, 9672, "Frostbolt", &block(t, 1, 1)),
                        died(t)
                    ]
                )?["creatures"],
                json!({})
            );
        }
        let t = &mob(300, 1, "Murloc Tidehunter");
        let start = spell("CAST_START", t, NONE, 9672, "Frostbolt", "");
        let c = &run(
            true,
            vec![
                start.clone(),
                spell(
                    "CAST_SUCCESS",
                    t,
                    ME,
                    9672,
                    "Frostbolt",
                    &block(t, 500, 500),
                ),
                start,
                spell("AURA_APPLIED", t, t, 6268, "\"Rushing Charge\"", ""),
                spell("AURA_APPLIED", ME, t, 1130, "\"Hunter's Mark\"", ""),
            ],
        )?["creatures"]["300"];
        assert_eq!(
            c["spells"],
            json!({"9672":["Frostbolt",2,1,0],"6268":["Rushing Charge",0,0,1]})
        );
        assert_eq!(c["health"], json!({"500":1}));
        let state = data(
            py,
            json!({"files":{"f":{"offset":0,"version":null,"advanced":false,"units":{}}},"creatures":{}}),
        )?;
        let r = log.call_method1("Reader", (state, "f"))?;
        for line in [
            format!(
                "{TS}COMBAT_LOG_VERSION,9,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.15.0,PROJECT_ID,2\n"
            ),
            damage(a, 1, -1),
        ] {
            assert!(!r.call_method1("line", (line,))?.is_truthy()?);
        }
        Ok(())
    })
}
#[test]
fn held_and_unknown() {
    offline(|py| {
        let log = py.import("combatlog")?;
        let (_tmp, tmp) = temp(py)?;
        let state = data(py, json!({"files":{},"creatures":{}}))?;
        let read = |path: &Path| {
            log.call_method1("read_file", (&state, path))?
                .extract::<String>()
        };
        let name = "WoWCombatLog-120226_203103.txt";
        let path = tmp.join(name);
        let k = &mob(100, 7, "Kobold Vermin");
        let whole = header(false) + &damage(k, 400, -1) + &damage(k, 700, 100);
        let death = died(k);
        let (a, b) = death.split_at(death.len() - 12);
        fs::write(&path, format!("{whole}{a}"))?;
        let held = fs::File::open(&path)?;
        assert_eq!(read(&path)?, "read");
        assert_eq!(value(&state)?["files"][name]["offset"], whole.len());
        assert_eq!(value(&state)?["creatures"], json!({}));
        fs::OpenOptions::new()
            .append(true)
            .open(&path)?
            .write_all(b.as_bytes())?;
        assert_eq!(read(&path)?, "read");
        assert_eq!(value(&state)?["creatures"]["100"]["sums"], json!([1000]));
        drop(held);
        assert_eq!(read(&path)?, "read");
        assert!(path.exists());
        let path = tmp.join("WoWCombatLog-old.txt");
        fs::write(
            &path,
            format!("{TS}COMBAT_LOG_VERSION,9,ADVANCED_LOG_ENABLED,0\n"),
        )?;
        for _ in 0..2 {
            assert!(read(&path)?.starts_with("stopped"))
        }
        assert!(path.exists());
        let layouts = log.getattr("LAYOUTS")?.call_method0("copy")?;
        layouts.set_item(9, log.getattr("RETAIL")?)?;
        let _layout = patch(&log, "LAYOUTS", &layouts)?;
        assert_eq!(read(&path)?, "read");
        assert_eq!(
            value(&state)?["files"]["WoWCombatLog-old.txt"]["version"],
            9
        );
        Ok(())
    })
}

#[test]
fn digest_chain() {
    offline(|py| {
        let log = py.import("combatlog")?;
        let (_tmp, tmp) = temp(py)?;
        let _block = patch(&log, "BLOCK", &64.into_bound_py_any(py)?)?;
        let name = "WoWCombatLog-chain.txt";
        let path = tmp.join(name);
        let state = data(py, json!({"files":{},"creatures":{}}))?;
        let read = || {
            log.call_method1("read_file", (&state, &path))?
                .extract::<String>()
        };
        let entry = || state.get_item("files")?.get_item(name);
        let digest = || -> PyResult<String> {
            let stream = py
                .import("io")?
                .call_method1("BytesIO", (PyBytes::new(py, &fs::read(&path)?),))?;
            log.call_method1("prefix_hash", (stream, entry()?.get_item("offset")?))?
                .call_method0("hexdigest")?
                .extract()
        };
        let mut file = fs::File::create(&path)?;
        for n in 0..400 {
            let line = if n == 0 {
                header(false)
            } else {
                damage(&mob(100, 9, "Kobold Vermin"), n, -1)
            };
            file.write_all(line.as_bytes())?;
            if n % 7 == 0 {
                read()?;
                assert_eq!(entry()?.get_item("digest")?.extract::<String>()?, digest()?);
            }
        }
        drop(file);
        read()?;
        let io = py.import("io")?;
        let most =
            header(false).len() + 64 + 3 * io.getattr("DEFAULT_BUFFER_SIZE")?.extract::<usize>()?;
        let raw = fs::read(&path)?;
        assert!(raw.len() > 2 * most);
        let src = io.call_method1("FileIO", (&path, "rb"))?;
        let mock = py.import("unittest.mock")?;
        let kw = PyDict::new(py);
        kw.set_item("wraps", src)?;
        let counted = mock.call_method("Mock", (), Some(&kw))?;
        counted.setattr("closed", false)?;
        let buffer = io.call_method1("BufferedReader", (&counted,))?;
        let open = constant(py, buffer)?;
        {
            let _guard = patch(py.import("builtins")?.as_any(), "open", &open)?;
            assert_eq!(read()?, "read");
        }
        assert_eq!(
            open.getattr("call_args")?
                .getattr("args")?
                .get_item(1)?
                .extract::<String>()?,
            "rb"
        );
        let (mut pos, mut bytes) = (0, 0);
        for call in counted.getattr("method_calls")?.try_iter()? {
            let call = call?;
            let args = call.getattr("args")?;
            match call.get_item(0)?.extract::<String>()?.as_str() {
                "seek" => {
                    assert_eq!(args.get_item(1)?.extract::<usize>()?, 0);
                    pos = args.get_item(0)?.extract::<usize>()?
                }
                "readinto" => {
                    let n = args.get_item(0)?.len()?.min(raw.len() - pos);
                    bytes += n;
                    pos += n
                }
                _ => {}
            }
        }
        assert!(bytes > 0 && bytes <= most, "read {bytes} bytes");
        let mut changed = raw.clone();
        changed[header(false).len() + 10] ^= 1;
        fs::write(&path, changed)?;
        assert_eq!(read()?, "read");
        assert_ne!(entry()?.get_item("digest")?.extract::<String>()?, digest()?);
        let off = entry()?.get_item("offset")?.extract::<usize>()?;
        assert_ne!(off % 64, 0);
        let mut changed = raw;
        changed[off - 2] = b'#';
        fs::write(&path, changed)?;
        assert!(read().unwrap_err().is_instance_of::<PyValueError>(py));
        Ok(())
    })
}

#[test]
fn snapshot() {
    offline(|py| {
        let log = py.import("combatlog")?;
        let (_tmp, tmp) = temp(py)?;
        let state = tmp.join("read.json");
        let logs = tmp.join("logs");
        let _state = patch(
            &log,
            "STATE",
            &state.to_str().unwrap().into_bound_py_any(py)?,
        )?;
        let _folder = patch(&log, "folder", &constant(py, &logs)?)?;
        fs::write(
            &state,
            r#"{"ownership":"npc","files":{"f":{"offset":9,"sha256":""}},"creatures":{"1":{}}}"#,
        )?;
        assert_eq!(
            value(&log.call_method0("load")?)?,
            json!({"ownership":"npc","block":log.getattr("BLOCK")?.extract::<usize>()?,"files":{},"creatures":{},"playerCasts":{}})
        );
        fs::remove_file(&state)?;
        let path = logs.join("WoWCombatLog-test.txt");
        fs::create_dir(&logs)?;
        let raw = header(false) + &died(&mob(101, 1, "Éclair"));
        fs::write(&path, &raw)?;
        let read = || value(&log.call_method0("read")?.get_item(0)?);
        let original = read()?;
        let snapshot = fs::read(&state)?;
        assert_eq!(original["creatures"]["101"]["kills"], 1);
        let lock = log.call_method1("writer", (state.with_extension("json.lock"),))?;
        lock.call_method0("__enter__")?;
        assert!(read().unwrap_err().is_instance_of::<PyOSError>(py));
        {
            let m = py.import("unittest.mock")?.call_method0("Mock")?;
            m.setattr(
                "side_effect",
                py.get_type::<pyo3::exceptions::PyAssertionError>(),
            )?;
            let _read = patch(&log, "read", &m)?;
            let _out = patch(
                py.import("sys")?.as_any(),
                "stdout",
                &py.import("io")?.call_method0("StringIO")?,
            )?;
            for args in [vec!["status"], vec!["creature", "101"]] {
                log.call_method1("main", (args,))?;
            }
        }
        lock.call_method1("__exit__", (py.None(), py.None(), py.None()))?;
        fs::rename(&logs, tmp.join("away"))?;
        assert_eq!(read()?, original);
        {
            let m = py.import("unittest.mock")?.call_method0("Mock")?;
            m.setattr("side_effect", py.get_type::<PyPermissionError>())?;
            let _ls = patch(py.import("os")?.as_any(), "listdir", &m)?;
            assert!(read().unwrap_err().is_instance_of::<PyPermissionError>(py));
        }
        assert_eq!(fs::read(&state)?, snapshot);
        fs::create_dir(&logs)?;
        assert_eq!(read()?, original);
        fs::write(&path, &raw)?;
        assert_eq!(read()?, original);
        fs::write(&path, header(false))?;
        assert!(read().unwrap_err().is_instance_of::<PyValueError>(py));
        assert_eq!(fs::read(&state)?, snapshot);
        for data in [raw.replace("20:31", "20:32"), raw] {
            fs::write(&path, data)?;
            assert_eq!(read()?["creatures"]["101"]["kills"], 2);
        }
        let mut bytes = (header(false) + &died(&mob(102, 1, "X"))).into_bytes();
        for b in &mut bytes {
            if *b == b'X' {
                *b = 0xda
            }
        }
        fs::write(logs.join("WoWCombatLog-badbyte.txt"), bytes)?;
        assert_eq!(read()?["creatures"]["102"]["kills"], 1);
        Ok(())
    })
}
