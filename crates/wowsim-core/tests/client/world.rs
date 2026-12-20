use super::*;
use std::collections::BTreeSet;
#[test]
fn toc_and_dependencies() {
    let tmp = Temp::new("dependencies");
    let dir = &tmp.0;
    for (name, headers, body) in [
        ("A", "## Dependencies: B", "local n,t=..."),
        ("B", "## Dependencies: A", "local n,t=..."),
        ("C", "## Dependencies: Missing", "local n,t=..."),
        (
            "First",
            "## Group: WowCompanion\n## SavedVariables: FirstDB",
            "local n,ns=... ns.who=n LOAD_LOG={n}",
        ),
        (
            "Second",
            "## Group: WowCompanion\n## OptionalDeps: First\n## SavedVariables: SecondDB",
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
        fs::create_dir(&p).unwrap();
        fs::write(
            p.join(format!("{name}.toc")),
            format!("{headers}\n{name}.lua\n"),
        )
        .unwrap();
        fs::write(p.join(format!("{name}.lua")), body).unwrap();
    }

    let mut sim = pack::load_headless(Default::default()).unwrap();
    sim.manage_addons(dir, &[], BTreeMap::new()).unwrap();
    for (addon, msg) in [("A", "DEP_CIRCULAR"), ("C", "DEP_MISSING")] {
        let e = sim.load_addon(addon).unwrap_err();
        assert!(e.to_string().contains(msg), "{e}");
        sim.exec("for i=1,C_AddOns.GetNumAddOns() do assert(not C_AddOns.IsAddOnLoaded(i)) end")
            .unwrap();
    }
    let mut sim = pack::load_headless(Default::default()).unwrap();
    assert_eq!(
        sim.boot_with(dir, &[], 0, None).unwrap(),
        ["First", "Second"]
    );
    sim.exec(
        r#"SIM_MEASURE_SECRET({}, "SecretWhenUnitIdentityRestricted",false,"player")
local A, player = C_AddOns, UnitGUID("player")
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
    )
    .unwrap();
}
impl Session<'_> {
    fn track(&mut self) {
        self.lua(
            r#"originalCreate=CreateFrame
        draws={}
        function CreateFrame(kind,name,parent,...)
            if parent then draws[#draws+1]=name or debug.traceback() end
            return originalCreate(kind,name,parent,...)
        end"#,
        );
    }
    fn tracked(&mut self) {
        self.lua("CreateFrame=originalCreate assert(#draws==0,draws[1])");
        self.clean();
    }
    fn boot_group(&mut self) {
        let names = self.pack.boot(self.sim, 3, None).unwrap();
        let set: BTreeSet<_> = names.iter().collect();
        assert!(set.len() >= 15);
        assert_eq!(set.len(), names.len());
        let mut loaded = BTreeSet::new();
        for name in &names {
            let toc = wowsim_core::boot::parse(
                &wowsim_core::record::read_to_string(&root().join(name).join(format!("{name}.toc")))
                    .unwrap(),
            );
            for f in toc.files {
                assert!(loaded.insert((name, f)));
            }
        }
        self.lua(
            r#"local problems=WC.ProviderProblems() assert(#problems==0,problems[1] and problems[1].why)
        for i=1,C_AddOns.GetNumAddOns() do
            local a=C_AddOns
            if a.GetAddOnMetadata(i,"Group")=="WowCompanion" and not a.IsAddOnLoadOnDemand(i) then
                assert(a.IsAddOnLoaded(i),a.GetAddOnInfo(i))
            end
        end"#,
        );
        self.clean()
    }
}
fn reload(before: impl FnOnce(&mut Session), after: impl FnOnce(&mut Session)) {
    let pack = pack::Pack::load(&root(), &[]).unwrap();
    let saves = prepared(&pack, |s| {
        s.lua(include_str!("../../src/bin/storyboard/auction.lua"));
        s.boot_group();
        before(s);
        s.clean();
        s.sim.event("PLAYER_LOGOUT", ()).unwrap();
        s.clean();
        s.lua(include_str!("saves.lua"))
    });
    prepared(&pack, |s| {
        s.sim.call_chunk_json("for name,src in pairs(...) do assert(loadstring(C_EncodingUtil.DecodeBase64(src),'@SavedVariables/'..name..'.lua'))() end","@saves",&saves).unwrap();
        s.boot_group();
        after(s);
        s.audit_client()
    })
}
#[test]
fn cold_warm_reload() {
    reload(
        |s| {
            s.sim.tree_mut().world.position = (1454, 0.50, 0.55);
            s.lua("FIRE('ZONE_CHANGED_NEW_AREA')");
            s.run_until_settled(0.05, 600).unwrap();
            s.lua(r#"WowCompanionDB = WowCompanionDB or {}
WowCompanionDB.simSentinel = { msg = "persisted", count = 7 }
WowCompanionWindowDB = WowCompanionWindowDB or {}
WowCompanionWindowDB.windowSize = 3
WowCompanionAgentDB = WowCompanionAgentDB or {}
WowCompanionAgentDB.panels = { [""] = { rev = 99 } }
WowCompanionBagsDB = WowCompanionBagsDB or {}
WowCompanionBagsDB.auction = { length = 2 }
WowCompanionBagsDB.marks = { [6948] = "keep" }
WowCompanionNavBind = { zone = "Orgrimmar", x = 50.5 }
assert(WC.Errands.Add({text="Gather Rugged Leather",place={map=1454,x=0.52,y=0.58},done={have={item=8170,count=40}}}))
WC.Link.Dispatch({kind="panel",slot="",rev=1,page=1,job=0,writer=0,body={title="Orgrimmar Prep",lead="Saved across /reload",sections={{kind="facts",label="Status",rows={{label="Bags",kind="count",n=4}}}}}}, "Mail.state","panel")
WowCompanionDB._e2eSetting="warm-verified""#);
            s.run_until_settled(0.05, 600).unwrap()
        },
        |s| {
            s.lua("ShowUIPanel(WC.Companion.window()) WC.Pages.ShowTab('Compendium')");
            s.run_until_settled(0.05, 600).unwrap();
            s.track();
            s.run_until_settled(0.05, 600).unwrap();
            s.tracked();
            s.lua(r#"assert(WowCompanionDB.simSentinel.msg=='persisted' and WowCompanionDB.simSentinel.count==7 and WowCompanionWindowDB.windowSize==3 and WowCompanionNavBind.zone=='Orgrimmar')
assert(WowCompanionAgentDB.panels==nil and WowCompanionBagsDB.auction==nil and WowCompanionBagsDB.marks and WowCompanionBagsDB.marks[6948]=='keep')
local found=false
for _,e in ipairs(WC.Errands.List()) do if e.text=="Gather Rugged Leather" then found=true end end
assert(found and WowCompanionPanelsDB.panels[""].open and WowCompanionDB._e2eSetting=="warm-verified")
assert(type(HarvestChecklist.Ready)=="function" and WC.Companion.window():IsShown())"#);
        },
    )
}
fn core(test: impl FnOnce(&mut Session)) {
    session(&root(), &[], |s| {
        s.lua(include_str!("../../src/bin/storyboard/auction.lua"));
        s.sim.manage_addons(&root(), &[], BTreeMap::new()).unwrap();
        s.sim.load_addon("WowCompanion").unwrap();
        s.frames(1);
        test(s)
    })
}
#[test]
fn world_events() {
    core(|s| {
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
        );
        s.sim.tree_mut().world.position = (1411, 0.45, 0.25);
        s.lua(r#"function GetSubZoneText() return "Razor Hill" end
FIRE("ZONE_CHANGED_NEW_AREA")
assert(GetZoneText()=="Durotar" and GetSubZoneText()=="Razor Hill" and C_Map.GetBestMapForUnit("player")==1411)
assert(GetItemInfo(99901)==nil and not C_Item.IsItemDataCachedByID(99901))
CacheItem(99901,{name="Simulated Arcane Dust",quality=2,ilvl=60,vendor=750,icon=134400})
FIRE("GET_ITEM_INFO_RECEIVED",99901,true)
assert(C_Item.IsItemDataCachedByID(99901) and GetItemInfo(99901)=="Simulated Arcane Dust")
SetMoney(50000)
assert(GetMoney()==50000)
bag,slot=AddBagItem(8170,20)
assert(GetItemCount(8170)==20)
EquipItem(16,99901)
assert(GetInventoryItemID("player",16)==99901)
OpenHouse()
Listings({101,13468,1,10000,15000,"HerbSeller"})
assert(GetNumAuctionItems("list")==1)"#);
        s.hardware("PlaceAuctionBid('list',1,15000)");
        s.lua("assert(GetMoney()==35000 and GetInboxNumItems()==1)");
        s.hardware("C_Container.PickupContainerItem(bag,slot) ClickAuctionSellItemButton() StartAuction(2000,3000,3,20,1)");
        s.lua("assert(GetNumAuctionItems('owner')==1 and GetItemCount(8170)==0) CloseHouse()");
        s.open_mailbox();
        s.lua("ReceiveMail('Banker','Profits',1234) TakeInboxMoney(1) assert(C_Mail.IsCommandPending() and GetMoney()==35000)");
        s.frames(1);
        s.lua("assert(GetMoney()==36234) TakeInboxItem(2,1)");
        s.frames(1);
        s.lua("assert(GetItemCount(13468)==1)");
        s.hardware("SendMail('AltChar','Supplies','Enjoy')");
        s.frames(1);
        s.lua("assert(#SentMail()==1) CloseMail() OpenMerchant({{id=14047,cost=500,count=5}},1000)");
        s.hardware("BuyMerchantItem(1,2) RepairAllItems()");
        s.lua(
            r#"assert(GetItemCount(14047)==10 and GetMerchantItemID(1)==14047 and CanMerchantRepair())
CloseMerchant()
AcceptQuestRecord(7001,"Gather Rugged Leather",10)
ProgressQuest(7001,10)
assert(C_QuestLog.IsOnQuest(7001) and C_QuestLog.IsComplete(7001))
TurnInQuest(7001)
assert(C_QuestLog.IsQuestFlaggedCompleted(7001))"#,
        );
        s.sim.combat(true).unwrap();
        s.lua("assert(InCombatLockdown())");
        s.sim.combat(false).unwrap();
        s.lua("assert(not InCombatLockdown()) SetDead(true) assert(UnitIsDeadOrGhost('player')) SetDead(false) assert(not UnitIsDeadOrGhost('player'))");
        let lines = s.lua("return EVLOG");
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
                lines
                    .as_array()
                    .unwrap()
                    .iter()
                    .any(|s| s.as_str().unwrap().starts_with(prefix)),
                "{prefix}: {lines:?}"
            )
        }

        s.clean()
    })
}
#[test]
fn combat_and_hardware() {
    core(|s| {
        s.lua(
            r#"secBtn = CreateFrame("Button", "M3SecBtn", UIParent, "SecureActionButtonTemplate")
secBtn:SetSize(40, 20)
secBtn:SetAttribute("type", "macro")
secBtn:SetAttribute("macrotext", "/wave")
drvFrame = CreateFrame("Frame", "M3DrvFrame", UIParent)
RegisterStateDriver(drvFrame, "visibility", "[combat] hide; show")
assert(drvFrame:IsShown())
local listen=CreateFrame("Frame")
listen:RegisterEvent("ADDON_ACTION_BLOCKED")
blocked={}
listen:SetScript("OnEvent",function(_,_,addon,what) table.insert(blocked,what) end)"#,
        );
        s.sim.combat(true).unwrap();
        s.lua("assert(not drvFrame:IsShown())");
        s.clean();
        let changes = [
            "secBtn:Show()",
            "secBtn:Hide()",
            "secBtn:SetPoint('CENTER')",
            "secBtn:SetSize(50,50)",
            "secBtn:SetScale(1.2)",
            "secBtn:SetParent(drvFrame)",
            "secBtn:SetAttribute('macrotext','/dance')",
            "secBtn:Disable()",
        ];
        for (i, code) in changes.iter().enumerate() {
            s.lua(code);
            s.lua(&format!(
                "assert(#blocked=={0} and #SIM_REFUSED=={0} and SIM_REFUSED[{0}]=='ADDON_ACTION_BLOCKED: '..blocked[{0}])",
                i+1
            ));
        }
        s.lua(r#"assert(secBtn:IsShown() and secBtn:IsEnabled() and secBtn:GetNumPoints()==0)
assert(secBtn:GetWidth()==40 and secBtn:GetHeight()==20 and secBtn:GetScale()==1)
assert(secBtn:GetParent()==UIParent and secBtn:GetAttribute("macrotext")=="/wave")"#);
        s.sim.combat(false).unwrap();
        s.lua("assert(drvFrame:IsShown()) secBtn:SetSize(60,30) secBtn:SetAttribute('macrotext','/cheer') assert(secBtn:GetWidth()==60)");
        s.lua(r#"local n=#SIM_REFUSED
ReloadUI()
assert(#SIM_REFUSED==n+1 and SIM_REFUSED[n+1]=="ADDON_ACTION_BLOCKED: Reload()" and blocked[n+1]=="Reload()")"#);
    });
    core(|s| {
        s.lua(
            r#"AddBagItem(8170,5) OpenHouse() Listings({1,8170,5,100,200})
OpenMerchant({{id=14047,count=1,cost=100}},0)"#,
        );
        for code in [
            "PlaceAuctionBid('list',1,200)",
            "StartAuction(100,200,3,1,1)",
            "CancelAuction(1)",
            "SendMail('Alt','Hi','Body')",
            "BuyMerchantItem(1,1)",
            "C_Container.UseContainerItem(0,2)",
        ] {
            let err = s.sim.exec(code).unwrap_err();
            assert!(
                err.to_string().contains("ADDON_ACTION_FORBIDDEN"),
                "{code}: {err}"
            );
        }
        s.hardware("BuyMerchantItem(1,1)");
        s.lua("assert(GetItemCount(14047)==1)");
        s.clean();
    })
}
#[test]
fn audit() {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"boot"}));
        s.do_op(json!({"op":"goto","screen":"compendium:home"}));
        s.run_until_settled(1. / 60., 600).unwrap();
        s.track();
        for combat in [true, false] {
            s.sim.combat(combat).unwrap();
            s.run_until_settled(1. / 60., 120).unwrap();
        }
        s.tracked();
        s.audit_client();
        s.lua("C_Sound.probe=1 WowCompanion_TaintAudit.Start()");
        s.wait_until(
            1. / 60.,
            240,
            "return WowCompanion_TaintAudit.result and WowCompanion_TaintAudit.result.done",
        )
        .unwrap();
        s.lua("local r=WowCompanion_TaintAudit.result assert(r.done and r.count>=1 and table.concat(r.hits):find('C_Sound.probe',1,true))");
        s.track();
        s.lua("CreateFrame('Frame','BadLeak',UIParent) assert(#draws==1 and draws[1]=='BadLeak')");
    })
}
#[test]
fn counter_async_ah_mail() {
    reload(
        |s| {
            s.lua(
                r#"EvictItem(13468)
AddBagItem(13468,3)
AddBagItem(8170,20)
SetMoney(500000)
OpenHouse()
Listings({1,13468,1,42000,45000,"HerbSeller"},{2,8170,20,25000,28000,"Skinner"})
Navigate("counter:sell")"#,
            );
            s.settle();
            s.track();
            s.lua("assert(GetItemInfo(13468)==nil) CacheItem(13468) FIRE('GET_ITEM_INFO_RECEIVED',13468,true)");
            s.settle();
            s.lua("assert(GetItemInfo(13468)=='Black Lotus') assert(not pcall(PlaceAuctionBid,'list',1,45000))");
            s.hardware("PlaceAuctionBid('list',1,45000)");
            s.lua("assert(GetMoney()==455000 and GetNumAuctionItems('list')==1) bag,slot=AddBagItem(8170,5)");
            s.hardware("C_Container.PickupContainerItem(bag,slot) ClickAuctionSellItemButton() StartAuction(1200,1500,1,5,1)");
            s.lua("assert(GetNumAuctionItems('owner')==1)");
            s.open_mailbox();
            s.lua("ReceiveMail('Auction House','Auction sale pending: Rugged Leather',1500) assert(GetInboxNumItems()>=2)");
            s.settle();
            s.lua("CloseMail() CloseHouse()");
            s.tracked();
        },
        |s| s.clean(),
    )
}
fn market(test: impl FnOnce(&mut Session)) {
    session(&root(), &[], |s| {
        s.lua(include_str!("../../src/bin/storyboard/auction.lua"));
        s.lua(
            r#"DeferSearches()
for id,name in pairs({[2589]="Linen Cloth",[2318]="Light Leather",[4306]="Silk Cloth"}) do
    CacheItem(id,{name=name,link="item:"..id,quality=1,stack=20,icon=134400})
end"#,
        );
        s.do_op(json!({"op":"boot"}));
        s.lua("Navigate('chat') OpenHouse()");
        s.wait_until(0.05, 120, "return WC.Trade.Ready()").unwrap();
        s.lua(
            r#"local ah = C_AuctionHouse
assert(WC.Trade.Ready(), "opening queries must have settled")
ah.GetItemKeyInfo = function() return {isCommodity=true} end
ah.GetCommoditySearchResultsQuantity = function() return 7 end
ah.GetNumCommoditySearchResults = function() return 1 end
ah.GetCommoditySearchResultInfo = function() return {quantity=7,unitPrice=125} end
SAID = {}
WC.Say = function(text) table.insert(SAID,text) end"#,
        );
        test(s);
        s.clean()
    })
}
#[test]
fn search_trial() {
    market(|s| {
        let docs = root().join("../docs/trials");
        s.sim
            .call_chunk_json(
                "TRIAL=...",
                "@trial",
                &json!(wowsim_core::record::read_to_string(docs.join("market-search-trial.lua")).unwrap()),
            )
            .unwrap();
        s.lua(r#"assert(WC.Link.Dispatch({kind="act", slot="", of=1, steps={{kind="module", name="market_search_trial", rev=1, code=TRIAL}}}, "Mail.write", "act"))
local runs = WC.Sandbox.Runs()
assert(runs[#runs].outcome=="ran", runs[#runs].outcome)"#);
        s.frames(1);
        s.track();
        s.lua(r#"WC.Link.Dispatch({kind="panel",slot="",rev=1,page=1, job=0, writer=0, body={title="Market Search Trial",
    sections={{id="trial",kind="widget",name="market_search_trial"}}}}, "Mail.state", "panel")
local slot = WC.Kept("Panels/Panel").ui.widgetHosts.trial
assert(slot.created, tostring(slot.state))
local state = slot.state
assert(slot.inner:GetHeight()==state.body:GetStringHeight()+state.btn:GetHeight())
TRIGGER(state.btn,"OnClick")
TRIGGER(state.btn,"OnClick")"#);
        s.tracked();
        assert_eq!(s.lua("return Pending()"), "");
        s.frames(1);
        assert_eq!(s.lua("return Pending()"), "2589");
        s.sim
            .event("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
            .unwrap();
        s.wait_until(0.05, 120, "return WC.Trade.Ready()").unwrap();
        assert_eq!(s.lua("return Pending()"), "2589");
        s.lua("local a=table.concat(SAID,' ') assert(a:find('Answered') and a:find('7 listed') and not a:find('ready='))");
        let src = wowsim_core::record::read_to_string(docs.join("market-search.md")).unwrap();
        let commands: Vec<_> = src
            .lines()
            .filter_map(|l| l.strip_prefix("/run "))
            .filter(|l| l.contains("WC.Trade.Ready()"))
            .collect();
        assert_eq!(commands.len(), 1);
        s.lua(commands[0]);
        s.lua("assert(SAID[#SAID]=='AH throttle ready=true, Market ready=true') WC.Panel.Close()");

        s.lua("CloseHouse()");
        let log = s.lua("return WowCompanionMarketDB.houseLog[1].sends");
        let sends = log.as_str().unwrap();
        assert_eq!(sends.matches("SendSearchQuery").count(), 1);
        assert!(
            regex::Regex::new(
                "SendSearchQuery 2589 ready .*answer: COMMODITY_SEARCH_RESULTS_UPDATED 2589 "
            )
            .unwrap()
            .is_match(&sends)
        );

        s.lua("OpenHouse()");
        s.wait_until(0.05, 120, "return WC.Trade.Ready()").unwrap();
        s.lua("SAID={} WCMarketSearchTrialFollowup()");
        s.frames(1);
        assert_eq!(s.lua("return Pending()"), "2318");
        s.sim
            .event("COMMODITY_SEARCH_RESULTS_UPDATED", 2318)
            .unwrap();
        s.frames(1);
        assert_eq!(s.lua("return Pending()"), "2318,4306");
        s.sim
            .event("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", ())
            .unwrap();
        s.frames(1);
        s.lua("local a=table.concat(SAID,' ') assert(a:find('4306  dropped') and a:find('Incomplete') and not a:find('Answered'))");
    })
}
#[test]
fn visible_demand() {
    market(|s| {
        s.lua(r#"local prices = {{kind="price",id=2589},{kind="price",id=2318},{kind="price",id=2589}}
WC.Link.Dispatch({kind="panel",slot="",rev=1,page=1, job=0, writer=0, body={title="Prices",sections={{kind="live",values=prices}}}}, "Mail.state", "panel")
WC.Panel.Draw()
assert(not WC.Market.Searching(2318), "drew a backlog")
WC.Panel.Close()"#);
        s.frames(1);
        assert_eq!(s.lua("return Pending()"), "");
        s.lua(r#"WC.Link.Dispatch({kind="panel",slot="",rev=2,page=2, job=0, writer=0, body={title="Prices",sections={{kind="live",values={
    {kind="price",id=2589},{kind="price",id=2318}
}}}}}, "Mail.state", "panel")"#);
        s.frames(1);
        assert_eq!(s.lua("return Pending()"), "2589");
        s.lua("WC.Panel.Close()");
        s.sim
            .event("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
            .unwrap();
        s.wait_until(0.05, 120, "return WC.Trade.Ready()").unwrap();
        assert_eq!(s.lua("return Pending()"), "2589");
    })
}
#[test]
fn compendium_screenshot() {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"boot"}));
        s.lua("Navigate('compendium:home')");
        s.run_until_settled(0.05, 600).unwrap();
        let tmp = Temp::new("screenshot");
        let file = tmp.0.join("compendium.png");
        s.render(1, Some(0.), Some(&file)).unwrap();
        assert!(wowsim_core::record::is_file(&file));
        let mut reader = png::Decoder::new(std::io::Cursor::new(wowsim_core::record::read(file).unwrap()))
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

        let audit = s.do_op(json!({"op":"audit"}));
        assert_eq!(audit["overlap_count"], 0, "{audit}");
        assert_eq!(audit["overflow_count"], 0, "{audit}");
        s.clean()
    })
}
#[test]
fn compendium_interactive() {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"boot"}));
        s.sim.tree_mut().world.position = (1454, 0.5, 0.55);
        s.lua("AddBagItem(8170,20) FIRE('ZONE_CHANGED_NEW_AREA') Navigate('compendium:home')");
        s.page_ready();
        s.track();
        for page in ["home", "item", "npc", "quest", "zone", "map", "home"] {
            s.sim
                .call_global_str_opt_u64(
                    "Navigate",
                    &format!("compendium:{page}"),
                    (page == "npc").then_some(3310),
                )
                .unwrap();
            s.page_ready();
        }
        s.lua("Mode(true) assert(WC.Mouse()) Mode(false) assert(not WC.Mouse())");
        s.page_ready();
        s.sim.tree_mut().world.position = (1451, 0.518, 0.391);
        s.lua("function GetSubZoneText() return 'Cenarion Hold' end FIRE('ZONE_CHANGED_NEW_AREA') Navigate('compendium:home')");
        s.page_ready();
        s.wait_until(0.05, 600, "local by=HarvestChecklist.BookListModel.nearestAll() return by and by.inn and (by.inn.best or by.inn.near) ~= nil").unwrap();
        s.lua(r#"assert((function()
            local by = HarvestChecklist.BookListModel.nearestAll()
            local inn = by and by.inn and (by.inn.best or by.inn.near)
            if not (inn and inn.e and inn.e.npc == 15174 and inn.dist and inn.dist < 50) then return false end
            local W = WowCompanionCompendium
            local stops, items = W.BookList.stops(), W.BookList.items()
            for s, idx in ipairs(stops or {}) do
                local it = items and items[idx]
                if it and it.key == "pick:inn" then
                    W.BookList.choose(s)
                    W.BookPreview.draw()
                    return not it.quiet and it.e and it.e.npc == 15174 and it.right ~= "--" and it.right:find("yd") ~= nil
                end
            end
            return false
        end)())
