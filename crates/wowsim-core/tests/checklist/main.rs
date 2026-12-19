#![cfg(feature = "lua")]
use regex::Regex;
use serde_json::{Value, json};
use std::{
    cell::RefCell,
    fs,
    ops::{Deref, DerefMut},
    path::Path,
    sync::LazyLock,
};
use wowsim_core::vm::Snapshot;
mod support;
#[path = "../shared/limits.rs"]
mod limits;
use support::*;
mod journal;
use journal::Random;
mod atoms;
mod characterization;
mod compendium;
mod coverage;
mod window;
mod motion;

fn engine() -> String {
    let src = addon("WowCompanion/Engine.lua");
    let mut code = String::from(
        "WINDOW=CreateFrame('Frame',nil,UIParent) WELL=CreateFrame('Frame',nil,WINDOW)
        GamepadMode={FrameControlsManager={isUIFocused=true,focusedFrame=WINDOW}}
        InputUtil={IsGamepadUIEnabled=function() return true end}\n",
    );
    for name in [
        "local function manager",
        "function WC.IsFocused",
        "function WC.ChildFrame",
        "function WC.ObjectiveName",
        "function WC.CombatOff",
    ] {
        let i = src.find(&format!("{name}(")).unwrap();
        let indent = src[..i].rsplit_once('\n').unwrap().1;
        let end = format!("\n{indent}end\n");
        code.push_str(src[i..].split_once(&end).unwrap().0);
        code.push_str(&end);
    }
    code.push_str(block(&src, "gate"));
    code.push_str(
        "\nfunction WC.InCombat() return InCombatLockdown()==true end
    function WC.AfterCombat(fn) fn() end
    function WC.Problem(text) error(text,0) end",
    );
    code
}

impl Game {
    fn toc(&mut self, dir: &str) {
        for name in addon(&format!("{dir}/{dir}.toc"))
            .lines()
            .filter_map(|s| s.trim().strip_suffix(".lua"))
        {
            self.files(dir, name)
        }
    }

