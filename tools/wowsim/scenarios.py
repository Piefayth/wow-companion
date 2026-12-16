"""Six end-to-end simulated WoW scenarios exercising all production addons together.

Scenarios:
  1. cold_warm_reload       — Cold boot -> populate Harvest/Errands/Panel -> sim.reload() -> warm verify
  2. compendium_interactive — Compendium Search/Item/NPC/Quest/Zone/Map + Mouse <-> Controller + layout audit
  3. counter_async_ah_mail  — Uncached AH items -> loading state -> GET_ITEM_INFO_RECEIVED -> HW Post/Buy -> reload
  4. errands_nav_combat     — Errand + nav arrow + player movement + combat lockdown mid-UI + recovery
  5. agent_chat_live_panels — Real FSB2 kind=2 panel on idle slot -> combat -> leave combat resync -> reload persist
  6. dev_load_hot_reload    — Real Link.lua dev_load over Mail bells + Strip RGB decode + clean restore (0 leaks)
"""
from __future__ import annotations

import math
import time
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

from wowsim.client import REPO_ROOT, WoWSim
from wowsim.compendium import (
    ADDON as COMPENDIUM_ADDON,
    COMPENDIUM_UI,
    FILES as COMPENDIUM_FILES,
    UI_FILES as COMPENDIUM_UI_FILES,
    setup as compendium_setup,
)
from wowsim.world import AuctionListing

PROOF_DIR = Path(r"S:\wc-think\wowsim-goal\proof")


def _finalize_scenario(
    name: str,
    sim: WoWSim,
    t0: float,
    details: Dict[str, Any],
    draw_frames: Optional[List[Dict[str, Any]]] = None,
    screenshot_path: Optional[Path] = None,
) -> Dict[str, Any]:
    """Run standing TaintAudit.lua + error/problem checks and produce a scenario result dict."""
    taint = sim.security.run_taint_audit() if sim.security is not None else None
    taint_writes = len(taint.hits) if taint is not None else 0
    lua_errors = list(sim.lua_errors)
    wc_problems = list(sim.wc_problems)
    draw_count = len(draw_frames) if draw_frames is not None else 0

    saved_shot: Optional[str] = None
    if screenshot_path is not None:
        sim.screenshot(screenshot_path, crop_window=True)
        saved_shot = str(screenshot_path)

    ok = (
        len(lua_errors) == 0
        and len(wc_problems) == 0
        and taint_writes == 0
        and draw_count == 0
        and bool(details.get("assertions_ok", True))
    )
    return {
        "name": name,
        "ok": ok,
        "wall_ms": round((time.perf_counter() - t0) * 1000.0, 1),
        "lua_errors": lua_errors,
        "wc_problems": wc_problems,
        "taint_writes": taint_writes,
        "taint_details": taint.hits if taint is not None else [],
        "draw_loop_frames": draw_count,
        "screenshot": saved_shot,
        "details": details,
    }


