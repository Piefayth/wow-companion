use super::*;
#[test]
fn startup() {
    for test in ["hidden", "idle", "cold"] {
        let mut g = Game::setup(Input::Planted, true);
        g.fixture("startup");
        g.exec(&format!("{test}()"))
    }
}

#[test]
fn claims() {
    let mut g = Game::setup(Input::Planted, true);
    g.fixture("claims_setup");
    g.fixture("aim_provider");
    for check in [
        include_str!("claims_check.lua"),
        include_str!("hidden_item.lua"),
    ] {
        assert_eq!(g.eval(check), json!({}));
    }
}

static BANNED: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)\b(complete|completed|done|finished)\b").unwrap());
#[test]
fn secret_first() {
    let compare = Regex::new(r"[=~]=\s*nil").unwrap();
    for (file, reader) in [
        ("WowCompanion/StyleTip", "local function shown(v)"),
        ("Harvest_Checklist/Game", "local function known(v)"),
        ("Harvest_Checklist/Game", "local function bool(v)"),
        ("Harvest/Core", "function H.ReadOr(site, absent, v)"),
    ] {
        let s = addon(&format!("{file}.lua"));
        let body = s
            .split_once(&format!("{reader}\n"))
            .unwrap()
            .1
            .split_once("\nend")
            .unwrap()
            .0;
        let code = body
            .lines()
            .map(|s| s.split("--").next().unwrap())
            .collect::<Vec<_>>()
            .join("\n");
        let at = code.find("secret(v)").unwrap();
        assert!(!compare.is_match(&code[..at]), "{reader}");
    }
    assert!(
        Regex::new(r"function H\.Read\(site, v\)\s+return H\.ReadOr\(site, nil, v\)\s+end")
            .unwrap()
            .is_match(&addon("Harvest/Core.lua"))
    );
    let cmp = Regex::new(r"(\w+)\s*[=~]=\s*nil").unwrap();
    let tip = addon("WowCompanion/StyleTip.lua");
    for line in tip
        .split_once("\nfunction Style.ItemTip(link)\n")
        .unwrap()
        .1
        .split_once("\nend\n")
        .unwrap()
        .0
        .lines()
    {
        let code = line.split("--").next().unwrap();
        if let Some(m) = cmp.captures(code) {
            assert!(
                matches!(&m[1], "right" | "red" | "c")
                    || code[..m.get(0).unwrap().start()].contains(&format!("secret({})", &m[1])),
                "{line}"
            )
        }
    }
    for line in addon("Harvest_Checklist/Harvest_Checklist.toc").lines() {
        if line.starts_with("## Title: ") || line.starts_with("## Notes: ") {
            assert!(!BANNED.is_match(line), "{line}")
        }
    }
}
#[test]
fn loading() {
    let readers = ["journal", "search", "places", "market"];
    let mut g = Game::setup(Input::Planted, false);
    let base = g.0.snapshot();
    for a in readers {
        for b in readers {
            if b == a {
                continue;
            }
            for c in readers {
                if c == a || c == b {
                    continue;
                }
                let d = readers.iter().find(|r| ![a, b, c].contains(r)).unwrap();
                g.0.restore(&base);
                g.set("ORDER", &json!([a, b, c, d]));
                assert_eq!(
                    g.eval(include_str!("loading.lua")),
                    json!({}),
                    "{a} {b} {c} {d}"
                );
            }
        }
    }
}
#[test]
fn worlds() {
    let design=Regex::new(r"^(Heat: )?…$|^Checking what is known…$|^[^,]+(, [^,]+)+…$|Players have finished it;|Nobody has been seen finishing it\.|^quest reward, quest not seen done$").unwrap();
    let wordy = Regex::new(
        r"(?i)not on this map|\bagain\b|\.\.\.|…|questions in this zone|\d+ open, \d+ answered",
    )
    .unwrap();
    let mut rng = Random::new(71346);
    let mut seeds = (0..40).map(|_| rng.below(1 << 30)).collect::<Vec<_>>();
    seeds.extend([
        601491366, 775365019, 661718012, 258380279, 1045363872, 788754710, seeds[1],
    ]);
    let results = std::thread::scope(|scope| {
        let jobs = seeds
            .iter()
            .enumerate()
            .map(|(i, &seed)| {
                scope.spawn(move || {
                    let mut g = Game::setup(
                        if i == 0 {
                            Input::Planted
                        } else {
                            Input::Random(seed)
                        },
                        false,
                    );
                    g.fixture("aim_provider");
                    g.0.eval_json(include_str!("book.lua"), "@book.lua", &Value::Null)
                        .unwrap_or_else(|e| panic!("world {i} seed {seed}: {e}"))
                })
            })
            .collect::<Vec<_>>();
        jobs.into_iter()
            .map(|j| j.join().unwrap())
            .collect::<Vec<_>>()
    });
    for key in ["words", "count"] {
        assert_eq!(results[1][key], results.last().unwrap()[key])
    }
    for want in [
        "all", "vendor", "trainer", "giver", "service", "creature", "object", "todo",
    ] {
        assert!(
            results.iter().any(|r| !r["views"][want].is_null()),
            "no {want} rows"
        );
    }
    for (i, r) in results.iter().enumerate() {
        let words = r["words"]
            .as_array()
            .unwrap()
            .iter()
            .map(|x| x.as_str().unwrap())
            .collect::<Vec<_>>();
        if i == 0 {
            for want in [
                "of 87",
                "SKINNING",
                "IN GROUPS",
                "between",
                "Kill worth",
                "Unseen under",
                "Haul",
                "FROM KILLS",
                "GATHERED",
                "This session",
                "All time",
                "unpriced",
                "YOUR HAUL HERE",
                "MINED",
                "Market",
                "IN YOUR BAGS",
                "Most left",
                "PRICE",
                "History",
                "Usual",
                "Last scan",
                "never read",
                "1 equipped",
                "11 in bags",
                "3 in bank",
                "IN YOUR BANK",
            ] {
                assert!(words.iter().any(|s| s.contains(want)), "missing {want}")
            }
        }
        for t in words {
            let s = design.replace_all(t, "");
            assert!(
                !BANNED.is_match(&s) && !wordy.is_match(&s),
                "world {i}: {t}"
            )
        }
    }
}
