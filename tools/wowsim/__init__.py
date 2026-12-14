"""Unified simulated World of Warcraft client for offline addon testing, UI rendering, and MCP verification."""
from wowsim.boot import (
    LUA51_CONST_LIMIT,
    AddonSpec,
    count_lua51_constants,
    discover_companion_addons,
    parse_toc,
    resolve_load_order,
)
from wowsim.client import WoWSim
from wowsim.link import LinkBridge
from wowsim.security import SecurityEnforcer, TaintReport
from wowsim.world import (
    AuctionListing,
    ItemDef,
    MailEntry,
    MailItem,
    MerchantEntry,
    QuestEntry,
    QuestObjective,
    WorldState,
)

_STORYBOARD_EXPORTS = frozenset({
    "FILMSTRIP_SCENARIOS",
    "STORYBOARD_ORDER",
    "CaptureEntry",
    "DiffEntry",
    "DiffReport",
    "FilmstripFrame",
    "FilmstripReport",
    "FilmstripStep",
    "StoryboardReport",
    "compare_images",
    "diff_storyboards",
    "generate_storyboard",
    "record_filmstrip",
    "run_filmstrip",
})


def __getattr__(name: str):
    if name in _STORYBOARD_EXPORTS:
        from wowsim import storyboard
        return getattr(storyboard, name)
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")

__all__ = [
    "AddonSpec",
    "AuctionListing",
    "CaptureEntry",
    "DiffEntry",
    "DiffReport",
    "FILMSTRIP_SCENARIOS",
    "FilmstripFrame",
    "FilmstripReport",
    "FilmstripStep",
    "ItemDef",
    "LUA51_CONST_LIMIT",
    "LinkBridge",
    "MailEntry",
    "MailItem",
    "MerchantEntry",
    "QuestEntry",
    "QuestObjective",
    "STORYBOARD_ORDER",
    "SecurityEnforcer",
    "StoryboardReport",
    "TaintReport",
    "WoWSim",
    "WorldState",
    "compare_images",
    "count_lua51_constants",
    "diff_storyboards",
    "discover_companion_addons",
    "generate_storyboard",
    "parse_toc",
    "record_filmstrip",
    "resolve_load_order",
    "run_filmstrip",
]
