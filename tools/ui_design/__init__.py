"""Self-improving multi-agent UI design harness built on WoWSim + ui_render."""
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
    "TasteLedger",
    "Violation",
    "check_filmstrip_telemetry",
    "check_loading_stability",
    "check_screen_invariants",
    "check_style_purity",
    "crawl_screen_input",
    "load_taste_ledger",
    "record_verdict",
    "run_invariant_sweep",
]