local C=HarvestChecklist
C.journal.tx=C.journal.tx or {}
C.journal.tx.restored=true"#);
        for (page, arg) in [("npc", Some(3310)), ("quest", Some(8318)), ("home", None)] {
            s.sim
                .call_global_str_opt_u64("Navigate", &format!("compendium:{page}"), arg)
                .unwrap();
            for _ in 0..8 {
                s.lua("for _,v in pairs(HarvestChecklist) do if type(v)=='table' and v.header and v.header.progress then assert(not v.header.progress:IsShown()) end end");
                s.tick(0.016, 1).unwrap();
            }
        }
        s.tracked();
        let audit = s.do_op(json!({"op":"audit"}));
        assert_eq!(audit["overlap_count"], 0, "{audit}");
        assert_eq!(audit["overflow_count"], 0, "{audit}");
        s.audit_client()
    })
}
#[test]
fn errands_nav_combat() {
    session(&root(), &[], |s| {
        s.public_identity_in_combat();
        s.do_op(json!({"op":"boot"}));
        s.sim.tree_mut().world.position = (1454, 0.545, 0.65 - 0.1 / 935.);
        s.lua(
            r#"FIRE("ZONE_CHANGED_NEW_AREA") Navigate("errands:front")
function GetUnitSpeed() return 7, 7, 0, 4.72 end
        function Harvest.Height(done) done(19.4, 0.1) return true end
        local eid = assert(WC.Errands.Add({
            text = "Visit Orgrimmar Auctioneer",
            place = { map = 1454, x = 55, y = 62 },
            done = { have = { item = 13468, count = 5 } },
        }))
        assert(WC.Errands.Aim(WC.Errands.Get(eid)))
        WC.Companion.Open("errands", { kind = "front" })
        local continent, pin = C_Map.GetWorldPosFromMapPos(1454, CreateVector2D(0.55, 0.62))
        function direction()
            local _, mode, angle = WC.Arrow.Display()
            local c, x, y = WC.Arrow.At()
            if WC.Aim.Holds("errands", eid) and mode == "route"
                and c == continent and x == pin.x and y == pin.y then return angle end
        end
        function remove()
            local held = WC.Aim.Holds("errands", eid)
            assert(WC.Errands.Remove(eid))
            return held
        end"#,
        );
        let angle = |s: &mut Session| s.lua("return direction()").as_f64();
        assert!((0..200).any(|_| {
            s.tick(0.05, 1).unwrap();
            angle(s).is_some_and(f64::is_finite)
        }));
        s.track();
        s.sim.tree_mut().world.position = (1454, 0.545, 0.649);
        s.lua("function GetPlayerFacing() return 0.1 end");
        s.wait_until(0.05, 120, "return direction() ~= nil").unwrap();
        assert!(angle(s).unwrap().is_finite());
        s.sim.combat(true).unwrap();
        s.wait_until(0.05, 120, "return direction() ~= nil").unwrap();
        s.lua("assert(InCombatLockdown())");
        let combat = angle(s).unwrap();
        s.sim.tree_mut().world.position = (1454, 0.545, 0.647);
        s.lua("function GetPlayerFacing() return 0.2 end");
        s.wait_until(0.05, 120, &format!("return direction() ~= nil and direction() ~= {combat}")).unwrap();
        let moved = angle(s).unwrap();
        assert!(combat.is_finite() && moved.is_finite() && combat != moved);
        s.lua("assert(InCombatLockdown())");
        s.sim.combat(false).unwrap();
        s.wait_until(0.05, 120, "return direction() ~= nil").unwrap();
        s.lua("assert(not InCombatLockdown())");
        assert!(angle(s).unwrap().is_finite());
        s.sim.tree_mut().world.position = (1454, 0.55, 0.62);
        s.tick(0.05, 1).unwrap();
        s.lua("assert(remove())");
        s.wait_until(0.05, 120, "return select(2, WC.Arrow.Display()) == 'idle'").unwrap();
        s.lua("assert(#WC.Errands.List()==0 and not WC.Aim.Holds('errands') and select(2, WC.Arrow.Display())=='idle')");
        s.tracked();
        s.audit_client()
    })
}