def scenario_cold_warm_reload(
    screenshot: Optional[Path] = None,
    sim: Optional[WoWSim] = None,
) -> Dict[str, Any]:
    """Scenario 1: Cold boot -> populate Harvest + Errands + Panel -> sim.reload() -> warm verify."""
    t0 = time.perf_counter()
    if sim is None:
        sim = WoWSim(enable_ui=screenshot is not None)
        cold = sim.boot()
    else:
        assert sim.last_boot is not None
        cold = sim.last_boot

    # Populate Harvest movement, Errands entry, Panel record, and a Companion setting
    sim.move_to(1454, 0.50, 0.55, facing=1.2, zone="Orgrimmar", subzone="Valley of Strength")
    sim.tick(0.05, frames=6)
    sim.lua.execute(r"""
        -- Add a real Errand via WC.Errands.Add (exact production schema: text + place + done)
        local eid, ewhy = WC.Errands.Add({
            text = "Gather Rugged Leather",
            place = { map = 1454, x = 0.52, y = 0.58 },
            done = { have = { item = 8170, count = 40 } },
        })
        assert(eid, "Errands.Add failed: " .. tostring(ewhy))
        _SIM_EID = eid
        -- Open a real side panel on main slot (persisted to WowCompanionPanelsDB.panels[""])
        WC.Panel.Open({
            title = "Orgrimmar Prep",
            lead = "Saved across /reload",
            sections = {
                { kind = "facts", label = "Status", rows = {
                    { label = "Bags", kind = "count", n = 4 },
                }},
            },
        }, "")
        -- Persist a setting flag in WowCompanionDB
        WowCompanionDB = WowCompanionDB or {}
        WowCompanionDB._e2eSetting = "warm-verified"
    """, name="@sc1_populate.lua")
    sim.tick(0.05, frames=4)

    # Full VM teardown + SavedVariables serialization + warm reload
    warm = sim.reload()

    # Open Companion window on the warm VM and verify non-blank state + restored stores
    sim.open_companion("Compendium")
    sim.tick(0.05, frames=4)

    sim.security.start_draw_tracking()
    sim.tick(0.05, frames=4)
    draw_frames = sim.security.stop_draw_tracking()

    check = sim.lua.eval(r"""(function()
        local errands = WC.Errands and WC.Errands.List and WC.Errands.List() or {}
        local foundErrand = false
        for _, e in ipairs(errands) do
            if e.text == "Gather Rugged Leather" then foundErrand = true end
        end
        local panelSaved = WowCompanionPanelsDB and WowCompanionPanelsDB.panels and WowCompanionPanelsDB.panels[""]
            and WowCompanionPanelsDB.panels[""].open == true
        local settingOk = WowCompanionDB and WowCompanionDB._e2eSetting == "warm-verified"
        local checklistLoaded = HarvestChecklist ~= nil and type(HarvestChecklist.Ready) == "function"
        local win = WC.Companion and WC.Companion.window and WC.Companion.window()
        local winShown = win ~= nil and win:IsShown()
        return {
            found_errand = foundErrand,
            panel_saved = panelSaved,
            setting_ok = settingOk,
            checklist_loaded = checklistLoaded,
            win_shown = winShown,
            errand_count = #errands,
        }
    end)()""")
    details = {str(k): check[k] for k in check}
    details["cold_addons"] = len(cold.addons_loaded)
    details["warm_addons"] = len(warm.addons_loaded)
    details["reload_sv_files"] = len(warm.sv_files)
    details["reload_max_sv_consts"] = warm.max_sv_consts
    details["assertions_ok"] = (
        details["found_errand"]
        and details["panel_saved"]
        and details["setting_ok"]
        and details["checklist_loaded"]
        and details["win_shown"]
        and len(cold.lua_errors) == 0
        and len(warm.lua_errors) == 0
    )
    return _finalize_scenario("cold_warm_reload", sim, t0, details, draw_frames=draw_frames, screenshot_path=screenshot)


