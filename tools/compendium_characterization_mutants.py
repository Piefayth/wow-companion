"""Mutation verifier for the Compendium Step 0 characterization suites.

Applies the smallest (one-line or minimal) fix for EACH of the nine
disagreements in design.md §1.2 plus Decision 5.2 (16 targeted plants across
Lua and Rust) inside an isolated temporary copy — NEVER modifying any file in
the worktree — and asserts:
  1. The unmodified temporary copy passes the suite (exit 0).
  2. Each planted change causes the characterization suite to FAIL (exit != 0)
     and explicitly name the changed answer(s) in its diff/failure output.
  3. Reverting the planted change restores a passing suite (exit 0).

Usage:
    python -I tools/guard.py tools/compendium_characterization_mutants.py
    python -I tools/guard.py tools/compendium_characterization_mutants.py --verify-each-revert
    python -I tools/guard.py tools/compendium_characterization_mutants.py --only D2a_rolesOf_repair_false
    python -I tools/guard.py tools/compendium_characterization_mutants.py --json path/to/out.json
"""
from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

import guard  # noqa: E402


@dataclass(frozen=True)
class Mutant:
    id: str
    disagreement: str
    suite: str  # "lua" or "rust"
    rel_path: str
    old: str
    new: str
    expect_in_failure: tuple[str, ...]
    note: str


