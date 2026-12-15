"""Self-improving multi-agent UI design harness built on WoWSim and wowsim-core."""
from ui_design.filmstrips import (
    SUITES,
    capture_loading_filmstrip,
    compare_filmstrip_suites,
    run_compendium_loading_suite,
    set_cold_item_cache,
    snap_page_telemetry,
)
from ui_design.invariants import (
    CrawlReport,
    InvariantReport,
    Violation,
    check_filmstrip_telemetry,
    check_loading_stability,
    check_screen_invariants,
    check_style_purity,
    crawl_screen_input,
    run_invariant_sweep,
)
from ui_design.taste import (
    TasteLedger,
    load_taste_ledger,
    record_verdict,
)

__all__ = [
    "CrawlReport",
    "InvariantReport",
    "SUITES",
    "TasteLedger",
    "Violation",
    "capture_loading_filmstrip",
    "check_filmstrip_telemetry",
    "check_loading_stability",
    "check_screen_invariants",
    "check_style_purity",
    "compare_filmstrip_suites",
    "crawl_screen_input",
    "load_taste_ledger",
    "record_verdict",
    "run_compendium_loading_suite",
    "run_invariant_sweep",
    "set_cold_item_cache",
    "snap_page_telemetry",
]