def scenario_compendium_interactive(
    screenshot: Optional[Path] = None,
    sim: Optional[WoWSim] = None,
) -> Dict[str, Any]:
    """Scenario 2: Compendium Search -> Item/NPC/Quest/Zone/Map -> Mouse <-> Controller + layout audit."""
    t0 = time.perf_counter()
    if sim is None:
        sim = WoWSim(enable_ui=True, mouse_mode=False)
        sim.boot()

    # Seed realistic items & zone context so Compendium places have rich live data
    sim.register_item(8170, "Rugged Leather", quality=1, ilvl=50, vendor_price=500, icon=134256)
    sim.register_item(14047, "Runecloth", quality=1, ilvl=50, vendor_price=400, icon=132903)
    sim.add_bag_item(8170, count=20)
    sim.move_to(1454, 0.50, 0.55, zone="Orgrimmar", subzone="Valley of Strength")

    sim.open_companion("Compendium")
    sim.tick(0.05, frames=6)

    # Start tracking draw-loop parented frames across real navigation & mode switches
    sim.security.start_draw_tracking()
    visited: List[str] = []
    # 1. Home + Search query
    sim.lua.execute(r"""
        local P = HarvestChecklist.BookPlaces
        WC.Companion.Open("compendium", P.home())
    """, name="@sc2_home.lua")
    sim.tick(0.05, frames=3)
    visited.append("home")

    # 2. Item, NPC, Quest, Zone, and Map places
    places = [
        ("item", 'WC.Companion.Open("thing", "item:8170")'),
        ("npc", 'WC.Companion.Open("thing", "npc:3310")'),
        ("quest", 'WC.Companion.Open("thing", "quest:8318")'),
        ("zone", 'local P = HarvestChecklist.BookPlaces; WC.Companion.Open("compendium", P.list("zone", 1454, "Orgrimmar"))'),
        ("map", r'''
            local P = HarvestChecklist.BookPlaces
            local from = WowCompanionCompendium.BookNav and WowCompanionCompendium.BookNav:Top()
            local mplace = P.map(from)
            mplace.map = 1454
            WC.Companion.Open("compendium", mplace)
        '''),
    ]
    for label, lua_code in places:
        sim.lua.execute(lua_code, name=f"@sc2_{label}.lua")
        sim.tick(0.05, frames=3)
        visited.append(label)

    # Return to home and toggle Mouse <-> Controller cleanly
    sim.lua.execute('local P = HarvestChecklist.BookPlaces; WC.Companion.Open("compendium", P.home())', name="@sc2_back.lua")
    sim.tick(0.05, frames=3)

    sim.set_input_mode("mouse")
    mouse_after = bool(sim.lua.eval("WC.Mouse()"))
    sim.set_input_mode("controller")
    pad_after = not bool(sim.lua.eval("WC.Mouse()"))
    sim.tick(0.05, frames=3)

    # 3. Baseline fallback on Home Nearest grid: standing next to Calandrath in Cenarion Hold (Silithus 1451)
    #    must show Innkeeper as "? <yd>" (npc:15174) rather than dimming it to "--".
    sim.move_to(1451, 0.518, 0.391, zone="Silithus", subzone="Cenarion Hold")
    sim.lua.execute('local P = HarvestChecklist.BookPlaces; WC.Companion.Open("compendium", P.home())', name="@sc2_silithus.lua")
    sim.tick(0.05, frames=8)
    calandrath_ok = bool(sim.lua.eval(r"""
        (function()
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
        end)()
    """))

    # 4. Warm navigation under restored checkpoint: fast hops must not flash the header progress bar.
    sim.lua.execute(r"""
        local C = HarvestChecklist
        C.journal.tx = C.journal.tx or {}
        C.journal.tx.restored = true
    """, name="@sc2_restored.lua")
    warm_bar_flashes = 0
    for wlabel, wcode in [
        ("warm_npc", 'WC.Companion.Open("thing", "npc:3310")'),
        ("warm_quest", 'WC.Companion.Open("thing", "quest:8318")'),
        ("warm_home", 'local P = HarvestChecklist.BookPlaces; WC.Companion.Open("compendium", P.home())'),
    ]:
        sim.lua.execute(wcode, name=f"@sc2_{wlabel}.lua")
        for _ in range(8):
            shown = bool(sim.lua.eval(r"""
                (function()
                    for _, v in pairs(HarvestChecklist) do
                        if type(v) == "table" and v.header and v.header.progress then
                            return v.header.progress:IsShown() == true
                        end
                    end
                    return false
                end)()
            """))
            if shown:
                warm_bar_flashes += 1
            sim.tick(0.016, frames=1)

    draw_frames = sim.security.stop_draw_tracking()
    audit = sim.audit_layout()

    details: Dict[str, Any] = {
        "visited": visited,
        "mouse_toggle_ok": mouse_after,
        "controller_toggle_ok": pad_after,
        "calandrath_inn_ok": calandrath_ok,
        "warm_bar_flashes": warm_bar_flashes,
        "layout_overlaps": len(audit.get("overlaps", [])),
        "layout_overflows": len(audit.get("overflows", [])),
        "assertions_ok": (
            len(visited) == 6
            and mouse_after
            and pad_after
            and calandrath_ok
            and warm_bar_flashes == 0
            and len(audit.get("overlaps", [])) == 0
            and len(audit.get("overflows", [])) == 0
        ),
    }
    return _finalize_scenario("compendium_interactive", sim, t0, details, draw_frames=draw_frames, screenshot_path=screenshot)