MUTANTS: tuple[Mutant, ...] = (
    # Disagreement 1A: FX.serviceHints treats repair=nil ("unchecked") as Baseline hint
    Mutant(
        id="D1a_serviceHints_repair_nil",
        disagreement="Disagreement 1A (design.md §1.2): observed vendor repair=nil overwritten by FX.serviceHints",
        suite="lua",
        rel_path="addon/Harvest_Checklist/BookIndex.lua",
        old='if not known and FX.answers(e,p)~="yes" then out[key] = p.name end',
        new='if not known and FX.answers(e,p)=="no" then out[key] = p.name end',
        expect_in_failure=(
            "K1_npc228_repair_nil.fx_serviceHints_repair",
            "K1_npc228_repair_nil.nearestAll_full_repair.near",
        ),
        note="BookIndex.lua FX.serviceHints stops emitting Baseline hint when FX.answers is 'unchecked'",
    ),
    # Disagreement 1B: repair=false (and repair=nil) Baseline coords leaked by Store.anchors
    Mutant(
        id="D1b_anchors_repair_false",
        disagreement="Disagreement 1B (design.md §1.2): repair=false/nil NPC 228 leaks Baseline coords stamped service='repair'",
        suite="lua",
        rel_path="addon/Harvest_Checklist/BookStore.lua",
        old="\tp = Store.forService(e,map,p,service)",
        new=(
            '\tp = Store.forService(e,map,p,service)\n'
            '\tif service and e and not e.referenceOnly and FX.pick(service) and (FX.answers(e,FX.pick(service))=="no" '
            'or (p.reference and FX.answers(e,FX.pick(service))=="unchecked")) then return {} end'
        ),
        expect_in_failure=(
            "K1_npc228_repair_nil.itemSource_spawn1",
            "K2_npc228_repair_false.itemSource_spawn1",
            "K2_npc228_repair_false.compendium_map_place",
            "K2_npc228_repair_false.pages_row_spot",
        ),
        note="BookStore.lua Store.anchors refuses service='repair' when FX.answers=='no' or reference+'unchecked'",
    ),
    # Disagreement 2A: Provide.lua rolesOf Lua falsy 'or' bug (coordinator's exact plant)
    Mutant(
        id="D2a_rolesOf_repair_false",
        disagreement="Disagreement 2 (design.md §1.2): Provide.lua rolesOf 'B.Fact or B.Claimed' overrides Harvest repair=false",
        suite="lua",
        rel_path="addon/Harvest_Checklist/Provide.lua",
        old='\tif B.Fact(e, "repair") or B.Claimed(e, "repair") then out[#out + 1] = "repair" end',
        new='\tlocal rep = B.Fact(e, "repair"); if rep or (rep == nil and B.Claimed(e, "repair")) then out[#out + 1] = "repair" end',
        expect_in_failure=(
            "K3_harvest_repair_false_vs_eglink.nav_find_role_repair_includes_54: True != False",
            "role_matrix.npc.repair",
        ),
        note="Provide.lua rolesOf nil-aware repair check so Harvest false beats EG Link true (NPC 54 Corina Steele)",
    ),
    # Disagreement 2B: Provide.lua creatureSummary Lua falsy 'or' bug
    Mutant(
        id="D2b_creatureSummary_repair_false",
        disagreement="Disagreement 2 (design.md §1.2): Provide.lua creatureSummary 'B.Fact or B.Claimed' overrides Harvest repair=false",
        suite="lua",
        rel_path="addon/Harvest_Checklist/Provide.lua",
        old='\tif B.Fact(e, "repair") or B.Claimed(e, "repair") then svcs[#svcs + 1] = "Repair" end',
        new='\tlocal rep = B.Fact(e, "repair"); if rep or (rep == nil and B.Claimed(e, "repair")) then svcs[#svcs + 1] = "Repair" end',
        expect_in_failure=(
            "K3_harvest_repair_false_vs_eglink.compendium_thing_services",
        ),
        note="Provide.lua creatureSummary nil-aware repair check so compendium.thing('npc', 54).services omits Repair",
    ),
    # Disagreement 3: Provide.faction disagrees with BookFormat.npcSide on NPC 467 & NPC 1776
    Mutant(
        id="D3_provide_faction",
        disagreement="Disagreement 3 (design.md §1.2): Provide.faction disagrees with BookFormat.npcSide on c.side & single-side react",
        suite="lua",
        rel_path="addon/Harvest_Checklist/Provide.lua",
        old="\tlocal react = e.claims and e.claims.react",
        new="\tif true then return Fmt.npcSide(e) end\n\tlocal react = e.claims and e.claims.react",
        expect_in_failure=(
            "K4_faction_split.npc1776_itemSource_faction",
            "K4_faction_split.npc1776_nav_find_alliance_includes: False != True",
            "K4_faction_split.npc467_itemSource_faction",
            "K4_faction_split.npc467_nav_find_horde_includes: True != False",
            "itemSource:npc:467.faction",
            "itemSource:npc:1776.faction",
        ),
        note="Provide.lua faction(e) delegates to BookFormat.npcSide(e)",
    ),
    # Disagreement 4: Riding trainer tooltip arrival leaves FX.personal.services['riding'] stale
    Mutant(
        id="D4_riding_tooltip_posting",
        disagreement="Disagreement 4 (design.md §1.2): tooltip arrival never updates FX.personal.services['riding']",
        suite="lua",
        rel_path="addon/Harvest_Checklist/BookIndex.lua",
        old="function FX.markNpcChanged(e)\n\tFX.recount(e)",
        new="function FX.markNpcChanged(e)\n\tFX.recount(e)\n\tif e.personal then FX.ans[e] = nil; FX.project(e) end",
        expect_in_failure=(
            "K5_riding_tooltip_stale_posting.after_in_forService_riding: False != True",
            "K5_riding_tooltip_stale_posting.after_in_personal_services: False != True",
        ),
        note="BookIndex.lua FX.markNpcChanged re-projects personal NPC into FX.personal.services['riding']",
    ),
    # Disagreement 5: Ephemeral referenceOnly entity identity in BookStore.entry
    Mutant(
        id="D5_referenceOnly_identity",
        disagreement="Disagreement 5 (design.md §1.2): BookStore.entry returns fresh uncached table for Baseline-only entities",
        suite="lua",
        rel_path="addon/Harvest_Checklist/BookStore.lua",
        old="\tif not e and not pause and C.Claims.BaselineName(kind, id) then\n\t\te = kind == \"npc\" and B.blank(id) or B.blank(nil, id)\n\t\te.unseen, e.referenceOnly, e.claims = true, true, claim\n\t\tmembership(e)\n\tend",
        new=(
            '\tif not e and not pause and C.Claims.BaselineName(kind, id) then\n'
            '\t\tStore._refCache = Store._refCache or setmetatable({}, { __mode = "v" })\n'
            '\t\tlocal rk = kind .. ":" .. id\n'
            '\t\te = Store._refCache[rk]\n'
            '\t\tif not e then\n'
            '\t\t\te = kind == "npc" and B.blank(id) or B.blank(nil, id)\n'
            '\t\t\te.unseen, e.referenceOnly, e.claims = true, true, claim\n'
            '\t\t\tmembership(e)\n'
            '\t\t\tStore._refCache[rk] = e\n'
            '\t\tend\n'
            '\tend'
        ),
        expect_in_failure=(
            "K6_reference_only_identity.same_table: False != True",
        ),
        note="BookStore.lua Store.entry caches Baseline-only entries by key so Store.entry==Store.entry",
    ),
    # Disagreement 6: Harvest-only vendor item missing in Recipe.itemWayShort (fixed in Step 1; plant regression)
    Mutant(
        id="D6_harvest_vendor_itemWayShort",
        disagreement="Disagreement 6 (design.md §1.2): BookRecipeModel.itemWayShort omits Harvest-only vendor items",
        suite="lua",
        rel_path="addon/Harvest_Checklist/BookRecipeModel.lua",
        old=(
            '\tfor _, row in ipairs(Store.personalSources(id)) do\n'
            '\t\tif row.type == "vendor" and row.offer then return "sold by a vendor", false end\n'
            '\t\tif row.type == "trainer" and row.offer then return "taught by a trainer", false end\n'
            '\t\tkinds[row.type] = true\n'
            '\tend'
        ),
        new=(
            '\tfor _, row in ipairs(Store.personalSources(id)) do\n'
            '\t\tif row.type == "trainer" and row.offer then return "taught by a trainer", false end\n'
            '\t\tif row.type ~= "vendor" then kinds[row.type] = true end\n'
            '\tend'
        ),
        expect_in_failure=(
            "K7_harvest_vendor_item_short_way.recipe_itemWayShort: 'sold by a vendor' != ''",
        ),
        note="BookRecipeModel.lua itemWayShort skips personal vendor rows (reintroduces Disagreement 6 / K7)",
    ),
    # Disagreement 7: Guild Vault fails role='guildBanker' in Provide.nav.find
    Mutant(
        id="D7_guild_vault_guildBanker",
        disagreement="Disagreement 7 (design.md §1.2): Guild Vault object:656399 fails nav.find({role='guildBanker'})",
        suite="lua",
        rel_path="addon/Harvest_Checklist/Provide.lua",
        old="\tfor _, w in ipairs(B.Services(e)) do out[#out + 1] = (Fmt.serviceName(w) or w):lower() end",
        new="\tfor _, w in ipairs(B.Services(e)) do out[#out + 1] = (Fmt.serviceName(w) or w):lower(); out[#out + 1] = w:lower() end",
        expect_in_failure=(
            "D5_2_guild_vault_vs_bank.nav_find_guildBanker: False != True",
            "role_matrix.object.guildB: len 0 != 1",
        ),
        note="Provide.lua rolesOf emits canonical service key alongside display label so guildBanker matches",
    ),
    # Decision 5.2: bank stops matching Guild Vaults in nav.find
    Mutant(
        id="D5_2_bank_excludes_guild_vault",
        disagreement="Decision 5.2 (design.md §5.2): bank stops matching Guild Vaults everywhere",
        suite="lua",
        rel_path="addon/Harvest_Checklist/Provide.lua",
        old="\t\t\t\tif not e or not hasAny(rolesOf(e),q.role) then return end",
        new='\t\t\t\tif not e or (q.role and q.role:lower() == "bank" and FX.answers(e, FX.pick("bank")) ~= "yes") or not hasAny(rolesOf(e),q.role) then return end',
        expect_in_failure=(
            "D5_2_guild_vault_vs_bank.nav_find_bank: True != False",
            "role_matrix.object.bank",
            "nav_find.guild_vault_bank",
        ),
        note="Provide.lua nav.find routes exact role='bank' through FX.answers(bank) so Guild Vault stops matching",
    ),
    # Disagreement 8A: Rust src/compendium.rs folds |quest / |group loot into plain drops
    Mutant(
        id="D8a_rust_qualified_loot",
        disagreement="Disagreement 8A (design.md §1.2): src/compendium.rs folds |quest and |group loot into plain drops",
        suite="rust",
        rel_path="src/compendium.rs",
        old='                        let address = index.trim_matches(\'"\');',
        new='                        let address = index.trim_matches(\'"\');\n                        if address.contains("|quest") || address.contains("|group") { continue; }',
        expect_in_failure=(
            "K9a item 4870 / NPC 3128 baseline",
        ),
        note="src/compendium.rs excludes |quest and |group entries from plain book.loot drops",
    ),
    # Disagreement 8B: Rust src/compendium.rs drops Baseline quest givers when EG Link has any
    Mutant(
        id="D8b_rust_quest_givers",
        disagreement="Disagreement 8B (design.md §1.2): src/compendium.rs suppresses all Baseline givers on Quest 109",
        suite="rust",
        rel_path="src/compendium.rs",
        old=(
            '        for (key, i, j) in [("givers", 13, 4), ("enders", 14, 5)] {\n'
            '            list(c, key, self.targets(eg(i)));\n'
            '            if !c.contains_key(key) {\n'
            '                list(b, key, self.targets(base(j)).into_iter().filter(|t| start.is_none() || t["kind"] != "item"));\n'
            '            }\n'
            '        }'
        ),
        new=(
            '        for (key, i, j) in [("givers", 13, 4), ("enders", 14, 5)] {\n'
            '            let crowd = self.targets(eg(i));\n'
            '            let have: BTreeSet<(String, u64)> = crowd.iter().map(|t| (t["kind"].as_str().unwrap_or("").to_string(), t["id"].as_u64().unwrap_or(0))).collect();\n'
            '            list(c, key, crowd);\n'
            '            list(b, key, self.targets(base(j)).into_iter().filter(|t| (start.is_none() || t["kind"] != "item") && !have.contains(&(t["kind"].as_str().unwrap_or("").to_string(), t["id"].as_u64().unwrap_or(0)))));\n'
            '        }'
        ),
        expect_in_failure=(
            "K9b Quest 109 baseline",
        ),
        note="src/compendium.rs per-entity Baseline quest giver gap-fill restores npc:233 & npc:237 on Quest 109",
    ),
    # Disagreement 8C: Rust src/compendium.rs ignores deaths/near when suppressing Baseline spawns
    Mutant(
        id="D8c_rust_died_suppresses_baseline",
        disagreement="Disagreement 8C (design.md §1.2): src/compendium.rs ignores eg.deaths/DropTables on NPC 7156 map 1448",
        suite="rust",
        rel_path="src/compendium.rs",
        old='                    if key == "spawns" {\n                        maps.insert(map);\n                    }',
        new='                    maps.insert(map);',
        expect_in_failure=(
            "K9c NPC 7156 baseline",
        ),
        note="src/compendium.rs includes deaths/near maps in Baseline spawn suppression set",
    ),
    # Disagreement 9A: BookMap.drawMapPlace collapses pick:repair onto pick:vendor
    Mutant(
        id="D9a_bookmap_service_match",
        disagreement="Disagreement 9A (design.md §1.2): BookMap.drawMapPlace matches subject by keyOf(e) ignoring service",
        suite="lua",
        rel_path="addon/WowCompanion_Compendium/BookMap.lua",
        old="\t\t\tif (subject.travel and subject.key == it.key) or (subject.e and it.e and keyOf(it.e) == keyOf(subject.e)) then found = it break end",
        new="\t\t\tif (subject.travel and subject.key == it.key) or (subject.e and it.e and keyOf(it.e) == keyOf(subject.e) and (not subject.service or it.service == subject.service)) then found = it break end",
        expect_in_failure=(
            "K8_map_selection_and_guide_service.drawMapPlace_chosen_key: 'pick:vendor:npc:228' != 'pick:repair:npc:228'",
            "K8_map_selection_and_guide_service.drawMapPlace_chosen_service: 'vendor' != 'repair'",
        ),
        note="BookMap.lua drawMapPlace preserves service identity when matching subject against stops",
    ),
    # Disagreement 9B: BookTab.subjectRow drops c.service on Map view
    Mutant(
        id="D9b_booktab_subjectRow_service",
        disagreement="Disagreement 9B (design.md §1.2): BookTab.subjectRow omits c.service on Map view",
        suite="lua",
        rel_path="addon/WowCompanion_Compendium/BookTab.lua",
        old="\t\treturn c and Store.read(UI.reader,P.subject,c.e, nav:Top().place.map, c.placed)",
        new="\t\treturn c and Store.read(UI.reader,P.subject,c.e, nav:Top().place.map, c.placed, c.service)",
        expect_in_failure=(
            "K8_map_selection_and_guide_service.subjectRow_service_on_map: unexpected key 'repair'",
        ),
        note="BookTab.lua subjectRow passes c.service into P.subject",
    ),
    # Disagreement 9C: BookGuide.step does not stop when service is revoked
    Mutant(
        id="D9c_bookguide_service_revocation",
        disagreement="Disagreement 9C (design.md §1.2): BookGuide.step leaves guide active after service revoked",
        suite="lua",
        rel_path="addon/WowCompanion_Compendium/BookGuide.lua",
        old="\t\tif not placed then return GD.stop() end",
        new='\t\tif not placed or (g.service and C.BookIndex.pick(g.service) and C.BookIndex.answers(g.e, C.BookIndex.pick(g.service)) == "no") then return GD.stop() end',
        expect_in_failure=(
            "K8_map_selection_and_guide_service.guide_still_active_after_repair_revoked: True != False",
        ),
        note="BookGuide.lua GD.step stops guide when service answer flips to 'no'",
    ),
)

