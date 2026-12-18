use super::tools::with_tools;
use pyo3::{prelude::*, types::PyDict};

fn bags(
    test: impl FnOnce(&Bound<'_, PyAny>, &Bound<'_, PyAny>, &Bound<'_, PyAny>) -> PyResult<()>,
) {
    with_tools(|py| {
        let kw = PyDict::new(py);
        kw.set_item(
            "addons",
            vec![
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
            ],
        )?;
        let sim = py
            .import("wowsim")?
            .getattr("WoWSim")?
            .call((), Some(&kw))?;
        sim.call_method0("boot")?;
        let errors = sim.getattr("lua_errors")?;
        assert!(errors.is_empty()?, "{errors}");
        let lua = sim.getattr("lua")?;
        let world = sim.getattr("world")?;
        test(&sim, &lua, &world)?;
        for issues in [
            errors,
            sim.getattr("wc_problems")?,
            sim.getattr("security")?.getattr("combat_violations")?,
        ] {
            assert!(issues.is_empty()?, "{issues}");
        }
        Ok(())
    })
}
fn item(
    world: &Bound<'_, PyAny>,
    id: i32,
    name: &str,
    class: i32,
    slot: &str,
    quality: i32,
) -> PyResult<()> {
    let py = world.py();
    let kw = PyDict::new(py);
    kw.set_item("equip_loc", slot)?;
    kw.set_item("quality", quality)?;
    kw.set_item("class_id", class)?;
    world.getattr("items")?.set_item(
        id,
        py.import("wowsim.world")?
            .getattr("ItemDef")?
            .call((id, name), Some(&kw))?,
    )
}
#[test]
fn layout() {
    bags(|sim, lua, world| {
        let py = sim.py();
        item(world, 90001, "Upgrade", 4, "INVTYPE_HEAD", 1)?;
        item(world, 90101, "Set helm", 4, "INVTYPE_HEAD", 1)?;
        item(world, 90201, "Quest", 12, "", 1)?;
        item(world, 90501, "Token", 15, "", 1)?;
        item(world, 90701, "Junk", 7, "", 0)?;
        let execute = lua.getattr("execute")?;
        execute.call1((include_str!("bags/fit.lua"),))?;
        let slot = py.import("wowsim.world")?.getattr("BagSlot")?;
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
            let mut items = expected.iter().rev();
            let bags = PyDict::new(py);
            let capacity = PyDict::new(py);
            for (b, n) in sizes.into_iter().enumerate() {
                let contents = PyDict::new(py);
                for (s, id) in (1..=n).zip(items.by_ref()) {
                    contents.set_item(s, slot.call1((*id,))?)?
                }
                bags.set_item(b, contents)?;
                capacity.set_item(b, n)?;
            }
            world.setattr("bag_sizes", capacity)?;
            world.setattr("bags", bags)?;
            execute.call1(("bags:Layout()",))?;
            let actual = execute.call1((include_str!("bags/order.lua"),))?;
            expected.resize(sizes.iter().sum(), 0);
            assert_eq!(actual.len()?, expected.len());
            for (i, id) in expected.iter().enumerate() {
                assert_eq!(actual.get_item(i + 1)?.extract::<i32>()?, *id)
            }
            for (h, event) in [(768, "UI_SCALE_CHANGED"), (800, "DISPLAY_SIZE_CHANGED")] {
                execute.call1((format!("UIParent:SetSize(1280,{h})"),))?;
                sim.call_method1("fire_event", (event,))?;
                execute.call1((format!("checkFit({height})"),))?;
            }
        }
        execute.call1((
            "bags.prompts[1]:SetWidth(140) bags:Prompt() checkFit(934) BEFORE=bags:GetScale()",
        ))?;
        sim.call_method0("enter_combat")?;
        execute
            .call1(("UIParent:SetSize(1280,1080) bags.prompts[1]:SetWidth(70) bags:Prompt()",))?;
        sim.call_method1("fire_event", ("DISPLAY_SIZE_CHANGED",))?;
        execute.call1(("assert(bags:GetScale()==BEFORE and bags:GetHeight()==934)",))?;
        sim.call_method0("leave_combat")?;
        execute.call1(("assert(checkFit(910)==1) UIParent:SetWidth(320)",))?;
        sim.call_method1("fire_event", ("DISPLAY_SIZE_CHANGED",))?;
        execute.call1(("checkFit(910)",))?;
        sim.call_method0("enter_combat")?;
        execute.call1((
            "SimpleControllerBagsBagCell1:Click('RightButton') assert(#bags.order==88)",
        ))?;
        sim.call_method0("leave_combat")?;
        execute.call1((
            "assert(#bags.order==70 and bags:GetHeight()<910) checkFit(bags:GetHeight())",
        ))?;
        Ok(())
    })
}
#[test]
fn first_use_in_combat() {
    bags(|sim, lua, world| {
        let py = sim.py();
        let execute = lua.getattr("execute")?;
        let bags = PyDict::new(py);
        let slot = py.import("wowsim.world")?.getattr("BagSlot")?;
        for (b, n) in world.getattr("bag_sizes")?.cast::<PyDict>()?.iter() {
            let row = PyDict::new(py);
            for i in 1..=n.extract::<usize>()? {
                row.set_item(i, slot.call1((8170, 2))?)?
            }
            bags.set_item(b, row)?;
        }
        world.setattr("bags", &bags)?;
        execute.call1((include_str!("bags/show.lua"),))?;
        sim.call_method0("enter_combat")?;
        execute.call1((include_str!("bags/combat.lua"),))?;
        item(world, 90010, "Spare", 1, "INVTYPE_BAG", 1)?;
        let last = bags.get_item(4)?.unwrap();
        last.set_item(15, slot.call1((90010,))?)?;
        execute.call1((include_str!("bags/spare.lua"),))?;
        last.del_item(16)?;
        sim.call_method1("fire_event", ("BAG_UPDATE_DELAYED",))?;
        execute.call1(("assert(creations==0 and WC.BagsEval.Verdict(4,15)=='sell')",))?;
        execute.call1((include_str!("bags/menu.lua"),))?;
        sim.call_method1("tick", (1,))?;
        execute.call1((include_str!("bags/destroy.lua"),))?;
        assert!(world.getattr("bag_cursor")?.eq((0, 1))?);
        sim.call_method0("tick")?;
        execute.call1(("assert(creations==0)",))?;
        sim.call_method0("leave_combat")?;
        execute.call1(("confirm() search()",))?;
        Ok(())
    })
}
#[test]
fn set_and_guid_protection() {
    bags(|_, lua, world| {
        let py = lua.py();
        item(world, 90101, "Fire Resist Helm", 4, "INVTYPE_HEAD", 1)?;
        let bags = PyDict::new(py);
        let row = PyDict::new(py);
        let slot = py.import("wowsim.world")?.getattr("BagSlot")?;
        for (i, id) in [90101, 8170, 8170].into_iter().enumerate() {
            row.set_item(i + 1, slot.call1((id,))?)?
        }
        bags.set_item(0, &row)?;
        world.setattr("bags", bags)?;
        lua.call_method1("execute", (include_str!("bags/lock.lua"),))?;
        row.get_item(1)?.unwrap().setattr("locked", true)?;
        lua.call_method1("execute",("local v,w,x=WC.BagsEval.Verdict(0,1) assert(v=='sets' and w=='Fire Resist' and x==nil)",))?;
        Ok(())
    })
}
