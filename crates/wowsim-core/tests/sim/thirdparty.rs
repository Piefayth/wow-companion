use super::*;
#[path = "../client/fidelity.rs"]
mod fidelity;
use pack::ui::flavor;

fn installed(name: &str) -> Option<PathBuf> {
    installation::addons().ok().filter(|dir| wowsim_core::record::is_dir(dir.join(name)))
}
fn staged() -> PathBuf {
    installation::checkout().unwrap().join("target/compat-addons")
}
use platform::{UI, text};
fn xml(path: &Path) -> V {
    pack::ui::xml(path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

fn load(path: &Path, dir: &Path, out: &mut Vec<V>) {
    if !wowsim_core::record::is_file(&path) {
        return;
    }
    let name = path.strip_prefix(dir).unwrap().to_string_lossy().replace('\\', "/");
    if name == "WowCompanion_Agent/Modules.lua" {
        return;
    }
    if path.extension().is_some_and(|x| x.eq_ignore_ascii_case("lua")) {
        use base64::{Engine, engine::general_purpose::STANDARD};
        let bytes = wowsim_core::record::read(path).unwrap();
        let src = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes);
        out.push(json!({"name":name,"source":STANDARD.encode(src)}));
        return;
    }
    fn expand(node: &V, path: &Path, dir: &Path, out: &mut Vec<V>) {
        for child in node["children"].as_array().unwrap() {
            match child["tag"].as_str().unwrap() {
                "Include" | "Script" if child["a"]["file"].is_string() => load(
                    &path
                        .parent()
                        .unwrap()
                        .join(child["a"]["file"].as_str().unwrap().replace('\\', "/")),
                    dir,
                    out,
                ),
                "ScopedModifier" => expand(child, path, dir, out),
                _ => out.push(child.clone()),
            }
        }
    }
    expand(&xml(path), path, dir, out)
}
fn specs(dir: &Path, accept: impl Fn(&str) -> bool) -> BTreeMap<String, V> {
    let mut all = BTreeMap::new();
    for e in wowsim_core::record::read_dir(dir).unwrap() {
        let e = e.unwrap();
        let name = e.file_name().into_string().unwrap();
        if !accept(&name) {
            continue;
        }
        let Some(toc) = ["", "_Vanilla", "_Classic", "_Mainline"]
            .map(|s| e.path().join(format!("{name}{s}.toc")))
            .into_iter()
            .find(|p| wowsim_core::record::is_file(&p))
        else {
            continue;
        };
        let mut meta = BTreeMap::new();
        let mut files = vec![];
        let mut required = vec![];
        let mut optional = vec![];
        for line in text(&toc).lines().map(str::trim).filter_map(flavor) {
            if let Some((k, v)) = line.strip_prefix("##").and_then(|l| l.split_once(':')) {
                let k = k.trim();
                let deps = v.split(',').map(str::trim).filter(|s| !s.is_empty()).map(String::from);
                if k.starts_with("Dep") || k == "RequiredDeps" {
                    required.extend(deps)
                } else if k == "OptionalDeps" {
                    optional.extend(deps)
                }
                meta.insert(k.to_lowercase(), v.trim().to_string());
            } else if !line.starts_with('#')
                && (line.to_lowercase().ends_with(".lua") || line.to_lowercase().ends_with(".xml"))
            {
                load(&e.path().join(line.replace('\\', "/")), dir, &mut files);
            }
        }
        all.insert(
            name,
            json!({"meta":meta,"requires":required,"optional":optional,"files":files}),
        );
    }
    all
}

fn eager(all: &BTreeMap<String, V>) -> Vec<&str> {
    all.iter()
        .filter(|(_, s)| {
            !matches!(
                s["meta"]["loadondemand"]
                    .as_str()
                    .unwrap_or("")
                    .to_ascii_lowercase()
                    .as_str(),
                "1" | "yes" | "true"
            )
        })
        .map(|(k, _)| k.as_str())
        .collect()
}

fn run(specs: &BTreeMap<String, V>, roots: &[&str], ui: bool, script: &str) {
    let mut sim = platform(specs, roots, ui);
    sim.exec_host(script, "@interaction").unwrap();
    sim.exec_host("Clean()", "@check").unwrap();
}

fn platform(specs: &BTreeMap<String, V>, roots: &[&str], ui: bool) -> Simulator {
    let mut sim = platform::platform();
    wowsim_core::offline::public_player(&mut sim).unwrap();
    let bliz=&*UI;
    for file in include_str!("shared_templates.txt").lines() {
        let path = bliz.join(file);
        if wowsim_core::record::is_file(&path) {
            sim.call_host_chunk_json("Templates(...)", "@templates", &xml(&path))
                .unwrap();
        }
    }
    sim.exec_host("Inventory()", "@inventory").unwrap();
    if ui {
        sim.call_host_chunk_json(include_str!("blizzard_ui.lua"), "@blizzard_ui", &json!({}))
            .unwrap();
    }
    sim.call_host_chunk_json(
        &format!(
            "local function install(...)\n{}\nend\n{}",
            include_str!("../../src/addons.lua"),
            include_str!("compat.lua")
        ),
        "@compat",
        &json!([specs, roots]),
    )
    .unwrap();
    sim
}

#[test]
fn layerswap() {
    if let Some(dir) = installed("LayerSwap") {
        run(
            &specs(&dir, |n| n == "LayerSwap"),
            &["LayerSwap"],
            false,
            "Slash('/ls') Settle(.1)",
        )
    }
}
#[test]
fn dungeonnav() {
    if let Some(dir) = installed("DungeonNav") {
        run(
            &specs(&dir, |n| n == "DungeonNav"),
            &["DungeonNav"],
            false,
            "Slash('/dnav') Settle(.1) Click('Razorclaw the Butcher') Settle(.05) Click('3D') Settle(.05)",
        )
    }
}
#[test]
fn polestar() {
    let Some(dir) = installed("Polestar") else {
        return;
    };
    let all = specs(&dir, |n| n.starts_with("Polestar"));
    let names: Vec<_> = all.keys().map(String::as_str).collect();
    assert!(names.len() >= 3);
    for label in ["Start guide", "Browse guides"] {
        run(
            &all,
            &names,
            false,
            &format!(
                "assert(C_AddOns.LoadAddOn('Polestar_Nav_Kalimdor')) assert(C_AddOns.LoadAddOn('Polestar_Guides_Horde')) Settle(.1) Click('{label}') Settle(.1)"
            ),
        );
    }
}
#[test]
fn auctionator() {
    if let Some(dir) = installed("Auctionator") {
        run(
            &specs(&dir, |n| n == "Auctionator"),
            &["Auctionator"],
            false,
            r#"
            AuctionHouseFrame:Show()
            Event("PLAYER_INTERACTION_MANAGER_FRAME_SHOW",Enum.PlayerInteractionType.Auctioneer)
            Event("AUCTION_HOUSE_SHOW")
            Settle(.2)
            for _,tab in ipairs({"Shopping","Selling","Cancelling"}) do Click(tab) Settle(.05) end
        "#,
        )
    }
}
#[test]
fn ellesmere() {
    let dir = staged().join("EllesmereAddOns");
    if !wowsim_core::record::is_dir(&dir) {
        return;
    }
    let all = specs(&dir, |_| true);
    let eager = eager(&all);
    assert_eq!(eager.len(), 20);
    run(
        &all,
        &eager,
        true,
        r#"
        EllesmereUIDB = EllesmereUIDB or {}
        EllesmereUIDB.setupWizardDone=true
        EllesmereUI._setupWizardDue=nil
        EllesmereUI._setupWizardActive=nil
        SlashCmdList.EUIOPTIONS("")
        Settle(.05,function() return C_AddOns.IsAddOnLoaded("EllesmereUIOptions") and EllesmereUI:IsShown() end)
        assert(C_AddOns.IsAddOnLoaded("EllesmereUIOptions"))
        assert(EllesmereUI:IsShown())
        for _,label in ipairs({"Cooldown Manager","Unit Frames"}) do
            Click(label)
            Settle(.05,function() return EllesmereUI:GetActivePage()~=nil end)
            assert(EllesmereUI:GetActivePage()~=nil)
        end
    "#,
    )
}
#[test]
fn elvui() {
    let dir = staged().join("ElvUI_Packaged");
    if wowsim_core::record::is_dir(&dir) {
        run(
            &specs(&dir, |_| true),
            &["ElvUI_Libraries", "ElvUI"],
            true,
            r#"
        Settle(.2,function() return ElvUI[1].Initialized end)
        assert(ElvUI[1].Initialized)
        Clean()
        Slash("/ec")
        Settle(.2,function() return C_AddOns.IsAddOnLoaded("ElvUI_Options") and ElvUI[1].Libs.AceConfigDialog.OpenFrames.ElvUI end)
        assert(C_AddOns.IsAddOnLoaded("ElvUI_Options"))
        assert(ElvUI[1].Libs.AceConfigDialog.OpenFrames.ElvUI~=nil)
    "#,
        )
    }
}

#[test]
fn companion_stack() {
    let all = specs(&root(), |n| {
        !n.starts_with("WowCompanion_Walk")
            && ["WowCompanion", "SimpleController", "Compendium_", "Harvest"]
                .iter()
                .any(|p| n.starts_with(p))
    });
    let eager = eager(&all);
    assert!(eager.len() >= 24);
    let sc: Vec<_> = eager.iter().filter(|n| n.starts_with("SimpleController")).collect();
    assert!(sc.len() >= 8);
    let mut sim = platform(&all, &eager, false);
    sim.call_chunk_json(
        "for _,name in ipairs(...) do assert(C_AddOns.IsAddOnLoaded(name),name) end",
        "@controller",
        &json!(sc),
    ).unwrap();
    sim.exec(r#"Settle(.1)
local controller = C_AddOns.GetAddOnLocalTable("SimpleController")
assert(controller.Needed())
local built = false
controller.EachActionButton(function(button)
    assert(button.IconMask and button.Count and button.cooldown)
    built = true
end)
assert(built)
assert(SimpleControllerKeyboard~=nil and SimpleControllerRing~=nil and SimpleControllerBagsFrame~=nil)
assert(not SimpleControllerGroupParty1.leader:IsShown())
Clean()"#).unwrap();
    sim.exec(include_str!("forbidden_trade.lua")).unwrap();
}