NEEDED_ADDONS = (
    "Compendium_Baseline",
    "Compendium_DropTables",
    "Compendium_EGLink",
    "Compendium_Places",
    "Compendium_Professions",
    "Compendium_Spells",
    "Harvest",
    "Harvest_Checklist",
    "WowCompanion",
    "WowCompanion_Compendium",
    "WowCompanion_Errands",
    "WowCompanion_Items",
    "WowCompanion_Loot",
    "WowCompanion_Market",
)


def _link_dir_lines(links: list[tuple[Path, Path]]) -> list[str]:
    if os.name == "nt":
        return [f'mklink /J "{dst}" "{src}"' for dst, src in links]
    for dst, src in links:
        os.symlink(src, dst, target_is_directory=True)
    return []


def _create_lua_temp_copy(troot: Path) -> None:
    """Create a minimal isolated copy of the repo for Lua mutant testing."""
    shutil.copytree(ROOT / "tools", troot / "tools", ignore=shutil.ignore_patterns("__pycache__"))
    (troot / "addon").mkdir()
    if (ROOT / ".git").is_file():
        shutil.copyfile(ROOT / ".git", troot / ".git")
    elif (ROOT / ".git").is_dir():
        pass

    links: list[tuple[Path, Path]] = [
        (troot / "crates", ROOT / "crates"),
        (troot / "src", ROOT / "src"),
        (troot / "docs", ROOT / "docs"),
    ]
    if (ROOT / "target").is_dir():
        links.append((troot / "target", ROOT / "target"))
    if (ROOT / ".git").is_dir():
        links.append((troot / ".git", ROOT / ".git"))

    for name in NEEDED_ADDONS:
        src_dir = ROOT / "addon" / name
        if not src_dir.is_dir():
            continue
        if name in ("Harvest_Checklist", "WowCompanion_Compendium"):
            shutil.copytree(src_dir, troot / "addon" / name)
        else:
            links.append((troot / "addon" / name, src_dir))

    cmd_lines = _link_dir_lines(links)
    if cmd_lines:
        bat = troot / "_mklinks.cmd"
        bat.write_text("@echo off\r\n" + "\r\n".join(cmd_lines) + "\r\n", encoding="utf-8")
        subprocess.check_call(["cmd", "/c", str(bat)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        bat.unlink()


def _prepare_rust_workspace(troot: Path) -> None:
    """Create or refresh an isolated Rust temp workspace outside any .git checkout.

    Keeps troot/target cached across runs (outside the worktree's target/ and
    outside any .git checkout so build.rs passes and wow-companion.exe finds
    troot/addon and troot/agent when walking up from troot/target/debug/).
    """
    troot.mkdir(parents=True, exist_ok=True)
    for fname in ("Cargo.toml", "Cargo.lock", "build.rs"):
        src = ROOT / fname
        if src.is_file():
            shutil.copyfile(src, troot / fname)
    for dname in ("src", "tests"):
        dst = troot / dname
        if dst.exists():
            shutil.rmtree(dst)
        shutil.copytree(ROOT / dname, dst)
    links: list[tuple[Path, Path]] = []
    for opt in ("crates", "addon", "agent", "docs", "tools"):
        src = ROOT / opt
        dst = troot / opt
        if not src.is_dir():
            continue
        if dst.exists() or dst.is_symlink():
            if dst.resolve() == src.resolve():
                continue
            if os.name == "nt":
                dst.rmdir()
            else:
                dst.unlink()
        links.append((dst, src))
    cmd_lines = _link_dir_lines(links)
    if cmd_lines:
        bat = troot / "_mklinks.cmd"
        bat.write_text("@echo off\r\n" + "\r\n".join(cmd_lines) + "\r\n", encoding="utf-8")
        subprocess.check_call(["cmd", "/c", str(bat)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        bat.unlink()


def _run_rust_suite(troot: Path) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env.pop("CARGO_TARGET_DIR", None)
    return subprocess.run(
        [
            "cargo",
            "test",
            "--manifest-path",
            str(troot / "Cargo.toml"),
            "-j",
            "2",
            "--no-default-features",
            "--locked",
            "--test",
            "compendium_characterization",
            "--",
            "--nocapture",
        ],
        cwd=str(troot),
        env=env,
        capture_output=True,
        text=True,
    )


def _run_lua_suite(troot: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [
            sys.executable,
            "-I",
            str(troot / "tools" / "guard.py"),
            str(troot / "tools" / "test_compendium_characterization.py"),
        ],
        cwd=str(troot),
        capture_output=True,
        text=True,
    )


def _apply_patch(path: Path, old: str, new: str) -> tuple[bytes, int]:
    orig_bytes = path.read_bytes()
    text = orig_bytes.decode("utf-8")
    # Handle CRLF files transparently while preserving line endings
    eol = "\r\n" if "\r\n" in text else "\n"
    norm_text = text.replace("\r\n", "\n")
    count = norm_text.count(old)
    assert count == 1, f"Expected 1 occurrence of target in {path}, found {count}"
    line_no = norm_text[: norm_text.index(old)].count("\n") + 1
    mutated = norm_text.replace(old, new, 1).replace("\n", eol)
    path.write_bytes(mutated.encode("utf-8"))
    return orig_bytes, line_no


def _extract_failure_excerpt(suite: str, stdout: str, stderr: str) -> str:
    combined = (stdout + "\n" + stderr).strip()
    lines = [ln for ln in combined.splitlines() if ln.strip()]
    if suite == "lua":
        for i, ln in enumerate(lines):
            if "AssertionError:" in ln:
                return "\n".join(lines[i : i + 18])
        return "\n".join(lines[-18:])
    # Rust panic excerpt
    for i, ln in enumerate(lines):
        if "panicked at" in ln:
            return "\n".join(lines[i : i + 14])
    return "\n".join(lines[-18:])


def _run_lua_mutant(mutant: Mutant, verify_revert: bool) -> dict[str, Any]:
    t0 = time.perf_counter()
    with tempfile.TemporaryDirectory(prefix=f"wc_mut_{mutant.id}_") as tmp:
        troot = Path(tmp)
        _create_lua_temp_copy(troot)
        target = troot / mutant.rel_path
        orig_bytes, line_no = _apply_patch(target, mutant.old, mutant.new)

        fail_proc = _run_lua_suite(troot)
        combined_fail = fail_proc.stdout + "\n" + fail_proc.stderr
        assert fail_proc.returncode != 0, (
            f"MUTANT SURVIVED ({mutant.id}): suite exited 0!\n"
            f"stdout={fail_proc.stdout}\nstderr={fail_proc.stderr}"
        )
        missing = [tok for tok in mutant.expect_in_failure if tok not in combined_fail]
        assert not missing, (
            f"MUTANT FAILED WITHOUT NAMING EXPECTED ANSWER ({mutant.id}): missing={missing}\n"
            f"output:\n{combined_fail}"
        )

        # Revert inside temp copy
        target.write_bytes(orig_bytes)
        revert_rc = None
        revert_stdout = None
        if verify_revert:
            rev_proc = _run_lua_suite(troot)
            assert rev_proc.returncode == 0, (
                f"REVERT FAILED ({mutant.id}): rc={rev_proc.returncode}\n"
                f"stdout={rev_proc.stdout}\nstderr={rev_proc.stderr}"
            )
            revert_rc = rev_proc.returncode
            revert_stdout = rev_proc.stdout.strip()

        return {
            "id": mutant.id,
            "disagreement": mutant.disagreement,
            "suite": mutant.suite,
            "file_line": f"{mutant.rel_path}:{line_no}",
            "note": mutant.note,
            "old": mutant.old,
            "new": mutant.new,
            "fail_returncode": fail_proc.returncode,
            "fail_excerpt": _extract_failure_excerpt("lua", fail_proc.stdout, fail_proc.stderr),
            "expected_tokens_matched": list(mutant.expect_in_failure),
            "revert_returncode": revert_rc,
            "revert_stdout": revert_stdout,
            "elapsed_s": round(time.perf_counter() - t0, 2),
        }


def _run_rust_mutants(mutants: list[Mutant], verify_revert: bool) -> list[dict[str, Any]]:
    if not mutants:
        return []
    results: list[dict[str, Any]] = []
    key = hashlib.sha1(str(ROOT.resolve()).lower().encode()).hexdigest()[:12]
    troot = Path(tempfile.gettempdir()) / f"wc_compendium_mutant_rust_ws_{key}"
    _prepare_rust_workspace(troot)
    # Baseline pass on clean temp workspace first (also warms cargo deps once)
    base_proc = _run_rust_suite(troot)
    assert base_proc.returncode == 0, (
        f"Rust baseline failed in temp copy:\n{base_proc.stdout}\n{base_proc.stderr}"
    )
    for mutant in mutants:
        t0 = time.perf_counter()
        target = troot / mutant.rel_path
        orig_bytes, line_no = _apply_patch(target, mutant.old, mutant.new)
        try:
            fail_proc = _run_rust_suite(troot)
            combined_fail = fail_proc.stdout + "\n" + fail_proc.stderr
            assert fail_proc.returncode != 0, (
                f"MUTANT SURVIVED ({mutant.id}): cargo test exited 0!\n{combined_fail}"
            )
            missing = [tok for tok in mutant.expect_in_failure if tok not in combined_fail]
            assert not missing, (
                f"MUTANT FAILED WITHOUT NAMING EXPECTED ANSWER ({mutant.id}): missing={missing}\n"
                f"output:\n{combined_fail}"
            )
        finally:
            # Always revert in temp copy
            target.write_bytes(orig_bytes)

        revert_rc = None
        revert_stdout = None
        if verify_revert:
            rev_proc = _run_rust_suite(troot)
            assert rev_proc.returncode == 0, (
                f"REVERT FAILED ({mutant.id}): rc={rev_proc.returncode}\n"
                f"{rev_proc.stdout}\n{rev_proc.stderr}"
            )
            revert_rc = rev_proc.returncode
            revert_lines = [
                ln for ln in rev_proc.stdout.splitlines()
                if "rust_compendium_characterization" in ln or "test result:" in ln
            ]
            revert_stdout = "\n".join(revert_lines)

        results.append(
            {
                "id": mutant.id,
                "disagreement": mutant.disagreement,
                "suite": mutant.suite,
                "file_line": f"{mutant.rel_path}:{line_no}",
                "note": mutant.note,
                "old": mutant.old,
                "new": mutant.new,
                "fail_returncode": fail_proc.returncode,
                "fail_excerpt": _extract_failure_excerpt("rust", fail_proc.stdout, fail_proc.stderr),
                "expected_tokens_matched": list(mutant.expect_in_failure),
                "revert_returncode": revert_rc,
                "revert_stdout": revert_stdout,
                "elapsed_s": round(time.perf_counter() - t0, 2),
            }
        )
    return results


def main() -> None:
    parser = argparse.ArgumentParser(description="Verify Compendium characterization suite catches all planted fixes.")
    parser.add_argument("--verify-each-revert", action="store_true", help="Re-run suite after reverting each individual plant.")
    parser.add_argument("--only", action="append", default=[], help="Run only specific mutant ID(s).")
    parser.add_argument("--workers", type=int, default=guard.workers(4), help="Parallel workers for Lua mutants.")
    parser.add_argument("--json", type=Path, default=None, help="Write structured results JSON to path.")
    args = parser.parse_args()

    selected = [m for m in MUTANTS if not args.only or m.id in args.only]
    assert selected, f"No mutants matched --only={args.only}"
    lua_mutants = [m for m in selected if m.suite == "lua"]
    rust_mutants = [m for m in selected if m.suite == "rust"]

    t_start = time.perf_counter()
    results_by_id: dict[str, dict[str, Any]] = {}

    # Verify unmodified Lua baseline passes in an isolated temp copy
    lua_baseline = None
    if lua_mutants:
        with tempfile.TemporaryDirectory(prefix="wc_mut_lua_base_") as tmp:
            troot = Path(tmp)
            _create_lua_temp_copy(troot)
            proc = _run_lua_suite(troot)
            assert proc.returncode == 0, f"Lua baseline failed:\n{proc.stdout}\n{proc.stderr}"
            lua_baseline = proc.stdout.strip()
            print(f"[baseline lua] PASS: {lua_baseline}")

        with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.workers)) as pool:
            futs = {pool.submit(_run_lua_mutant, m, args.verify_each_revert): m for m in lua_mutants}
            for fut in concurrent.futures.as_completed(futs):
                res = fut.result()
                results_by_id[res["id"]] = res
                rev_tag = f", revert=PASS" if res["revert_returncode"] == 0 else ""
                print(
                    f"[CAUGHT] {res['id']} ({res['file_line']}) rc={res['fail_returncode']}{rev_tag} "
                    f"[{res['elapsed_s']:.2f}s]"
                )

    for res in _run_rust_mutants(rust_mutants, args.verify_each_revert):
        results_by_id[res["id"]] = res
        rev_tag = f", revert=PASS" if res["revert_returncode"] == 0 else ""
        print(
            f"[CAUGHT] {res['id']} ({res['file_line']}) rc={res['fail_returncode']}{rev_tag} "
            f"[{res['elapsed_s']:.2f}s]"
        )

    ordered = [results_by_id[m.id] for m in selected]
    elapsed_total = round(time.perf_counter() - t_start, 2)
    summary = {
        "total_plants": len(ordered),
        "caught": len(ordered),
        "verify_each_revert": args.verify_each_revert,
        "elapsed_s": elapsed_total,
        "lua_baseline": lua_baseline,
        "plants": ordered,
    }
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")

    print(f"All {len(ordered)}/{len(ordered)} Compendium characterization plants caught in {elapsed_total:.2f}s.")


if __name__ == "__main__":
    main()
