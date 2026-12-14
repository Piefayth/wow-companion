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

__all__ = [
    "AddonSpec",
    "LUA51_CONST_LIMIT",
    "WoWSim",
    "count_lua51_constants",
    "discover_companion_addons",
    "parse_toc",
    "resolve_load_order",
]
