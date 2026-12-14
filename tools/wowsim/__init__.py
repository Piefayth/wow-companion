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

__all__ = [
    "AddonSpec",
    "AuctionListing",
    "ItemDef",
    "LUA51_CONST_LIMIT",
    "LinkBridge",
    "MailEntry",
    "MailItem",
    "MerchantEntry",
    "QuestEntry",
    "QuestObjective",
    "SecurityEnforcer",
    "TaintReport",
    "WoWSim",
    "WorldState",
    "count_lua51_constants",
    "discover_companion_addons",
    "parse_toc",
    "resolve_load_order",
]
