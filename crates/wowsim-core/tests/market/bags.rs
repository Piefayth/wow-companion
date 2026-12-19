use super::game::ROOT;
use serde_json::{Value, json};
use std::path::Path;
use wowsim_core::{assets::Assets, pack::assemble, text::Fonts, tree::Tree, vm::Simulator};

fn bags(test: impl FnOnce(&mut Simulator)) {
    let items = [
        (90001,"Upgrade",4,"INVTYPE_HEAD",1,0),
        (90101,"Fire Resist Helm",4,"INVTYPE_HEAD",1,0),
        (90201,"Quest",12,"",1,0),
        (90501,"Token",15,"",1,0),
        (90701,"Junk",7,"",0,0),
        (90010,"Spare",1,"INVTYPE_BAG",1,0),
        (8170,"Rugged Leather",7,"",1,500),
        (14047,"Runecloth",7,"",1,400),
        (13446,"Major Healing Potion",0,"",1,1000),
        (6948,"Hearthstone",15,"",1,0),
    ].map(|(id,name,class,slot,quality,vendor)|json!({"id":id,"name":name,"classID":class,"equipLoc":slot,"quality":quality,"vendor":vendor,"icon":134400,"ilvl":1,"req":0,"stack":1,"subclassID":0}));
    let mut sim = assemble(
        Tree::new(1280, 800, Fonts::default()),
        Assets::default(),
        &items,
        &json!({}),
    )
    .unwrap();
    sim.exec_host(include_str!("../../src/session.lua"), "@session.lua")
        .unwrap();
    sim.exec_file(&Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/market/bags/client.lua"))
        .unwrap();
    sim.exec("for b=0,4 do SetBag(b,16,{}) end").unwrap();
    sim.manage_addons(&Path::new(ROOT).join("addon"), &[], Default::default())
        .unwrap();
    for name in [
        "SimpleController",
        "SimpleController_Keyboard",
        "SimpleController_Bags",
        "WowCompanion",
        "WowCompanion_Settings",
        "WowCompanion_ToolPage",
        "WowCompanion_Window",
        "WowCompanion_Market",
        "WowCompanion_Bags",
        "WowCompanion_Counter",
    ] {
        sim.load_addon(name).unwrap();
    }
    sim.event("VARIABLES_LOADED", ()).unwrap();
    sim.event("PLAYER_LOGIN", ()).unwrap();
    sim.event("PLAYER_ENTERING_WORLD", (true, false)).unwrap();
    sim.tick(1. / 60.).unwrap();
    sim.exec("assert(not LUA_ERRORS[1],LUA_ERRORS[1])").unwrap();
    test(&mut sim);
    sim.exec(
        "assert(not SIM_REFUSED[1], SIM_REFUSED[1]) local d=Diagnostics() assert(not d.errors[1],d.errors[1]) assert(not d.problems[1],d.problems[1])",
    )
    .unwrap();
}

#[test]
fn layout() {
    bags(|sim| {
        sim.exec(include_str!("bags/fit.lua")).unwrap();
        for (sizes, counts, height) in [
            ([16; 5], [3, 0, 5, 10, 11, 2, 3, 0, 7], 852),
            ([16, 10, 8, 8, 8], [3, 0, 5, 11, 14, 2, 5, 0, 10], 668),
            ([16; 5], [3, 5, 6, 11, 19, 7, 3, 11, 15], 868),
            ([16, 18, 18, 18, 18], [3, 5, 6, 11, 19, 7, 3, 11, 23], 910),
        ] {
            let mut expected = [90001, 90101, 90201, 13446, 8170, 6948, 90501, 14047, 90701]
                .into_iter()
                .zip(counts)
                .flat_map(|(id, n)| std::iter::repeat_n(id, n))
                .collect::<Vec<_>>();
            sim.call_chunk_json(
                r#"
                local t=...
                local i=#t.ids
                for b,n in ipairs(t.sizes) do
                    local slots={}
                    for s=1,n do
                        if i>0 then slots[s]={id=t.ids[i], count=1} i=i-1 end
                    end
                    SetBag(b-1,n,slots)
                end
                bags:Layout()"#,
                "@bags",
                &json!({"ids":expected,"sizes":sizes}),
            )
            .unwrap();
            expected.resize(sizes.iter().sum(), 0);
            let actual = sim
                .eval_json(include_str!("bags/order.lua"), "@order", &Value::Null)
                .unwrap();
            assert_eq!(actual, json!(expected));
            for (h, event) in [(768, "UI_SCALE_CHANGED"), (800, "DISPLAY_SIZE_CHANGED")] {
                sim.exec(&format!("UIParent:SetSize(1280,{h})")).unwrap();
                sim.event(event, ()).unwrap();
                sim.exec(&format!("checkFit({height})")).unwrap();
            }
        }
        sim.exec("bags.prompts[1]:SetWidth(140) bags:Prompt() checkFit(934) BEFORE=bags:GetScale()")
            .unwrap();
        sim.combat(true).unwrap();
        sim.exec("SIM_SECURE(UIParent.SetSize,UIParent,1280,1080) bags.prompts[1]:SetWidth(70) bags:Prompt()")
            .unwrap();
        sim.event("DISPLAY_SIZE_CHANGED", ()).unwrap();
        sim.exec("assert(bags:GetScale()==BEFORE and bags:GetHeight()==934)")
            .unwrap();
        sim.combat(false).unwrap();
        sim.exec("assert(checkFit(910)==1) UIParent:SetWidth(320)")
            .unwrap();
        sim.event("DISPLAY_SIZE_CHANGED", ()).unwrap();
        sim.exec("checkFit(910)").unwrap();
        sim.combat(true).unwrap();
        sim.exec("SimpleControllerBagsBagCell1:Click('RightButton') assert(#bags.order==88)")
            .unwrap();
        sim.combat(false).unwrap();
        sim.exec("assert(#bags.order==70 and bags:GetHeight()<910) checkFit(bags:GetHeight())")
            .unwrap();
    })
}

#[test]
fn first_use_in_combat() {
    bags(|sim| {
        sim.exec(
            "for b=0,4 do local slots={} for s=1,16 do slots[s]={id=8170,count=2} end SetBag(b,16,slots) end",
        )
        .unwrap();
        sim.exec(include_str!("bags/show.lua")).unwrap();
        sim.combat(true).unwrap();
        sim.exec(include_str!("bags/combat.lua")).unwrap();
        sim.exec("local slots={} for i=1,14 do slots[i]={id=8170,count=2} end slots[15]={id=90010,count=1} SetBag(4,16,slots)").unwrap();
        sim.exec(include_str!("bags/spare.lua")).unwrap();
        sim.event("BAG_UPDATE_DELAYED", ()).unwrap();
        sim.exec("assert(creations==0 and WC.BagsEval.Verdict(4,15)=='sell')")
            .unwrap();
        sim.exec(include_str!("bags/menu.lua")).unwrap();
        sim.tick(1.).unwrap();
        sim.exec(include_str!("bags/destroy.lua")).unwrap();
        sim.exec("local b,s=CursorSlot() assert(b==0 and s==1)").unwrap();
        sim.tick(1. / 60.).unwrap();
        sim.exec("assert(creations==0)").unwrap();
        sim.combat(false).unwrap();
        sim.exec("confirm() search()").unwrap();
    })
}

#[test]
fn set_and_guid_protection() {
    bags(|sim| {
        sim.exec("SetBag(0,16,{{id=90101,count=1},{id=8170,count=1},{id=8170,count=1}})")
            .unwrap();
        sim.exec(include_str!("bags/lock.lua")).unwrap();
        sim.exec("C_Item.LockItem(ItemLocation:CreateFromBagAndSlot(0,1)) local v,w,x=WC.BagsEval.Verdict(0,1) assert(v=='sets' and w=='Fire Resist' and x==nil)").unwrap();
    })
}
