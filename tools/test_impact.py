"""End-to-end impact selector contracts."""
import json
import subprocess

import verify


def analyze(files):
    return json.loads(subprocess.check_output([verify.WC_DEV, "impact", "--json", *files], cwd=verify.ROOT))


def main():
    if not verify.WC_DEV.is_file():
        subprocess.check_call(verify.command(verify.DEV_BUILD), cwd=verify.ROOT)
    r = analyze(["addon/WowCompanion_Nav/Arrow.lua"])
    assert "WowCompanion_Nav" in r["addons"], r
    assert "WowCompanion_Errands" in r["addon_dependents"], r
    assert "WowCompanion_Nav:nav" in r["capability_consumers"], r
    assert "tools/test_arrow.py" in r["tests_direct"], r
    assert "tools/test_approach.py" in r["tests"], r
    assert r["linters"] == ["wc-dev luarules", "wc-dev luaglobals", "wc-dev check-deps"], r
    assert not r["shipping_index_affected"], r

    pins = analyze(["addon/WowCompanion_Pins/Route.lua"])
    assert "tools/test_route.py" in pins["tests"], pins
    assert "tools/test_wowsim_e2e.py" in pins["tests"], pins
    assert "tools/test_fullstack_sim.py" in pins["tests"], pins
    assert "tools/test_fullstack_sim.py" in analyze(["tools/wowsim/client.py"])["tests"]
    assert "tools/test_ui_design.py" in analyze(["tools/ui_design/filmstrips.py"])["tests"]
    assert "tools/test_offline_ui.py" in analyze(["tools/ui_render/layout.py"])["tests"]
    controller = analyze(["addon/SimpleController/SimpleController.toc"])["tests"]
    assert "tools/test_wowsim_fidelity.py" in controller
    assert "tools/test_wowsim_thirdparty.py" in controller
    assert "tools/test_wowsim_e2e.py" not in controller

    r2 = analyze(["addon/WowCompanion_Bags/BagsEvaluate.lua", "addon/WowCompanion_Errands/WowCompanion_Errands.toc"])
    assert r2["shipping_index_affected"], r2
    assert "the_shipping_index_is_current" in r2["cargo_filters"], r2
    assert "WowCompanion_Bags:bagsEval" in r2["capability_consumers"], r2
    assert "WowCompanion_Market" in r2["capability_consumers"]["WowCompanion_Bags:bagsEval"], r2
    assert "tools/test_bags_evaluate.py" in r2["tests_direct"], r2
    assert "tools/test_errands_route.py" in r2["tests"], r2
    assert len(r2["tests"]) < 40, f"too broad: {len(r2['tests'])} tests"

    r3 = analyze(["src/backups.rs"])
    assert "backups" in r3["rust_modules"], r3
    assert "backups::" in r3["cargo_filters"], r3
    assert "wc-dev check-deps" in r3["linters"], r3

    print(f"test_impact: ok (Arrow={len(r['tests'])}, Bags+Errands={len(r2['tests'])}, backups.rs={len(r3['rust_dependents'])} rev deps)")


if __name__ == "__main__":
    main()
