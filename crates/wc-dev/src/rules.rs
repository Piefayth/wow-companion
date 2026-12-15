use crate::{
    lexer::{Code, lex},
    ui::Names,
};
use std::collections::{BTreeSet, HashSet};

pub fn definitions<'a>(raw: &'a str, code: &'a str) -> HashSet<&'a str> {
    let mut names = HashSet::new();
    for m in re!(r"(?m)^([A-Za-z_]\w*)\s*=").captures_iter(code) {
        if !code[m.get(0).unwrap().end()..].starts_with('=') {
            names.insert(m.get(1).unwrap().as_str());
        }
    }
    names.extend(
        re!(r"(?m)^function\s+([A-Za-z_]\w*)\b")
            .captures_iter(code)
            .map(|m| m.get(1).unwrap().as_str()),
    );
    names.extend(
        re!(r#"CreateFrame\(\s*"[^"]*"\s*,\s*"([A-Za-z_]\w*)""#)
            .captures_iter(raw)
            .map(|m| m.get(1).unwrap().as_str()),
    );
    names
}

fn bare(prefix: &str) -> bool {
    !prefix
        .chars()
        .next_back()
        .is_some_and(|c| crate::word(c) || matches!(c, '.' | ':'))
}

pub struct Diagnostic(pub usize, pub &'static str, pub String);

pub fn check(rel: &str, raw: &str, code: &Code, module: bool, reads: bool, names: &Names) -> Vec<Diagnostic> {
    let mut out = Vec::new();
    let mut secure = HashSet::new();
    if raw.contains("SecureActionButtonTemplate") {
        secure.extend(
            re!(r#"\b([A-Za-z_]\w*)\s*=\s*[^\n]*CreateFrame\(\s*"Button"[^\n]*SecureActionButtonTemplate"#)
                .captures_iter(raw)
                .map(|m| m.get(1).unwrap().as_str()),
        );
    }
    for (index, (line, rawline)) in code.text.split('\n').zip(raw.split('\n')).enumerate() {
        // Every remaining addon rule requires a call or member access.
        if !module
            && !reads
            && !line.contains(['.', ':', '('])
            && !rawline.contains("hooksecurefunc")
            && !rawline.contains("CreateFrame")
        {
            continue;
        }
        let mut report = |rule: &'static str, message: String| {
            if !code
                .waivers
                .iter()
                .any(|(n, r)| *n == index && (r.is_empty() || r == rule))
            {
                out.push(Diagnostic(index + 1, rule, message));
            }
        };
        if line.contains('(') {
            let pattern = re!(
                r"\b(ChatFrame_OpenChat|ChatFrameUtil\.OpenChat|ChatFrameUtil\.ActivateChat|ChatEdit_ActivateChat|CloseAllBags|OpenAllBags|ToggleAllBags|ToggleBackpack|ToggleBag|OpenBag|CloseBag|ToggleBackpack_Combined|ToggleCharacter|ToggleSpellBook|ToggleFriendsFrame|ToggleGameMenu|ToggleWorldMap|ToggleQuestLog|ToggleCollectionsJournal)\s*\("
            );
            for m in pattern.captures_iter(line) {
                report(
                    "open-blizzard",
                    format!("{}() opens or closes Blizzard's window from our code", &m[1]),
                );
            }
        }
        if line.contains('.') && line.contains('=') {
            for m in re!(r"\b([A-Z][A-Za-z0-9_]*)\s*\.\s*([A-Za-z_]\w*)\s*=").captures_iter(line) {
                let full = m.get(0).unwrap();
                let name = &m[1];
                if bare(&line[..full.start()])
                    && !line[full.end()..].starts_with('=')
                    && !names.ours.contains(name)
                    && !matches!(
                        name,
                        "SlashCmdList" | "StaticPopupDialogs" | "UISpecialFrames" | "UIPanelWindows"
                    )
                {
                    report(
                        "blizzard-write",
                        format!(
                            "sets {name}.{}: a table our files don't define (Blizzard's, or left from an old version)",
                            &m[2]
                        ),
                    );
                }
            }
        }
        if line.contains(':') {
            let pattern = re!(
                r"\b([A-Z][A-Za-z0-9_]*)\s*:\s*(Show|Hide|SetShown|SetScript|SetPoint|ClearAllPoints|SetAllPoints|SetParent|SetAlpha|SetAttribute|SetSize|SetWidth|SetHeight|EnableMouse|SetFrameStrata|SetFrameLevel|RegisterForClicks|UnregisterAllEvents|UnregisterEvent|SetScale|SetMovable|SetClampedToScreen|Raise|Lower)\s*\("
            );
            for m in pattern.captures_iter(line) {
                let name = &m[1];
                if bare(&line[..m.get(0).unwrap().start()])
                    && !names.ours.contains(name)
                    && !matches!(
                        name,
                        "GameTooltip"
                            | "ItemRefTooltip"
                            | "ShoppingTooltip1"
                            | "ShoppingTooltip2"
                            | "EmbeddedItemTooltip"
                    )
                {
                    report(
                        "blizzard-call",
                        format!(
                            "{name}:{}(): a frame our files don't define (Blizzard's, or left from an old version)",
                            &m[2]
                        ),
                    );
                }
            }
        }
        let custom_nav = re!(
            r"(?:\.\s*useCustomNavigation|[.:]\s*(?:FocusGamepad|UnfocusGamepad))\s*=(?:[^=]|$)|\bfunction\s+[\w.:]*[.:](?:FocusGamepad|UnfocusGamepad)\b"
        );
        if custom_nav.is_match(line) {
            report(
                "custom-nav",
                "useCustomNavigation/FocusGamepad/UnfocusGamepad on our frame taints the focus switch".into(),
            );
        }
        if re!(r"TriggerEvent\s*\(").is_match(line)
            && re!(r#"TriggerEvent\s*\(\s*["'](UIParentPanelManager|ContainerFrame)\."#).is_match(rawline)
        {
            report(
                "panel-event",
                "fires the panel manager's or bags' event from our code".into(),
            );
        }
        if !secure.is_empty()
            && re!(r"\b([A-Za-z_]\w*)\s*:\s*RegisterForClicks\s*\(")
                .captures(line)
                .is_some_and(|m| secure.contains(&m[1]))
            && re!(r#"RegisterForClicks\s*\(\s*["']AnyUp["']\s*\)"#).is_match(rawline)
        {
            report(
                "click-edge",
                "a secure action button on \"AnyUp\" alone: its macro never runs; register \"AnyDown\"".into(),
            );
        }
        if !module
            && (re!(r"(?:^|[^\w.:])print\s*\(").is_match(line)
                || !matches!(rel, "addon/WowCompanion/Board.lua" | "addon/SimpleController/Core.lua")
                    && re!(r"\b(DEFAULT_CHAT_FRAME|SELECTED_CHAT_FRAME|ChatFrame\d+)\s*:\s*AddMessage\s*\(")
                        .is_match(line))
        {
            report(
                "chat-print",
                "writes Blizzard's chat frame outside WC.Say/WC.Problem (Board.lua) and SimpleController.Say".into(),
            );
        }
        if module && re!(r"\b(SmartNavigation_MarkFrameFocusable|ShowUIPanel)\s*\(|UIPanelWindows\s*\[").is_match(line)
        {
            report(
                "module-window",
                "a controller-managed window in a module (modules run force-tainted)".into(),
            );
        }
        if let Some(m) = re!(r"\bhooksecurefunc\s*\(\s*(C_\w+)\s*,").captures(line) {
            report(
                "api-hook",
                format!(
                    "hooks a function of {}: an addon's call then goes through our wrapper (blocked or refused); read the game's events",
                    &m[1]
                ),
            );
        }
        if let Some(m) = re!(r#"\bhooksecurefunc\s*\(\s*["']([A-Za-z_]\w*)["']"#).captures(rawline) {
            if names.api.contains(&m[1]) {
                report(
                    "api-hook",
                    format!(
                        "hooks the game's own {}: an addon's call then goes through our wrapper; read the game's events",
                        &m[1]
                    ),
                );
            }
        }
        if let Some(m) = re!(r"(?:^|[^\w.:])(EditMacro|SetMacroSpell|SetMacroItem)\s*\(").captures(line) {
            report(
                "macro-edit",
                format!(
                    "{}() at runtime: Blizzard's bars update inside the call, which runs as ours (game-code-rules: nothing of ours in Blizzard's shared state)",
                    &m[1]
                ),
            );
        }
        if !rel.contains("SimpleController") && rawline.contains("CreateFrame") {
            if let Some(start) = re!(r"CreateFrame\s*\(").find(rawline) {
                let mut last = None;
                let mut fields = rawline[start.end()..].split(['"', '\'']);
                fields.next();
                fields.next_back();
                for field in fields {
                    for hit in re!(r"ActionBarButton\w*Template|ActionButtonTemplate").find_iter(field) {
                        if hit.as_str() != "ActionButtonTemplate" || !field[..hit.start()].ends_with("Secure") {
                            last = Some(hit.as_str().to_owned());
                        }
                    }
                }
                if let Some(name) = last {
                    report(
                        "bar-template",
                        format!(
                            "a frame from {name}: it joins Blizzard's button lists (game-code-rules), use the suite's ActionButton"
                        ),
                    );
                }
            }
        }
        if reads {
            if let Some(m) = re!(r"\b(C_\w+\s*\.\s*\w+|Unit[A-Z]\w*|GetPlayerFacing|issecretvalue)\b")
                .find_iter(line)
                .find(|m| bare(&line[..m.start()]) && m.as_str().split('.').next().unwrap().trim_end() != "C_Timer")
            {
                report(
                    "game-read",
                    format!(
                        "{}: a read of the game outside the addon's Game.lua, which turns hidden (secret) answers into unknown",
                        m.as_str()
                    ),
                );
            }
        }
        if rel != "addon/WowCompanion/Engine.lua" && !line.contains("hooksecurefunc") && line.contains('(') {
            for m in re!(r"([.:]\s*)?(\b[A-Za-z_]\w*)\s*\(").captures_iter(line) {
                let name = &m[2];
                let prefix = &line[..m.get(0).unwrap().start()];
                let method = m.get(1).is_some()
                    && names.methods.contains(name)
                    && !prefix
                        .strip_suffix("WC")
                        .is_some_and(|p| !p.chars().next_back().is_some_and(crate::word));
                if method || names.locked.contains(name) && bare(&line[..m.get(2).unwrap().start()]) {
                    report(
                        "engine-only",
                        format!("{name}() is refused to addons in a fight; outside Engine.lua: use its helpers"),
                    );
                    break;
                }
            }
        }
    }
    // A shipped reader takes the player's side (WC.Market.Home(), the game's own faction), never a
    // faction written into a call: Loot priced every player's drops at the Horde house (2026-12-15).
    if !module {
        let mut open = Vec::new();
        let mut prev = "";
        for t in &code.tokens {
            match t.s {
                "(" | "{" | "[" => open.push(t.s),
                ")" | "}" | "]" => {
                    open.pop();
                }
                _ => {}
            }
            if let Some(name) = t.literal().filter(|s| matches!(*s, "Horde" | "Alliance" | "Neutral"))
                && matches!(prev, "(" | ",")
                && open.last() == Some(&"(")
                && !code.waivers.iter().any(|(n, r)| *n == t.line - 1 && (r.is_empty() || r == "faction-literal"))
            {
                out.push(Diagnostic(
                    t.line,
                    "faction-literal",
                    format!("\"{name}\" written into a call: a shipped reader takes the player's own side or house"),
                ));
            }
            prev = t.s;
        }
    }
    out
}

pub fn control(names: &mut Names, raw: &str) -> bool {
    let rules = [
        "open-blizzard",
        "blizzard-write",
        "blizzard-call",
        "custom-nav",
        "panel-event",
        "click-edge",
        "chat-print",
        "module-window",
        "engine-only",
        "api-hook",
        "game-read",
        "macro-edit",
        "bar-template",
        "faction-literal",
    ];
    let mut want = BTreeSet::new();
    for (i, line) in raw.lines().enumerate() {
        for m in re!(r"--\s*([a-z-]+)").captures_iter(line) {
            if rules.contains(&&m[1]) {
                want.insert((i + 1, m.get(1).unwrap().as_str()));
            }
        }
    }
    let probe = "UIPanelWindows['Control'] = {}\nprint('module record')";
    let module = check("control.lua", probe, &lex(probe), true, false, names);
    if !matches!(module.as_slice(), [Diagnostic(1, "module-window", _)]) {
        let actual = module
            .iter()
            .map(|d| format!("({}, '{}')", d.0, d.1))
            .collect::<Vec<_>>();
        println!("module control failed [{}]", actual.join(", "));
        return false;
    }
    let missing: BTreeSet<_> = rules
        .into_iter()
        .filter(|&r| r != "module-window" && !want.iter().any(|(_, rule)| *rule == r))
        .collect();
    if !missing.is_empty() {
        println!(
            "no positive control for ['{}']",
            missing.into_iter().collect::<Vec<_>>().join("', '")
        );
        return false;
    }
    let code = lex(raw);
    names
        .ours
        .extend(definitions(raw, &code.text).into_iter().map(String::from));
    let got: BTreeSet<_> = check("tools/luarules_control.lua", raw, &code, false, true, names)
        .into_iter()
        .map(|d| (d.0, d.1))
        .collect();
    for (line, rule) in want.difference(&got) {
        println!("MISSED  line {line}: {rule}");
    }
    for (line, rule) in got.difference(&want) {
        println!("EXTRA   line {line}: {rule}");
    }
    println!(
        "self-test: {}/{} caught, {} extra",
        want.intersection(&got).count(),
        want.len(),
        got.difference(&want).count()
    );
    want == got
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exemptions_are_scoped() {
        let mut names = Names::default();
        names.methods.insert("FrameHidden".into());
        let src = "WC.FrameHidden(f)\nx:FrameHidden()\nprint(1) -- rules: ok(chat-print)\nB.x==1\nC_Timer.After()\nC_TimerOther.Foo()\nEditMacro(1) -- rules: ok(chat-print)\n";
        let hits = check("addon/test.lua", src, &lex(src), false, true, &names);
        let actual: Vec<_> = hits.into_iter().map(|d| (d.0, d.1)).collect();
        assert_eq!(actual, [(2, "engine-only"), (6, "game-read"), (7, "macro-edit")]);
    }

    #[test]
    fn control_markers_cover_all_rules() {
        let mut names = Names::default();
        names.locked.insert("SmartNavigation_MarkFrameFocusable".into());
        names.api.insert("JumpOrAscendStart".into());
        names.ours.insert("WowCompanionDB".into());
        assert!(control(&mut names, include_str!("../../../tools/luarules_control.lua")));
    }
}
