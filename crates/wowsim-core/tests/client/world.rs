use super::*;
#[test]
fn toc_and_dependencies() {
    client(|py| {
        let tmp = py.import("tempfile")?.call_method0("TemporaryDirectory")?;
        let dir: PathBuf = tmp.getattr("name")?.extract()?;
        for (name, headers, body) in [
            ("A", "## Dependencies: B", "local n,t=..."),
            ("B", "## Dependencies: A", "local n,t=..."),
            ("C", "## Dependencies: Missing", "local n,t=..."),
            (
                "First",
                "## SavedVariables: FirstDB",
                "local n,ns=... ns.who=n LOAD_LOG={n}",
            ),
            (
                "Second",
                "## OptionalDeps: First\n## SavedVariables: SecondDB",
                "local n,ns=... ns.who=n LOAD_LOG[#LOAD_LOG+1]=n",
            ),
            (
                "Header",
                "## LoadOnDemand: 1\n## Dependencies: Second",
                "local n=... LOAD_LOG[#LOAD_LOG+1]=n",
            ),
            (
                "Tile",
                "## LoadOnDemand: 1\n## Dependencies: Header",
                "local n=... LOAD_LOG[#LOAD_LOG+1]=n",
            ),
        ] {
            let p = dir.join(name);
            fs::create_dir(&p)?;
            fs::write(
                p.join(format!("{name}.toc")),
                format!("{headers}\n{name}.lua\n"),
            )?;
            fs::write(p.join(format!("{name}.lua")), body)?;
        }
        for (addons, msg) in [(vec!["A", "B"], "DEP_CIRCULAR"), (vec!["C"], "DEP_MISSING")] {
            let s = Sim::new(py, kw!(py, addon_root = path(py, &dir)?, addons = addons))?;
            let e = s.call_method0("boot").unwrap_err();
            assert!(
                e.is_instance_of::<pyo3::exceptions::PyValueError>(py)
                    && e.to_string().contains(msg)
            );
            assert!(s.getattr("loaded_addons")?.is_empty()?);
        }
        let s = Sim::new(
            py,
            kw!(
                py,
                addon_root = path(py, &dir)?,
                addons = vec!["Second", "First"]
            ),
        )?;
        assert!(
            s.call_method1("boot", (false, 0))?
                .getattr("lua_errors")?
                .is_empty()?
        );
        assert_eq!(
            s.getattr("boot_order")?.extract::<Vec<String>>()?,
            ["First", "Second"]
        );
        s.lua(
            r#"local A, player = C_AddOns, UnitGUID("player")
assert(table.concat(LOAD_LOG, ",") == "First,Second")
A.DisableAddOn("Header")
assert(A.DoesAddOnExist("Header") and A.GetAddOnEnableState("Header") == 0)
assert(A.GetAddOnEnableState("Tile") == 2)
for id, expected in pairs({Header="DISABLED", Tile="DEP_DISABLED"}) do
    local ok, why = A.IsAddOnLoadable(id, player, true)
    assert(not ok and why == expected, id .. " offered with disabled header")
    ok, why = A.LoadAddOn(id)
    assert(not ok and why == expected, id .. " loaded with disabled header")
end
assert(not A.IsAddOnLoaded("Header") and not A.IsAddOnLoaded("Tile"))
A.EnableAddOn("Header")
assert(A.IsAddOnLoadable("Header", player, true))
assert(A.IsAddOnLoadable("Tile", player, true))
assert(#LOAD_LOG == 2)
assert(A.LoadAddOn("Tile"))
assert(A.IsAddOnLoaded("Header") and A.IsAddOnLoaded("Tile"))
assert(table.concat(LOAD_LOG, ",") == "First,Second,Header,Tile")"#,
        )?;
        Ok(())
    })
}
#[test]
fn saved_variables() {
    client(|py| {
        let m = py.import("wowsim")?;
        let code = "MyDB = { [\"a\"] = \"hello\", [\"b\"] = \"hello\", [1] = 42, [2] = 42, -- \"ignored\" 999\n }";
        assert!(m.call_method1("count_lua51_constants", (code,))?.eq(6)?);
        let addons = m.call_method1(
            "discover_companion_addons",
            (path(py, root().join("addon"))?,),
        )?;
        assert!(addons.len()? >= 15);
        let s = Sim::new(py, None)?;
        let cold = s.boot()?;
        s.lua(
            r#"WowCompanionDB = WowCompanionDB or {}
WowCompanionDB.simSentinel = { msg = "persisted", count = 7 }
WowCompanionAgentDB = WowCompanionAgentDB or {}
WowCompanionAgentDB.windowSize = 3
WowCompanionNavBind = { zone = "Orgrimmar", x = 50.5 }"#,
        )?;
        let warm = s.call_method0("reload")?;
        for r in [&cold, &warm] {
            for k in [
                "lua_errors",
                "wc_problems",
                "provider_problems",
                "duplicate_files",
            ] {
                assert!(r.getattr(k)?.is_empty()?, "{r}")
            }
            let names = r.getattr("addons_loaded")?;
            assert_eq!(
                names.len()?,
                py.import("builtins")?
                    .getattr("set")?
                    .call1((&names,))?
                    .len()?
            );
        }
        for name in addons.try_iter()? {
            assert!(cold.getattr("addons_loaded")?.contains(name?)?)
        }
        assert!(!warm.getattr("sv_files")?.is_empty()?);
        assert!(
            warm.getattr("max_sv_consts")?
                .lt(m.getattr("LUA51_CONST_LIMIT")?)?
        );
        s.lua("assert(WowCompanionDB.simSentinel.msg=='persisted' and WowCompanionDB.simSentinel.count==7 and WowCompanionAgentDB.windowSize==3 and WowCompanionNavBind.zone=='Orgrimmar')")?;
        Ok(())
    })
}
fn core(py: Python) -> PyResult<Sim> {
    let s = Sim::new(py, kw!(py, addons = vec!["WowCompanion"]))?;
    s.call_method1("boot", (false, 1))?;
    Ok(s)
}
#[test]
fn world_events() {
    client(|py| {
        let m = py.import("wowsim")?;
        let s = core(py)?;
        s.lua(
            r#"EVLOG = {}
local watcher = CreateFrame("Frame")
for _, ev in ipairs({
    "ZONE_CHANGED_NEW_AREA", "PLAYER_MONEY", "BAG_UPDATE", "BAG_UPDATE_DELAYED",
    "PLAYER_EQUIPMENT_CHANGED", "GET_ITEM_INFO_RECEIVED",
    "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_ITEM_LIST_UPDATE",
    "AUCTION_OWNED_LIST_UPDATE", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE",
    "UPDATE_PENDING_MAIL", "MAIL_SEND_SUCCESS", "MERCHANT_SHOW", "MERCHANT_CLOSED",
    "QUEST_ACCEPTED", "QUEST_LOG_UPDATE", "QUEST_TURNED_IN",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_DEAD", "PLAYER_ALIVE"
}) do
    watcher:RegisterEvent(ev)
end
watcher:SetScript("OnEvent", function(_, ev, a1, a2)
    EVLOG[#EVLOG + 1] = ev .. ":" .. tostring(a1) .. ":" .. tostring(a2)
end)"#,
        )?;
        s.call_method1("move_to", (1411, 0.45, 0.25, 1.5, py.None(), "Razor Hill"))?;
        s.lua("assert(GetZoneText()=='Durotar' and GetSubZoneText()=='Razor Hill' and C_Map.GetBestMapForUnit('player')==1411)")?;
        s.call_method1(
            "register_item",
            (99901, "Simulated Arcane Dust", 2, 60, 750, 134400, false),
        )?;
        s.lua("assert(GetItemInfo(99901)==nil and not C_Item.IsItemDataCachedByID(99901))")?;
        assert_eq!(
            s.call_method1("deliver_item_info", (99901,))?
                .extract::<Vec<i32>>()?,
            [99901]
        );
        s.lua("assert(C_Item.IsItemDataCachedByID(99901) and GetItemInfo(99901)=='Simulated Arcane Dust')")?;
        s.money(50000)?;
        s.lua("assert(GetMoney()==50000)")?;
        let (bag, slot): (i32, i32) = s.call_method1("add_bag_item", (8170, 20))?.extract()?;
        s.lua("assert(GetItemCount(8170)==20)")?;
        s.call_method1("equip_item", (16, 99901))?;
        s.lua("assert(GetInventoryItemID('player',16)==99901)")?;
        s.call_method0("open_ah")?;
        s.call_method1(
            "seed_ah_listings",
            (vec![m.getattr("AuctionListing")?.call1((
                101,
                13468,
                1,
                10000,
                15000,
                0,
                "HerbSeller",
            ))?],),
        )?;
        s.lua("assert(GetNumAuctionItems('list')==1)")?;
        s.hardware("PlaceAuctionBid('list',1,15000)")?;
        s.lua("assert(GetMoney()==35000 and GetInboxNumItems()==1)")?;
        s.hardware(&format!("C_Container.PickupContainerItem({bag},{slot}) ClickAuctionSellItemButton() StartAuction(2000,3000,3,20,1)"))?;
        s.lua("assert(GetNumAuctionItems('owner')==1 and GetItemCount(8170)==0)")?;
        s.call_method0("close_ah")?;
        s.call_method0("open_mailbox")?;
        s.call_method1("receive_mail", ("Banker", "Profits", 1234))?;
        s.lua("TakeInboxMoney(1) assert(C_Mail.IsCommandPending() and GetMoney()==35000)")?;
        s.call_method0("tick")?;
        s.lua("assert(GetMoney()==36234) TakeInboxItem(2,1)")?;
        s.call_method0("tick")?;
        s.lua("assert(GetItemCount(13468)==1)")?;
        s.hardware("SendMail('AltChar','Supplies','Enjoy')")?;
        s.call_method0("tick")?;
        assert_eq!(s.world()?.getattr("sent_mail")?.len()?, 1);
        s.call_method0("close_mailbox")?;
        s.call_method1(
            "open_vendor",
            (
                vec![m.getattr("MerchantEntry")?.call1((14047, 500, 5))?],
                true,
                1000,
            ),
        )?;
        s.hardware("BuyMerchantItem(1,2) RepairAllItems()")?;
        s.lua("assert(GetItemCount(14047)==10)")?;
        s.call_method0("close_vendor")?;
        s.call_method1(
            "accept_quest",
            (7001, "Gather Rugged Leather", vec![("Rugged Leather", 10)]),
        )?;
        s.call_method1("update_quest_objective", (7001, 0, 10))?;
        s.lua("assert(C_QuestLog.IsOnQuest(7001))")?;
        s.call_method1("complete_quest", (7001,))?;
        s.lua("assert(C_QuestLog.IsQuestFlaggedCompleted(7001))")?;
        for (method, test) in [
            ("enter_combat", "InCombatLockdown()"),
            ("leave_combat", "not InCombatLockdown()"),
            ("die", "UnitIsDeadOrGhost('player')"),
            ("resurrect", "not UnitIsDeadOrGhost('player')"),
        ] {
            s.call_method0(method)?;
            s.lua(&format!("assert({test})"))?;
        }
        let log = s.lua("return EVLOG")?.call_method0("values")?;
        let lines = py
            .import("builtins")?
            .getattr("list")?
            .call1((log,))?
            .extract::<Vec<String>>()?;
        for prefix in [
            "ZONE_CHANGED_NEW_AREA:",
            "GET_ITEM_INFO_RECEIVED:99901:true",
            "PLAYER_MONEY:",
            "BAG_UPDATE:",
            "PLAYER_EQUIPMENT_CHANGED:16:true",
            "AUCTION_HOUSE_SHOW:",
            "AUCTION_ITEM_LIST_UPDATE:",
            "MAIL_SHOW:",
            "MAIL_SEND_SUCCESS:",
            "MERCHANT_SHOW:",
            "QUEST_ACCEPTED:7001:",
            "QUEST_TURNED_IN:7001:",
            "PLAYER_REGEN_DISABLED:",
            "PLAYER_REGEN_ENABLED:",
            "PLAYER_DEAD:",
            "PLAYER_ALIVE:",
        ] {
            assert!(
                lines.iter().any(|s| s.starts_with(prefix)),
                "{prefix}: {lines:?}"
            )
        }
        Ok(())
    })
}
#[test]
fn combat_and_hardware() {
    client(|py| {
        let s = core(py)?;
        s.lua(
            r#"secBtn = CreateFrame("Button", "M3SecBtn", UIParent, "SecureActionButtonTemplate")
secBtn:SetSize(40, 20)
secBtn:SetAttribute("type", "macro")
secBtn:SetAttribute("macrotext", "/wave")
drvFrame = CreateFrame("Frame", "M3DrvFrame", UIParent)
RegisterStateDriver(drvFrame, "visibility", "[combat] hide; show")"#,
        )?;
        s.lua("assert(drvFrame:IsShown())")?;
        s.call_method0("enter_combat")?;
        s.lua("assert(not drvFrame:IsShown())")?;
        assert!(
            s.getattr("security")?
                .getattr("combat_violations")?
                .is_empty()?
        );
        for code in [
            "secBtn:Show()",
            "secBtn:Hide()",
            "secBtn:SetPoint('CENTER')",
            "secBtn:SetSize(50,50)",
            "secBtn:SetScale(1.2)",
            "secBtn:SetParent(drvFrame)",
            "secBtn:SetAttribute('macrotext','/dance')",
            "secBtn:Disable()",
        ] {
            assert!(
                s.lua(code)
                    .unwrap_err()
                    .to_string()
                    .contains("ADDON_ACTION_BLOCKED"),
                "{code}"
            );
        }
        s.call_method0("leave_combat")?;
        s.lua("assert(drvFrame:IsShown()) secBtn:SetSize(60,30) secBtn:SetAttribute('macrotext','/cheer') assert(secBtn:GetWidth()==60)")?;
        let s = core(py)?;
        let m = py.import("wowsim")?;
        s.call_method1("add_bag_item", (8170, 5))?;
        s.call_method0("open_ah")?;
        s.call_method1(
            "seed_ah_listings",
            (vec![
                m.getattr("AuctionListing")?.call1((1, 8170, 5, 100, 200))?,
            ],),
        )?;
        s.call_method1(
            "open_vendor",
            (vec![m.getattr("MerchantEntry")?.call1((14047, 100, 1))?],),
        )?;
        s.lua(
            r#"hwBtn = CreateFrame("Button", "M3HwBtn", UIParent, "SecureActionButtonTemplate")
hwBtn:SetAttribute("type", "macro")
hwBtn:SetAttribute("macrotext", "/say hi")
HW_CLICKED = 0
hwBtn:SetScript("OnClick", function() HW_CLICKED = HW_CLICKED + 1 end)"#,
        )?;
        for code in [
            "ReloadUI()",
            "PlaceAuctionBid('list',1,200)",
            "StartAuction(100,200,3,1,1)",
            "CancelAuction(1)",
            "SendMail('Alt','Hi','Body')",
            "BuyMerchantItem(1,1)",
            "C_Container.UseContainerItem(0,2)",
            "hwBtn:Click()",
        ] {
            assert!(
                s.lua(code)
                    .unwrap_err()
                    .to_string()
                    .contains("ADDON_ACTION_FORBIDDEN"),
                "{code}"
            );
        }
        s.hardware("hwBtn:Click()")?;
        s.lua("assert(HW_CLICKED==1)")?;
        s.hardware("BuyMerchantItem(1,1)")?;
        s.lua("assert(GetItemCount(14047)==1)")?;
        Ok(())
    })
}
#[test]
fn audit() {
    client(|py| {
        let a = py
            .import("wowsim.security")?
            .call_method1("run_security_audit", (Sim::new(py, None)?.0,))?;
        for k in [
            "combat_trap_enforced",
            "hw_event_trap_enforced",
            "taint_positive_control",
        ] {
            assert!(a.get_item(k)?.is_truthy()?, "{a}")
        }
        for k in [
            "combat_violations",
            "hw_event_violations",
            "taint_writes",
            "draw_loop_parented_frames",
        ] {
            assert!(a.get_item(k)?.eq(0)?, "{a}")
        }
        let s = core(py)?;
        let sec = s.getattr("security")?;
        sec.call_method0("start_draw_tracking")?;
        s.lua("CreateFrame('Frame','BadLeak',UIParent)")?;
        let frames = sec.call_method0("stop_draw_tracking")?;
        assert!(frames.len()? == 1 && frames.get_item(0)?.get_item("name")?.eq("BadLeak")?);
        Ok(())
    })
}
#[test]
fn sandbox() {
    client(|py| {
        let s = Sim::new(
            py,
            kw!(
                py,
                addons = vec![
                    "SimpleController_Wheels",
                    "WowCompanion_Settings",
                    "WowCompanion_Market",
                    "WowCompanion_Agent"
                ]
            ),
        )?;
        s.boot()?;
        s.lua(r#"local code = [[
    assert(WCWheel and type(WCWheel.Set) == "function", "WCWheel missing")
    assert(WC.Style and type(WC.Style.Font) == "function", "WC.Style.Font missing")
    assert(WC.SettingsPage and type(WC.SettingsPage.Add) == "function", "WC.SettingsPage missing")
    assert(WC.Mail and type(WC.Mail.Taking) == "function", "WC.Mail.Taking missing")
    assert(type(WC.Market.Search) == "function", "WC.Market.Search missing")
    WowCompanionAgentDB.probeLog = { "ok" }
    local ok = pcall(function() C_AuctionHouse.SendSearchQuery({ itemID = 2589 }, {}, true) end)
    assert(not ok, "direct C_AuctionHouse.SendSearchQuery must stay refused")
    return "ok"
]]
assert(WC.Link.Dispatch({kind="act", slot="", of=1, steps={{kind="lua", code=code}}}, "Mail.write", "act"))
local runs = WC.Sandbox.Runs()
assert(runs[#runs].outcome == "ran, returned ok", runs[#runs].outcome)
assert(WowCompanionAgentDB.probeLog and WowCompanionAgentDB.probeLog[1] == "ok")"#)?;
        s.clean()
    })
}
fn market(py: Python) -> PyResult<Sim> {
    let s = Sim::new(
        py,
        kw!(
            py,
            addons = vec!["WowCompanion_Market", "WowCompanion_Agent"]
        ),
    )?;
    s.boot()?;
    s.open("Chat")?;
    for row in [
        (2589, "Linen Cloth"),
        (2318, "Light Leather"),
        (4306, "Silk Cloth"),
    ] {
        s.call_method1("register_item", row)?;
    }
    s.world()?.setattr("ah_search_defer", true)?;
    s.call_method0("open_ah")?;
    s.tick(1. / 60., 3)?;
    s.lua(
        r#"local ah = C_AuctionHouse
assert(WC.Trade.Ready(), "opening queries must have settled")
ah.GetItemKeyInfo = function() return {isCommodity=true} end
ah.GetCommoditySearchResultsQuantity = function() return 7 end
ah.GetNumCommoditySearchResults = function() return 1 end
ah.GetCommoditySearchResultInfo = function() return {quantity=7,unitPrice=125} end
SAID = {}
WC.Say = function(text) table.insert(SAID,text) end"#,
    )?;
    Ok(s)
}
fn pending(s: &Sim) -> PyResult<Vec<i32>> {
    s.world()?
        .getattr("pending_ah_searches")?
        .try_iter()?
        .map(|r| r?.get_item("itemID")?.extract())
        .collect()
}
#[test]
fn search_trial() {
    client(|py| {
        let s = market(py)?;
        let docs = root().join("docs/trials");
        s.exec()?.call1((
            "TRIAL=...",
            fs::read_to_string(docs.join("market-search-trial.lua"))?,
        ))?;
        s.lua(r#"assert(WC.Link.Dispatch({kind="act", slot="", of=1, steps={{kind="module", name="market_search_trial", rev=1, code=TRIAL}}}, "Mail.write", "act"))
local runs = WC.Sandbox.Runs()
assert(runs[#runs].outcome=="ran", runs[#runs].outcome)"#)?;
        s.call_method0("tick")?;
        let sec = s.getattr("security")?;
        sec.call_method0("start_draw_tracking")?;
        s.lua(r#"WC.Link.Dispatch({kind="panel",slot="",rev=1,page=1, job=0, writer=0, body={title="Market Search Trial",
    sections={{id="trial",kind="widget",name="market_search_trial"}}}}, "Mail.state", "panel")
local slot = WC.Kept("Panels/Panel").ui.widgetHosts.trial
assert(slot.created, tostring(slot.state))
local state = slot.state
assert(slot.inner:GetHeight()==state.body:GetStringHeight()+state.btn:GetHeight())
TRIGGER(state.btn,"OnClick")
TRIGGER(state.btn,"OnClick")"#)?;
        assert!(sec.call_method0("stop_draw_tracking")?.is_empty()?);
        assert!(pending(&s)?.is_empty());
        s.call_method0("tick")?;
        assert_eq!(pending(&s)?, [2589]);
        s.call_method1("fire_event", ("COMMODITY_SEARCH_RESULTS_UPDATED", 2589))?;
        s.tick(1. / 60., 2)?;
        assert_eq!(pending(&s)?, [2589]);
        s.lua("local a=table.concat(SAID,' ') assert(a:find('Answered') and a:find('7 listed') and not a:find('ready='))")?;
        let src = fs::read_to_string(docs.join("market-search.md"))?;
        let commands: Vec<_> = src
            .lines()
            .filter_map(|l| l.strip_prefix("/run "))
            .filter(|l| l.contains("WC.Trade.Ready()"))
            .collect();
        assert_eq!(commands.len(), 1);
        s.lua(commands[0])?;
        s.lua("assert(SAID[#SAID]=='AH throttle ready=true, Market ready=true') WC.Panel.Close()")?;
        s.call_method0("close_ah")?;
        let sends = s
            .lua("return WowCompanionMarketDB.houseLog[1].sends")?
            .extract::<String>()?;
        assert_eq!(sends.matches("SendSearchQuery").count(), 1);
        assert!(
            regex::Regex::new(
                "SendSearchQuery 2589 ready .*answer: COMMODITY_SEARCH_RESULTS_UPDATED 2589 "
            )
            .unwrap()
            .is_match(&sends)
        );
        s.call_method0("open_ah")?;
        s.tick(1. / 60., 3)?;
        s.lua("SAID={} WCMarketSearchTrialFollowup()")?;
        s.call_method0("tick")?;
        assert_eq!(pending(&s)?, [2318]);
        s.call_method1("fire_event", ("COMMODITY_SEARCH_RESULTS_UPDATED", 2318))?;
        s.call_method0("tick")?;
        assert_eq!(pending(&s)?, [2318, 4306]);
        s.call_method1("fire_event", ("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",))?;
        s.call_method0("tick")?;
        s.lua("local a=table.concat(SAID,' ') assert(a:find('4306  dropped') and a:find('Incomplete') and not a:find('Answered'))")?;
        s.clean()
    })
}
#[test]
fn visible_demand() {
    client(|py| {
        let s = market(py)?;
        s.lua(r#"local prices = {{kind="price",id=2589},{kind="price",id=2318},{kind="price",id=2589}}
WC.Link.Dispatch({kind="panel",slot="",rev=1,page=1, job=0, writer=0, body={title="Prices",sections={{kind="live",values=prices}}}}, "Mail.state", "panel")
WC.Panel.Draw()
assert(not WC.Market.Searching(2318), "drew a backlog")
WC.Panel.Close()"#)?;
        s.call_method0("tick")?;
        assert!(pending(&s)?.is_empty());
        s.lua(r#"WC.Link.Dispatch({kind="panel",slot="",rev=2,page=2, job=0, writer=0, body={title="Prices",sections={{kind="live",values={
    {kind="price",id=2589},{kind="price",id=2318}
}}}}}, "Mail.state", "panel")"#)?;
        s.call_method0("tick")?;
        assert_eq!(pending(&s)?, [2589]);
        s.lua("WC.Panel.Close()")?;
        s.call_method1("fire_event", ("COMMODITY_SEARCH_RESULTS_UPDATED", 2589))?;
        s.tick(1. / 60., 2)?;
        assert_eq!(pending(&s)?, [2589]);
        s.clean()
    })
}
#[test]
fn compendium_screenshot() {
    client(|py| {
        let s = Sim::new(
            py,
            kw!(
                py,
                screen_w = 1280,
                screen_h = 800,
                ui_scale = 1.,
                enable_ui = true
            ),
        )?;
        s.boot()?;
        s.open("Compendium")?;
        s.tick(1. / 60., 5)?;
        let tmp = py.import("tempfile")?.call_method0("TemporaryDirectory")?;
        let file = tmp
            .getattr("name")?
            .extract::<PathBuf>()?
            .join("compendium.png");
        s.call_method1("screenshot", (path(py, &file)?, true))?;
        assert!(file.is_file());
        let mut reader = png::Decoder::new(std::io::BufReader::new(fs::File::open(file)?))
            .read_info()
            .unwrap();
        let mut bytes = vec![0; reader.output_buffer_size().unwrap()];
        let frame = reader.next_frame(&mut bytes).unwrap();
        assert!(frame.width > 400 && frame.height > 300);
        let rgb = bytes[..frame.buffer_size()]
            .chunks_exact(frame.color_type.samples())
            .flat_map(|p| &p[..3])
            .map(|&v| f64::from(v));
        let n = f64::from(frame.width * frame.height * 3);
        let mean = rgb.clone().sum::<f64>() / n;
        let variance = rgb.map(|v| (v - mean).powi(2)).sum::<f64>() / n;
        assert!(variance.sqrt() > 12.);
        let audit = s.call_method0("audit_layout")?;
        for k in ["overlap_count", "overflow_count"] {
            assert!(audit.get_item(k)?.eq(0)?, "{audit}")
        }
        assert!(s.getattr("lua_errors")?.is_empty()?);
        Ok(())
    })
}