def scenario_counter_async_ah_mail(
    screenshot: Optional[Path] = None,
    sim: Optional[WoWSim] = None,
) -> Dict[str, Any]:
    """Scenario 3: Uncached AH items -> loading state -> GET_ITEM_INFO_RECEIVED -> HW Post/Buy -> reload."""
    t0 = time.perf_counter()
    if sim is None:
        sim = WoWSim(enable_ui=screenshot is not None)
        sim.boot()

    # Register an uncached item (GetItemInfo returns nil until GET_ITEM_INFO_RECEIVED arrives)
    sim.register_item(13468, "Black Lotus", quality=2, ilvl=60, vendor_price=2500, icon=134207, cached=False)
    sim.register_item(8170, "Rugged Leather", quality=1, ilvl=50, vendor_price=500, icon=134256, cached=True)
    sim.add_bag_item(13468, count=3)
    sim.add_bag_item(8170, count=20)
    sim.set_money(500000)  # 50g

    sim.open_ah()
    sim.seed_ah_listings([
        AuctionListing(auction_id=1, item_id=13468, count=1, min_bid=42000, buyout=45000, seller="HerbSeller"),
        AuctionListing(auction_id=2, item_id=8170, count=20, min_bid=25000, buyout=28000, seller="Skinner"),
    ])

    sim.open_companion("Counter")
    sim.lua.execute('WC.Companion.Open("counter", { kind = "sell" })', name="@sc3_sell.lua")
    sim.tick(0.05, frames=3)

    sim.security.start_draw_tracking()

    # Verify explicit uncached state before GET_ITEM_INFO_RECEIVED
    before_name = sim.lua.eval("(GetItemInfo(13468))")
    uncached_initially = (before_name is None)

    # Deliver async item info -> fires GET_ITEM_INFO_RECEIVED
    delivered = sim.deliver_item_info(13468)
    sim.tick(0.05, frames=3)
    after_name = sim.lua.eval("(GetItemInfo(13468))")
    settled_after = (after_name == "Black Lotus")

    # Verify non-hardware-event PlaceAuctionBid is blocked by security trap
    blocked_without_hw = not bool(sim.lua.eval('(pcall(PlaceAuctionBid, "list", 1, 45000))'))

    # Hardware-event Buy & Post succeed and mutate authoritative WorldState
    money_before = sim.world.money
    sim.hardware_event(lambda: sim.lua.execute('PlaceAuctionBid("list", 1, 45000)'))
    bought_ok = (sim.world.money == money_before - 45000) and (len(sim.world.ah_listings) == 1)

    bag_slot = sim.add_bag_item(8170, count=5)
    sim.hardware_event(lambda: sim.lua.execute(
        f'C_Container.PickupContainerItem({bag_slot[0]}, {bag_slot[1]}) '
        'ClickAuctionSellItemButton() '
        'StartAuction(1200, 1500, 1, 5, 1)'
    ))
    owner_auctions = [a for a in sim.world.ah_listings if a.is_owner]
    posted_ok = (len(owner_auctions) == 1)

    # Open mailbox & verify buyout mail + an additional incoming mail
    sim.open_mailbox()
    sim.receive_mail("Auction House", "Auction sale pending: Rugged Leather", money=1500)
    inbox_count = int(sim.lua.eval("(GetInboxNumItems())"))
    sim.tick(0.05, frames=3)

    # Verify reload persists Market/Counter SavedVariables cleanly
    sim.close_mailbox()
    sim.close_ah()
    draw_frames = sim.security.stop_draw_tracking()
    warm = sim.reload()

    details: Dict[str, Any] = {
        "uncached_initially": uncached_initially,
        "delivered_ids": delivered,
        "settled_after": settled_after,
        "blocked_without_hw": blocked_without_hw,
        "bought_ok": bought_ok,
        "posted_ok": posted_ok,
        "inbox_count": inbox_count,
        "reload_errors": len(warm.lua_errors),
        "assertions_ok": (
            uncached_initially
            and settled_after
            and blocked_without_hw
            and bought_ok
            and posted_ok
            and inbox_count >= 2
            and len(warm.lua_errors) == 0
        ),
    }
    return _finalize_scenario("counter_async_ah_mail", sim, t0, details, draw_frames=draw_frames, screenshot_path=screenshot)