fn answer(s: &mut Session, key: &str) -> String {
    use base64::{Engine, engine::general_purpose::STANDARD};
    let strip = s.sim.global_node("WowCompanionStrip").unwrap();
    let cells = s
        .sim
        .tree()
        .widgets()
        .filter(|(_, w)| w.parent() == Some(strip))
        .map(|(_, w)| {
            let [x, y] = w.spec().anchors[0].offset;
            let [r, g, b, _] = w.paint.solid.unwrap().map(|v| (v * 255.).round() as u8);
            ((y as usize / 4) * 256 + x as usize / 4, [r, g, b])
        })
        .collect::<BTreeMap<_, _>>();
    let number = |i| {
        let [a, b, c] = cells[&i];
        u32::from_be_bytes([0, a, b, c])
    };
    assert_eq!(number(32), 0xC0FFEE);
    assert_eq!(number(33), 0x123456);
    let n = number(34) as usize;
    let bytes = (37..37 + n.div_ceil(3))
        .flat_map(|i| cells[&i])
        .take(n)
        .collect::<Vec<_>>();
    let (a, b) = bytes.iter().fold((0, 0), |(a, b), &v| {
        let a = (a + u32::from(v)) % 0x1000000;
        (a, (a + b) % 0x1000000)
    });
    assert_eq!((a, b), (number(35), number(36)));
    let reply = s
        .sim
        .eval_json(
            "return WC.Wire.Value(C_EncodingUtil.DecodeBase64(...))",
            "@answer",
            &json!(STANDARD.encode(bytes)),
        )
        .unwrap();
    assert_eq!(reply["kind"], "answer", "{reply}");
    assert_eq!(reply["key"], key);
    assert_eq!(reply["ok"], true, "{reply}");
    reply["text"].as_str().unwrap().to_owned()
}
fn publish(s: &mut Session, msg: V) {
    s.sim
        .call_chunk_json("Publication=... Published=Published+1", "@publish", &msg)
        .unwrap();
    for _ in 0..20 {
        s.tick(0.05, 1).unwrap();
        if s.lua("return WC.Link.Slots()==Published") == true {
            return;
        }
    }
    panic!("slot not received");
}
#[test]
fn dev_load_hot_reload() {
    let path = "WowCompanion_Market/Coins.lua";
    let source = wowsim_core::record::read_to_string(&root().join(path)).unwrap();
    storyboard::stream::linked(&root(),8,&json!({}), |_|Ok(()),|s|{
        let cycle=|s:&mut Session,version:u32|{
            for restore in [false,true]{
                let mut edit=json!({"holder":"sim-agent","previous":s.lua("return WC.Link.PreviewOwner()"),"build":s.lua("return WowCompanion_Build")});
                let action=if restore{
                    edit["restore"]=json!(true);
                    "restore"
                }else{
                    edit["preview"]=json!(format!("sc6-v{version}"));
                    edit["changes"]=json!([{"path":path,"text":format!("{source}\nWC._SIM_DEVLOAD_MARKER='live-v2'\n"),"installed":source}]);
                    "load"
                };
                let key=format!("sc6-{action}-{version}");
                let due=s.lua("return time()+60");
                publish(s,json!({"kind":"ask","key":key,"due":due,"dev_load":edit}));
                let response=answer(s,&key);
                assert!(response.contains(if restore{"RESTORED"}else{path}),"{response}");
                assert_eq!(s.lua("return WC._SIM_DEVLOAD_MARKER"),if restore{V::Null}else{json!("live-v2")});
                publish(s,json!({"kind":"receipt","key":key}));
                s.clean();
            }
        };
        cycle(s,2);
        let frames=|s:&Session|s.sim.tree().widgets().filter(|(_,w)|!w.kind.region()).count();
        let before=frames(s);
        s.track();
        cycle(s,3);
        s.tracked();
        assert_eq!(frames(s),before);
        s.audit_client();
        Ok(())
    }).unwrap()
}