    fn ui() -> Self {
        let mut g = Self::new();
        g.exec("function Known(k) return UIParent[k]~=nil end");
        g.exec(include_str!("../../../../tools/luagame_ui.lua"));
        g.exec(
            "UIParent._pw,UIParent._ph=1280,800
            C_AddOns.LoadAddOn=function() return false,'MISSING' end
            C_AddOns.IsAddOnLoaded=function() return false end",
        );
        g.fixture("debugstack");
        g
    }
    fn setup(input: Input, claims: bool) -> Self {
        let mut g = Self::journal_world(&input, "");
        if claims {
            g.claims()
        }
        if matches!(input, Input::Packs | Input::Coverage) {
            g.packs()
        }
        g.checklist();
        if !matches!(input, Input::Packs | Input::Checkpoint) {
            g.window()
        }
        if claims {
            g.reindex()
        }
        g
    }
    /// Base UI + WowCompanion + Harvest/Model + static Compendium_Professions table, ready to
    /// snapshot and restore across worlds without reparsing ~1 MB of Lua on every test.
    fn journal_world_base() -> Self {
        static ENGINE: LazyLock<String> = LazyLock::new(engine);
        let mut g = Self::ui();
        g.exec("MAP,CHILD,PARENT,NEIGHBOUR,MW,MH=7,9,1,77,380,260
            local instructionClock = debugprofilestop
            function useClock()
                debug.counter()
                debugprofilestop = instructionClock
            end
            debug.counter(false)
            C_Texture.GetAtlasInfo = function() return { width = 32, height = 32 } end");
        g.fixture("game");
        g.exec("HIDE,TIPS,SEED={},'whole',71346");
        g.fixture("secrets");
        g.exec(&ENGINE);
        g.files("WowCompanion","Background ItemNames Style StyleControls StyleTip StyleSummary StyleList Motion LiveValue Row PageChrome");
        g.exec("STYLE_MONEY=WC.Style.Money WC.Style.Money=function(c) return math.floor(c+0.5)..'c' end");
        g.files("WowCompanion", "Nav Chart Aim Pages");
        g.files("Harvest", "Model");
        g.toc("Compendium_Professions");
        g
    }
    fn init_journal(&mut self, input: &Input) {
        let mut rng = Random::new(match input {
            Input::Random(seed) => *seed,
            Input::Packs | Input::Checkpoint => 17,
            Input::Coverage => 0,
            Input::Journal(_, seed) => *seed,
            _ => 71346,
        });
        self.set("SEED", &json!(rng.below(1 << 30)));
        if !matches!(input, Input::Planted) {
            rng.visibility(self)
        }
        match input {
            Input::Random(_) => rng.journal(self),
            Input::Planted => self.fixture("planted"),
            Input::Journal(chunks, _) => {
                self.set("chunks", chunks);
                self.exec("NOW=1000 for _,c in ipairs(chunks) do NOW=NOW+10*#c end")
            }
            Input::Packs | Input::Checkpoint | Input::Coverage => self.exec("NOW,chunks=1000,{}"),
        }
        self.exec(
            "HarvestDB={on=true,seq=#chunks,chunks=chunks} HarvestCharacterDB={id='c1'} WCPins={}",
        );
        self.fixture("book_loot");
    }
    fn journal_world(input: &Input, before_load: &str) -> Self {
        static ENGINE: LazyLock<String> = LazyLock::new(engine);
        let mut g = if before_load.is_empty() {
            Self::journal_world_base()
        } else {
            let mut g = Self::ui();
            g.exec("MAP,CHILD,PARENT,NEIGHBOUR,MW,MH=7,9,1,77,380,260");
            g.fixture("game");
            g.exec(before_load);
            g.exec("HIDE,TIPS,SEED={},'whole',71346");
            g.fixture("secrets");
            g.exec(&ENGINE);
            g.files("WowCompanion","Background ItemNames Style StyleControls StyleTip StyleSummary StyleList Motion LiveValue Row PageChrome");
            g.exec("STYLE_MONEY=WC.Style.Money WC.Style.Money=function(c) return math.floor(c+0.5)..'c' end");
            g.files("WowCompanion", "Nav Chart Aim Pages");
            g.files("Harvest", "Model");
            g.toc("Compendium_Professions");
            g
        };
        g.init_journal(input);
        g
    }
    fn claims(&mut self) {
        self.files("WowCompanion_Items", "Items");
        self.fixture("claims");
    }
    fn packs(&mut self) {
        self.toc("Compendium_EGLink");
        self.toc("Compendium_DropTables");
    }
    fn checklist(&mut self) {
        self.toc("Harvest_Checklist");
        self.exec("if WALK then for k,v in pairs(WALK) do HarvestChecklist.Sources[k]=v end end");
    }
    fn window(&mut self) {
        self.toc("WowCompanion_Compendium");
        self.fixture("build");
    }
    fn projection(&mut self) {
        let g = self;
        g.exec("PROJECT={}");
        for name in ["Book", "Claims", "Find", "BookFormat", "BookIndex"] {
            g.set(
                &format!("PROJECT.{name}"),
                &json!(addon(&format!("Harvest_Checklist/{name}.lua"))),
            );
        }
        g.fixture("project");
    }
    fn reindex(&mut self) {
        self.projection();
        self.exec("reindex('CompendiumEGLink') reindex('CompendiumDropTables')");
    }
}
enum Input {
    Planted,
    Random(u32),
    Journal(Value, u32),
    Packs,
    Coverage,
    Checkpoint,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Preset {
    Planted,
    Claimed,
    Empty,
    Blank,
    HeadlessPlanted,
}

impl Preset {
    fn build(self) -> Game {
        match self {
            Preset::Planted => Game::setup(Input::Planted, false),
            Preset::Claimed => Game::setup(Input::Planted, true),
            Preset::Empty => Game::setup(Input::Journal(json!([]), 17), false),
            Preset::Blank => {
                let mut g = Game::journal_world(&Input::Checkpoint, "");
                g.checklist();
                g
            }
            Preset::HeadlessPlanted => {
                let mut g = Game::journal_world(&Input::Planted, "");
                g.checklist();
                g
            }
        }
    }
}

thread_local! {
    static GAME_POOL: RefCell<Vec<(Preset, Game, Snapshot)>> = const { RefCell::new(Vec::new()) };
}

/// Thread-local snapshot-restored `Game`: restores a pre-booted VM in <1ms instead of reparsing
/// ~1.7 MB of Lua on every test, and returns it to the thread pool on drop.
struct PooledGame {
    preset: Preset,
    inner: Option<(Game, Snapshot)>,
}

impl PooledGame {
    fn take(preset: Preset) -> Self {
        let existing = GAME_POOL.with(|pool| {
            let mut pool = pool.borrow_mut();
            pool.iter()
                .position(|(p, _, _)| *p == preset)
                .map(|i| pool.swap_remove(i))
        });
        let (mut game, snap) = match existing {
            Some((_, mut game, snap)) => {
                game.0.restore(&snap);
                (game, snap)
            }
            None => {
                let game = preset.build();
                let snap = game.0.snapshot();
                (game, snap)
            }
        };
        let _ = &mut game;
        Self {
            preset,
            inner: Some((game, snap)),
        }
    }
}

impl Deref for PooledGame {
    type Target = Game;
    fn deref(&self) -> &Game {
        &self.inner.as_ref().unwrap().0
    }
}

impl DerefMut for PooledGame {
    fn deref_mut(&mut self) -> &mut Game {
        &mut self.inner.as_mut().unwrap().0
    }
}

impl Drop for PooledGame {
    fn drop(&mut self) {
        if std::thread::panicking() {
            return;
        }
        if let Some((game, snap)) = self.inner.take() {
            GAME_POOL.with(|pool| {
                let mut pool = pool.borrow_mut();
                if !pool.iter().any(|(p, _, _)| *p == self.preset) {
                    pool.push((self.preset, game, snap));
                }
            });
        }
    }
}

/// Respect `RUST_TEST_THREADS` (set by `wc-tickets`) for inner Rayon pools so a single test
/// never oversubscribes 24 VMs and blows RAM when the ticket budget is smaller.
fn test_threads() -> usize {
    std::env::var("RUST_TEST_THREADS")
        .ok()
        .and_then(|s| s.parse::<usize>().ok())
        .filter(|&n| n > 0)
        .unwrap_or_else(|| {
            std::thread::available_parallelism()
                .map(usize::from)
                .unwrap_or(4)
        })
        .clamp(1, 8)
}

#[path = "../shared/temp.rs"]
mod temp;
mod cache;

mod geometry;
mod properties;

impl Random {
    pub fn journal(&mut self, g: &mut Game) {
        let chars=["c1","c2"].map(|character|json!({"kind":"session","schema":7,"character":character,
 "class":self.pick(&[1,11]),"race":self.pick(&[1,2,95]),"faction":self.pick(&["Alliance","Horde"]),
 "nameplateMaxDistance":"45","nameplateShowFriendlyNpcs":"1","nameplateShowEnemies":"1","nameplateShowEnemyMinus":"1","nameplateShowAll":"1"}));
        let mut chunks = vec![];
        for t in 1..=self.int(1, 4) {
            let mut header = chars[self.pick(&[0, 0, 1])].clone();
            header["time"] = json!(1000 * t);
            header["level"] = json!(self.int(1, 12));
            let mut lines = vec![header];
            for i in 0..self.int(5, 40) {
                let npc = self.pick(&[1, 2, 3, 4, 5, 6, 7, 8, 50]);
                let obj = self.int(101, 104);
                let mut r = self.record(7, npc, obj);
                if i == 0 && r["kind"] == "done" {
                    r["base"] = json!(true)
                }
                lines.push(r)
            }
            chunks.push(lines);
        }
        g.set("chunks", &json!(chunks));
        g.exec(
            r#"for i,lines in ipairs(chunks) do
 for j,r in ipairs(lines) do lines[j]=Harvest.Model.Line(r,j-1) end
 chunks[i]=table.concat(lines,"\n") end NOW=(#chunks+1)*1000"#,
        );
    }
    pub fn visibility(&mut self, g: &mut Game) {
        let mut hide = json!({});
        if self.unit() < 0.5 {
            let all = self.unit() < 0.25;
            for key in [
                "C_TooltipInfo.GetHyperlink",
                "C_Item.GetItemInfo",
                "C_Item.GetItemNameByID",
                "C_Item.GetItemQualityByID",
                "C_Item.GetItemIconByID",
                "C_Item.GetItemInfoInstant",
                "C_QuestLog.GetTitleForQuestID",
                "C_QuestLog.IsQuestFlaggedCompleted",
                "C_QuestLog.ReadyForTurnIn",
                "C_QuestLog.IsOnQuest",
                "C_Spell.GetSpellName",
                "C_Spell.GetSpellTexture",
                "C_Map.GetPlayerMapPosition",
                "C_Map.GetMapInfoAtPosition",
                "C_Map.GetMapRectOnMap",
                "C_Map.GetWorldPosFromMapPos",
                "C_Map.GetMapChildrenInfo",
                "C_Map.GetMapHighlightInfoAtPosition",
                "C_Map.GetMapArtLayerTextures",
                "C_Map.GetMapArtID",
                "C_CVar.GetCVar",
                "C_Texture.GetAtlasInfo",
                "C_TaxiMap.GetTaxiNodesForMap",
                "C_AreaPoiInfo.GetAreaPOIInfo",
                "C_GamePad.GetDeviceMappedState",
                "UnitClass",
                "UnitFactionGroup",
                "GetPlayerFacing",
            ] {
                if all || self.unit() < 0.4 {
                    hide[key] = json!(true)
                }
            }
        }
        g.set("HIDE", &hide);
        g.set(
            "TIPS",
            &json!(self.pick(&["whole", "one", "empty", "bare"])),
        );
    }
}