def scenario_errands_nav_combat(
    screenshot: Optional[Path] = None,
    sim: Optional[WoWSim] = None,
) -> Dict[str, Any]:
    """Guide an errand through combat movement and release the arrow on removal."""
    t0 = time.perf_counter()
    if sim is None:
        sim = WoWSim(enable_ui=screenshot is not None)
        sim.boot()

    # Reuse stability.py's Orgrimmar plaza footing and speeds. In WoWSim, (1663, -4400.1)
    # is at x=0.545 and 0.1 yard short of y=0.65 on the 935-yard map.
    sim.move_to(1454, 0.545, 0.65 - 0.1 / 935, facing=0.0, zone="Orgrimmar", subzone="Valley of Strength")
    sim.open_companion("Errands")
    direction, remove = sim.lua.execute(r"""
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
        local function direction()
            local _, mode, angle = WC.Arrow.Display()
            local c, x, y = WC.Arrow.At()
            if WC.Aim.Holds("errands", eid) and mode == "route"
                and c == continent and x == pin.x and y == pin.y then return angle end
        end
        return direction, function()
            local held = WC.Aim.Holds("errands", eid)
            assert(WC.Errands.Remove(eid))
            return held
        end
    """, name="@sc4_errand.lua")

    # Same first-direction frame limit as the navigation stability test.
    for _ in range(200):
        sim.tick(0.05)
        if (initial := direction()) is not None:
            break
    directions = {"start": initial}
    sim.security.start_draw_tracking()
    sim.move_to(1454, 0.545, 0.649, facing=0.1)
    sim.tick(0.05, frames=3)
    directions["walking"] = direction()

    sim.enter_combat()
    sim.tick(0.05, frames=6)
    in_combat_flag = bool(sim.lua.eval("InCombatLockdown()"))
    directions["combat"] = direction()
    sim.move_to(1454, 0.545, 0.647, facing=0.2)
    sim.tick(0.05, frames=4)
    directions["combat_move"] = direction()
    in_combat_flag = in_combat_flag and bool(sim.lua.eval("InCombatLockdown()"))
    combat_errors = list(sim.lua_errors)

    sim.leave_combat()
    sim.tick(0.05, frames=6)
    left_combat_flag = not bool(sim.lua.eval("InCombatLockdown()"))
    directions["recovery"] = direction()
    sim.move_to(1454, 0.55, 0.62)
    sim.tick(0.05)
    held = remove()
    sim.tick(0.05, frames=3)
    draw_frames = sim.security.stop_draw_tracking()
    remaining = int(sim.lua.eval("#WC.Errands.List()"))
    released = sim.lua.eval('not WC.Aim.Holds("errands") and select(2, WC.Arrow.Display()) == "idle"')

    details: Dict[str, Any] = {
        "directions": directions,
        "in_combat_flag": in_combat_flag,
        "combat_errors": len(combat_errors),
        "left_combat_flag": left_combat_flag,
        "remaining_errands": remaining,
        "held_at_pin": held,
        "released": released,
        "assertions_ok": (
            all(angle is not None and math.isfinite(angle) for angle in directions.values())
            and directions["combat"] != directions["combat_move"]
            and in_combat_flag
            and len(combat_errors) == 0
            and left_combat_flag
            and remaining == 0
            and held and released
        ),
    }
    return _finalize_scenario("errands_nav_combat", sim, t0, details, draw_frames=draw_frames, screenshot_path=screenshot)


def scenario_agent_chat_live_panels(
    screenshot: Optional[Path] = None,
    sim: Optional[WoWSim] = None,
) -> Dict[str, Any]:
    """Scenario 5: FSB2 kind=2 live panel on idle slot -> combat -> leave combat resync -> reload persist."""
    t0 = time.perf_counter()
    if sim is None:
        sim = WoWSim(enable_ui=screenshot is not None)
        sim.link.connect(pump=False)  # Pre-seed Mail.lua & mailOwner before boot (like an active session)
        sim.boot()
        sim.link.connect(pump=True)   # Establish real pulse-a/b heartbeat -> COMPANION_HEARD(true)

    sim.open_companion("Chat")
    sim.tick(0.05, frames=3)

    # Verify companion is heard through real Status.lua heartbeat
    heard = (sim.lua.eval("WC.Link.Unheard()") is None)

    # Stream FSB2 kind=2 live panel onto an IDLE conversation slot (lead=0, attempt=0)
    rev1 = sim.link.stream_panel(
        slot="",
        spec={
            "title": "Live Raid Prep",
            "lead": "Streamed over FSB2 kind=2 on idle slot",
            "sections": [
                {
                    "kind": "facts",
                    "label": "Checklist",
                    "rows": [
                        {"label": "Elixirs", "kind": "count", "n": 5},
                        {"label": "Flasks", "kind": "count", "n": 2},
                    ],
                },
                {
                    "kind": "list",
                    "label": "Supplies",
                    "items": [
                        {"to": "item:8170", "note": "Rugged Leather"},
                    ],
                },
            ],
        },
        lead=0,
        attempt=0,
    )
    sim.tick(0.05, frames=4)

    panel_open_1 = bool(sim.lua.eval('WC.Panel and WC.Panel.IsOpen("")'))
    panel_title_1 = sim.lua.eval('WC.Panel and WC.Panel.Title("")')

    sim.security.start_draw_tracking()

    # Enter combat: Stream.lua must stop cleanly, zero ADDON_ACTION_BLOCKED errors
    sim.enter_combat()
    sim.tick(0.05, frames=4)
    stream_stopped_in_combat = not bool(sim.link.stream_state().get("armed"))

    # Stage a second live panel revision while in combat (delivered once combat ends & Stream re-arms)
    rev2 = sim.link.stream_panel(
        slot="",
        spec={
            "title": "Post-Combat Raid Prep",
            "lead": "Resynced cleanly after PLAYER_REGEN_ENABLED",
            "sections": [
                {
                    "kind": "facts",
                    "label": "Updated",
                    "rows": [
                        {"label": "Elixirs", "kind": "count", "n": 8},
                    ],
                },
            ],
        },
        lead=0,
        attempt=0,
        pump=False,
    )

    # Leave combat: PLAYER_REGEN_ENABLED re-arms Stream & emits resync on WowCompanionStrip
    sim.link.pop_strips()
    sim.leave_combat()
    sim.tick(0.05, frames=3)
    strips_after_combat = sim.link.pop_strips()
    resync_sent = any("stream" in s for s in strips_after_combat)

    # Pump Stream.lua so the staged post-combat FSB2 revision decodes and updates Panel.lua
    sim.link.pump_stream()
    sim.tick(0.05, frames=4)
    draw_frames = sim.security.stop_draw_tracking()
    panel_title_2 = sim.lua.eval('WC.Panel and WC.Panel.Title("")')

    # Real sim.reload() -> verify panel persisted in WowCompanionPanelsDB.panels[""]
    warm = sim.reload()
    persisted_title = sim.lua.eval(r"""
        (WowCompanionPanelsDB and WowCompanionPanelsDB.panels and WowCompanionPanelsDB.panels[""]
            and WowCompanionPanelsDB.panels[""].history
            and WowCompanionPanelsDB.panels[""].history[WowCompanionPanelsDB.panels[""].active]
            and WowCompanionPanelsDB.panels[""].history[WowCompanionPanelsDB.panels[""].active].spec
            and WowCompanionPanelsDB.panels[""].history[WowCompanionPanelsDB.panels[""].active].spec.title) or nil
    """)

    details: Dict[str, Any] = {
        "heard": heard,
        "rev1": rev1,
        "panel_open_1": panel_open_1,
        "panel_title_1": panel_title_1,
        "stream_stopped_in_combat": stream_stopped_in_combat,
        "resync_sent": resync_sent,
        "rev2": rev2,
        "panel_title_2": panel_title_2,
        "persisted_title": persisted_title,
        "reload_errors": len(warm.lua_errors),
        "assertions_ok": (
            heard
            and panel_open_1
            and panel_title_1 == "Live Raid Prep"
            and stream_stopped_in_combat
            and resync_sent
            and panel_title_2 == "Post-Combat Raid Prep"
            and persisted_title == "Post-Combat Raid Prep"
            and len(warm.lua_errors) == 0
        ),
    }
    return _finalize_scenario("agent_chat_live_panels", sim, t0, details, draw_frames=draw_frames, screenshot_path=screenshot)


def _verify_compendium_mid_read_dev_load() -> bool:
    """Re-run Compendium files mid-journal-read and on an open creature page, verifying state and live delivery."""
    lua, _ = compendium_setup(1211, plant=True, claims=True, closed=3)
    files = [
        *((COMPENDIUM_ADDON, n) for n in (
            "Checklist.lua", "Places.lua", "Creatures.lua", "Claims.lua",
            *COMPENDIUM_FILES[COMPENDIUM_FILES.index("BookFormat.lua"):COMPENDIUM_FILES.index("Provide.lua")],
        )),
        *((COMPENDIUM_UI, n) for n in COMPENDIUM_UI_FILES if n != "MapOverlays.lua"),
    ]
    lua.execute("""
        C, W = HarvestChecklist, WowCompanionCompendium
        BOOKPAGE:Show()
        local clock = debugprofilestop
        debugprofilestop = function() CLOCK=CLOCK+WC.SLICE/4 return CLOCK end
        TICK(0.05)
        debugprofilestop = clock
        assert(C.LoadLog.read and not C.Ready(), "expected a suspended journal read")
        reader = C.LoadLog.read
        harvest = HARVEST_ON
        C.BookFormat.SERVICE.testService = "From a provider"
        function snapshot()
            local u, nav, fx = W.BookUI, W.BookNav, C.BookIndex
            local done, total = C.ReadProgress()
            return {frames=#FRAMES, tabs=#TABS, done=done, total=total, ready=C.Ready() or false,
                    list=W.BookList, preview=W.BookPreview, header=u.header, dock=u.dock, slots=W.BookList.slots(), cross=u.cross,
                    facts=C.Facts(), book=C.BookStore.book, page=nav:Top(), rows=W.BookList.items(), scroll=W.BookList.scroll(), editor=u.editor.box,
                    claims=fx.claims, generation=C.Claims.Generation(), index=fx.ix, solves=C.BookStore.solves, draws=W.BookUI.draws, readers=#C.BookStore.loading.R,
                    unpack(C.BookStore.loading.R)}
        end
        function check(before, name)
            local after = snapshot()
            after.chartClick = W.BookPreview.chartHouse():GetScript("OnClick")
            assert(harvest == HARVEST_ON and reader == C.LoadLog.read, name .. " restarted the journal")
            assert(C.BookFormat.SERVICE.testService == "From a provider")
            for k, v in pairs(before) do assert(v == after[k], name .. " changed " .. k) end
        end
    """)
    for phase in ("reading", "ready"):
        if phase == "ready":
            lua.execute("""
                for i = 1, 4000 do
                    TICK(0.05)
                    if C.LoadLog.read.ended then break end
                end
                assert(C.Ready() and reader.ended and C.BookStore.book.npcs[8])
                W.OpenFrom(nil, "npc:8")
                assert(W.BookNav:Top().place.key == "npc:8")
            """)
        for folder, name in files:
            before = lua.eval("snapshot()")
            if name == "BookTab.lua":
                before["chartClick"] = lua.eval('W.BookPreview.chartHouse():GetScript("OnClick")')
            lua.execute((Path(folder) / name).read_text(encoding="utf-8"), name=name)
            lua.globals().check(before, name)
    lua.execute("""
        local count, add = 0, C.Book.Add
        local sightings, observe = 0, C.Places.Add
        C.Places.Add = function(...) sightings = sightings + 1 return observe(...) end
        C.Book.Add = function(...) count = count + 1 return add(...) end
        HARVEST_ON({kind="unit", via="plate", npc=990, map=MAP, x=100, y=100})
        assert(count == 1 and sightings == 1 and C.BookStore.book.npcs[990], "a live record must reach each store once")
        local was = C.Claims.Generation()
        CompendiumEGLink = {npc={}, builds={}}
        assert(C.Claims.Generation() ~= was and not C.BookStore.known())
    """)
    return True


def scenario_dev_load_hot_reload(
    screenshot: Optional[Path] = None,
    sim: Optional[WoWSim] = None,
) -> Dict[str, Any]:
    """Scenario 6: Deliver edited Lua file through real Link.lua dev_load + Strip decode + clean restore."""
    t0 = time.perf_counter()
    if sim is None:
        sim = WoWSim(enable_ui=screenshot is not None)
        sim.link.connect(pump=False)
        sim.boot()
        sim.link.connect(pump=True)

    target_rel = "WowCompanion_Market/Coins.lua"
    target_path = REPO_ROOT / "addon" / target_rel
    original_src = target_path.read_text(encoding="utf-8")
    edited_src = original_src + "\nWC._SIM_DEVLOAD_MARKER = 'live-v2'\n"

    frames_before = int(sim.lua.eval("#FRAMES"))

    # Deliver edited file over real Mail bell + virtual slot addon -> Link.lua devLoad -> Strip pixel decode
    load_reply = sim.link.dev_load(
        changes=[{"path": target_rel, "text": edited_src, "installed": original_src}],
        key="sc6-load",
        holder="sim-agent",
        preview="sc6-v2",
    )
    marker_after_load = sim.lua.eval("WC._SIM_DEVLOAD_MARKER")

    # Restore via real Mail bell + devLoad restore -> Strip pixel decode
    restore_reply = sim.link.dev_restore(key="sc6-restore", holder="sim-agent")
    marker_after_restore = sim.lua.eval("WC._SIM_DEVLOAD_MARKER")
    frames_after = int(sim.lua.eval("#FRAMES"))

    # Note: Strip.lua lazily allocates WowCompanionStrip + its pixel-cell pool on first Send(),
    # so re-run a second load+restore cycle and verify ZERO additional frames leak on steady-state dev_load!
    steady_before = int(sim.lua.eval("#FRAMES"))
    sim.security.start_draw_tracking()
    load_reply_2 = sim.link.dev_load(
        changes=[{"path": target_rel, "text": edited_src, "installed": original_src}],
        key="sc6-load-2",
        holder="sim-agent",
        preview="sc6-v3",
    )
    restore_reply_2 = sim.link.dev_restore(key="sc6-restore-2", holder="sim-agent")
    draw_frames = sim.security.stop_draw_tracking()
    steady_after = int(sim.lua.eval("#FRAMES"))
    leaked_widgets = steady_after - steady_before
    compendium_mid_read_ok = _verify_compendium_mid_read_dev_load()

    details: Dict[str, Any] = {
        "load_reply": load_reply,
        "marker_after_load": marker_after_load,
        "restore_reply": restore_reply,
        "marker_after_restore": marker_after_restore,
        "frames_before": frames_before,
        "frames_after": frames_after,
        "leaked_widgets_steady": leaked_widgets,
        "compendium_mid_read_ok": compendium_mid_read_ok,
        "assertions_ok": (
            ("LOADED " + target_rel) in load_reply
            and marker_after_load == "live-v2"
            and "RESTORED" in restore_reply
            and marker_after_restore is None
            and ("LOADED " + target_rel) in load_reply_2
            and "RESTORED" in restore_reply_2
            and leaked_widgets == 0
            and compendium_mid_read_ok
        ),
    }
    return _finalize_scenario("dev_load_hot_reload", sim, t0, details, draw_frames=draw_frames, screenshot_path=screenshot)


SCENARIOS: Dict[str, Callable[..., Dict[str, Any]]] = {
    "cold_warm_reload": scenario_cold_warm_reload,
    "compendium_interactive": scenario_compendium_interactive,
    "counter_async_ah_mail": scenario_counter_async_ah_mail,
    "errands_nav_combat": scenario_errands_nav_combat,
    "agent_chat_live_panels": scenario_agent_chat_live_panels,
    "dev_load_hot_reload": scenario_dev_load_hot_reload,
}


def run_scenario(
    name: str,
    screenshot: Optional[Path] = None,
    sim: Optional[WoWSim] = None,
) -> Dict[str, Any]:
    if name not in SCENARIOS:
        raise KeyError(f"Unknown WoWSim scenario {name!r}; available: {', '.join(SCENARIOS)}")
    return SCENARIOS[name](screenshot, sim=sim)


def run_all_scenarios(save_proof_shots: bool = False) -> Dict[str, Any]:
    results: List[Dict[str, Any]] = []
    passed = 0
    for name in SCENARIOS:
        shot = (PROOF_DIR / f"m4_{name}.png") if (save_proof_shots and name == "compendium_interactive") else None
        res = run_scenario(name, screenshot=shot)
        results.append(res)
        if res["ok"]:
            passed += 1
    return {
        "passed": passed,
        "total": len(results),
        "all_ok": passed == len(results),
        "results": results,
    }
