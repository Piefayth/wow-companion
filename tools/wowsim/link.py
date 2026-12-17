"""Simulated PC <-> Game Link, Mail slots, Sound bells, FSB2 Stream, and Pixel Strip bridge.

Drives real production `WowCompanion_Link` Lua code (`Link.lua`, `Status.lua`, `Stream.lua`,
`StreamDecode.lua`, `Inflate.lua`, `Strip.lua`) with zero shortcuts or mocks of addon logic:
  - 512 virtual LoD slot addons (`WowCompanion_S001`..`WowCompanion_S512`)
  - Real `PlaySoundFile` / `C_Sound.IsPlaying` / `StopSound` bells for heartbeat (`pulse-a/b.wav`),
    Mail (`g<set>-<nnn>.wav`), and FSB2 stream (`s-<nn>.wav`)
  - Real FSB2 binary encoder + `WowCompanionStreamMeterFont` glyph-width transport (`Cal.ttf`, `Bank/NNNNN.ttf`)
  - Real pixel-cell RGB decoder for `WowCompanionStrip` (`C0FFEE` / `123456` + running-sum checksums)
"""
from __future__ import annotations

import re
import struct
import zlib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

LINK_LUA = Path(__file__).resolve().parents[2] / "addon" / "WowCompanion_Link" / "Link.lua"

# Minimal Link.lua dev_load fixtures used by unit tests (test_preview.py, test_preview_session.py)
DEV_LOAD_GAME = r"""
WowCompanion_Build = "stamp"
WC = { Held = function() return HELD end }
FIGHT = nil
SENT = {}
WowCompanion_Strip = { Send = function(text) SENT[#SENT + 1] = text end }
WC.Link = { StripSend = function(text, seconds) return WowCompanion_Strip.Send(text, seconds) end }
LOADED = { WowCompanion = true, WowCompanion_Bags = true, WowCompanion_Counter = true }
C_AddOns = { IsAddOnLoaded = function(name) return LOADED[name] == true end }
function time() return 1000 end
ScriptErrorsFrame = { errorData = {} }
"""
DEV_LOAD_STYLE = """local Style = {}
WC.Style = Style
Style.GOLD = { 1, 0.8, 0 }
function Style.Name() return "old " .. Style.GOLD[1] end
"""
DEV_LOAD_PAGE = "local S = WC.Style\nfunction PAGE_DRAWS() return S.Name(), S.NEW end\n"
DEV_LOAD_NEW_STYLE = """local Style = {}
WC.Style = Style
Style.GOLD = { 0.5, 0.8, 0 }
Style.NEW = "new field"
function Style.Name() return "new " .. Style.GOLD[1] end
function Style.Remember(v) Style.remembered = v end
"""

FSB2_HEADER = struct.Struct(">4sBIHHHHH")
FSB2_ACTIVITY_PREFIX = struct.Struct(">BBQIIIBBBHHHBBBB")
FSB2_RAMP = bytes(range(256)) + bytes.fromhex("29058c73")
FSB2_CAPACITY = 8192
SLOT_COUNT = 512

SLOT_TO_CONV: Dict[str, int] = {
    "": 0,
    "main": 0,
    "l1": 1,
    "l2": 2,
    "r1": 3,
    "r2": 4,
    "quick": 5,
}


def conv_index(slot: str) -> int:
    if slot in SLOT_TO_CONV:
        return SLOT_TO_CONV[slot]
    m = re.fullmatch(r"c(\d+)", slot)
    if m:
        return int(m.group(1)) + 5
    raise ValueError(f"Unknown conversation slot: {slot!r}")


def _crc32_bytes(data: bytes) -> bytes:
    return struct.pack(">I", zlib.crc32(data) & 0xFFFFFFFF)


def encode_panel_value(val: Any) -> bytes:
    """Encode a Python value into `StreamDecode.lua`'s exact binary panel() grammar."""
    if isinstance(val, bool):
        return b"\x01" if val else b"\x00"
    if isinstance(val, str):
        raw = val.encode("utf-8")
        return struct.pack(">BH", 2, len(raw)) + raw
    if isinstance(val, (int, float)):
        raw = repr(val).encode("ascii")
        return struct.pack(">BH", 3, len(raw)) + raw
    if isinstance(val, (list, tuple)):
        parts = [struct.pack(">BH", 4, len(val))]
        for item in val:
            parts.append(encode_panel_value(item))
        return b"".join(parts)
    if isinstance(val, dict):
        items = [(k, v) for k, v in val.items() if v is not None]
        parts = [struct.pack(">BH", 5, len(items))]
        for k, v in items:
            kb = str(k).encode("ascii")
            parts.append(struct.pack(">B", len(kb)) + kb)
            parts.append(encode_panel_value(v))
        return b"".join(parts)
    raise TypeError(f"Unsupported panel value type: {type(val)!r}")


def encode_panel_records(
    slot: str,
    spec: Optional[Dict[str, Any]],
    revision: int,
    page: Optional[int] = None,
    job: int = 0,
    writer: int = 0,
    clear: bool = False,
) -> List[bytes]:
    """Encode a kind=2 panel revision (or close) into 1..6 FSB2 record byte chunks: the header
    carries the panel file's revision, the job whose page it is (0 for none), and how many
    revisions back its page began; the tail the closed flag, the chunk, the chunks, the job
    that wrote the revision (0 for none) and the chunk's length (src/stream/wire.rs panel_record)."""
    conv = conv_index(slot)
    page = revision if page is None else page

    def header(flags: int, idx: int, count: int, size: int) -> bytes:
        return struct.pack(">BBQIIIBBBQH", 2, conv, revision, job >> 32, job & 0xFFFFFFFF, revision - page,
                           flags, idx, count, writer, size)

    if clear or spec is None:
        return [header(1, 0, 1, 0)]
    payload = encode_panel_value(spec)
    chunk_size = 984  # src/stream/wire.rs PANEL_CHUNK
    chunks = [payload[i : i + chunk_size] for i in range(0, len(payload), chunk_size)]
    if not chunks or len(chunks) > 6:
        raise ValueError(f"Panel payload must split into 1..6 chunks of <={chunk_size}B, got {len(chunks)}")
    return [header(0, idx, len(chunks), len(ch)) + ch for idx, ch in enumerate(chunks)]


def encode_activity_record(
    slot: str,
    lead: int,
    attempt: int = 1,
    round_: int = 0,
    revision: int = 1,
    phase: int = 4,
    tool: int = 0,
    tool_event: int = 0,
    detail: str = "",
    caption: str = "",
    thought: str = "",
) -> bytes:
    """Encode a kind=0 activity record."""
    conv = conv_index(slot)
    db = detail.encode("utf-8")
    cb = caption.encode("utf-8")
    tb = thought.encode("utf-8")
    prefix = FSB2_ACTIVITY_PREFIX.pack(
        0, conv, lead, attempt, round_, revision,
        phase, tool, tool_event,
        0, 0, 0,
        len(db), len(cb), len(tb), 0,
    )
    return prefix + db + cb + tb


def encode_chat_record(
    slot: str,
    text: str,
    lead: int,
    attempt: int = 1,
    round_: int = 0,
    revision: int = 1,
    offset: int = 0,
    total: Optional[int] = None,
    omitted: bool = False,
) -> bytes:
    """Encode a kind=1 streaming chat record."""
    conv = conv_index(slot)
    tb = text.encode("utf-8")
    tot = len(tb) if total is None else total
    return struct.pack(
        ">BBQIIIBHHH",
        1, conv, lead, attempt, round_, revision,
        1 if omitted else 0, offset, tot, len(tb),
    ) + tb


def encode_fsb2_packet(
    records: Sequence[bytes],
    generation: int,
    seq: int,
    slot: int,
    end_slot: Optional[int] = None,
    compress: bool = False,
) -> bytes:
    """Wrap one or more FSB2 records into a verified FSB2 frame with CRC32."""
    end = slot if end_slot is None else end_slot
    if not (1 <= len(records) <= 18):
        raise ValueError(f"FSB2 packet expects 1..18 records, got {len(records)}")
    raw = bytes([0x80 + len(records)]) + b"".join(records)
    body = zlib.compress(raw) if compress else raw
    if len(body) >= len(raw):
        compress = False
        body = raw
    flags = (2 if end > slot else 0) + (1 if compress else 0)
    head = FSB2_HEADER.pack(b"FSB2", flags, generation, seq, slot, end, len(raw), len(body))
    return head + body + _crc32_bytes(head + body)


def decode_strip_cells(cells: Dict[int, Tuple[int, int, int]]) -> str:
    """Decode raw payload text from `WowCompanionStrip`'s RGB pixel cells (exact `src/strip.rs` protocol)."""
    if 0 not in cells or 1 not in cells or 2 not in cells or 3 not in cells or 4 not in cells:
        raise ValueError("Strip missing header cells")
    if cells[0] != (0xC0, 0xFF, 0xEE) or cells[1] != (0x12, 0x34, 0x56):
        raise ValueError(f"Invalid strip magic: {cells[0]} {cells[1]}")

    def unpack24(rgb: Tuple[int, int, int]) -> int:
        return (rgb[0] << 16) | (rgb[1] << 8) | rgb[2]

    length = unpack24(cells[2])
    expect_a = unpack24(cells[3])
    expect_b = unpack24(cells[4])
    raw = bytearray()
    num_data_cells = (length + 2) // 3
    for k in range(num_data_cells):
        r, g, b = cells.get(5 + k, (0, 0, 0))
        raw.extend((r, g, b))
    payload = bytes(raw[:length])
    a, b = 0, 0
    for byte in payload:
        a = (a + byte) % 16777216
        b = (b + a) % 16777216
    if a != expect_a or b != expect_b:
        raise ValueError(f"Strip checksum mismatch: got ({a}, {b}), expected ({expect_a}, {expect_b})")
    return payload.decode("utf-8", errors="replace")


def _to_lua(lua: Any, obj: Any) -> Any:
    """Recursively convert Python primitives/lists/dicts to Lua 5.1 tables."""
    if isinstance(obj, dict):
        t = lua.table()
        for k, v in obj.items():
            if v is not None:
                t[k] = _to_lua(lua, v)
        return t
    if isinstance(obj, (list, tuple)):
        t = lua.table()
        for i, v in enumerate(obj, 1):
            t[i] = _to_lua(lua, v)
        return t
    return obj


_LINK_SOUND_STRIP_LUA = r"""
local LINK_PY = ...

-- Wire PlaySoundFile / C_Sound.IsPlaying / StopSound to LinkBridge (installed before TaintAudit snapshot)
function PlaySoundFile(path, channel)
	return LINK_PY.play_sound_file(tostring(path or ""), tostring(channel or "Master"))
end
function StopSound(handle)
	if handle ~= nil then LINK_PY.stop_sound(handle) end
end
C_Sound.PlaySoundFile = PlaySoundFile
C_Sound.StopSound = StopSound
C_Sound.IsPlaying = function(handle)
	if handle == nil then return false end
	return LINK_PY.is_sound_playing(handle)
end

-- Real FSB2 font-meter transport on WowCompanionStreamMeterFont (exact StreamDecode.lua contract)
do
	local origCreateFont = CreateFont
	function CreateFont(name)
		local f = origCreateFont(name)
		if name == "WowCompanionStreamMeterFont" then
			function f:SetFont(path, size, flags)
				local ok = LINK_PY.stream_set_font(tostring(path or ""), tonumber(size) or 0, tostring(flags or ""))
				if not ok then return false end
				self._streamPath = tostring(path or "")
				self._streamSize = tonumber(size) or 64
				return nil
			end
			function f:GetFont()
				if self._streamPath then return self._streamPath, self._streamSize or 64 end
				return "font", 12
			end
		end
		return f
	end
end

-- Hook WowCompanionStrip:Show to decode the real drawn RGB pixel cells into LinkBridge
function _SIM_INSTALL_STRIP_HOOK()
	if not WowCompanionStrip or WowCompanionStrip._simStripHooked then return end
	WowCompanionStrip._simStripHooked = true
	local origShow = WowCompanionStrip.Show
	function WowCompanionStrip:Show()
		origShow(self)
		local out = {}
		for _, child in ipairs(self.children or {}) do
			local colTable = child.colour or child.color
			if child.kind == "Texture" and child.shown and colTable and child.points and child.points[1] then
				local pt = child.points[1]
				local x = tonumber(pt[4]) or 0
				local y = tonumber(pt[5]) or 0
				local col = math.floor(x / 4 + 0.5)
				local row = math.floor(y / 4 + 0.5)
				local idx = row * 256 + col
				local r = math.floor((colTable[1] or 0) * 255 + 0.5)
				local g = math.floor((colTable[2] or 0) * 255 + 0.5)
				local b = math.floor((colTable[3] or 0) * 255 + 0.5)
				out[idx] = { r, g, b }
			end
		end
		LINK_PY.on_strip_drawn(out)
	end
end
"""

_LINK_STREAM_FONT_HOOKS_LUA = r"""
local LINK_PY = ...
-- Wrap REGION_METHODS font-meter queries for WowCompanionStreamMeterFont
do
	local mt = getmetatable(UIParent)
	local m = mt and mt.__index
	if type(m) == "table" then
		local origSetFontObj = m.SetFontObject
		local origGetFont = m.GetFont
		local origGetStringWidth = m.GetStringWidth
		m.SetFontObject = function(self, fontObj)
			self._simFontObj = fontObj
			if origSetFontObj then return origSetFontObj(self, fontObj) end
		end
		m.GetFont = function(self)
			if self._simFontObj and self._simFontObj._streamPath then
				return self._simFontObj:GetFont()
			end
			if origGetFont then return origGetFont(self) end
			return "font", 12
		end
		m.GetStringWidth = function(self)
			local fo = self._simFontObj
			if fo and fo._streamPath and type(self.text) == "string" and #self.text == 6 then
				local a, b, c = self.text:byte(1, 3)
				if a == 238 and self.text:sub(4) == string.char(238, 128, 130) then
					local idx = (b - 128) * 64 + (c - 128)
					local scale = UIParent:GetEffectiveScale()
					local w = LINK_PY.stream_glyph_width(fo._streamPath, idx, scale)
					if w then return w end
				end
			end
			return origGetStringWidth(self)
		end
	end
end
"""


class LinkBridge:
    """Simulated PC companion wire bridge bound to a `WoWSim` instance."""

    def __init__(self, build: str = "sim-build-1", slot_count: int = SLOT_COUNT) -> None:
        self.build: str = build
        self.slot_count: int = slot_count
        self.slot_names = frozenset(f"WowCompanion_S{i:03d}" for i in range(1, slot_count + 1))

        self.sim: Any = None
        self.connected: bool = False
        self.heartbeat_bell: Optional[str] = None  # "a", "b", or None

        # Mail session state
        self.bell: int = 0
        self.writes: List[Dict[str, Any]] = []
        self._next_sound_handle: int = 100
        self._active_sounds: Dict[int, str] = {}

        # FSB2 Stream state
        self.stream_generation: int = 1
        self.stream_next_slot: int = 1
        self.stream_next_seq: int = 1
        self.stream_bank: Dict[int, bytes] = {}
        self.stream_seq_ready: Dict[int, bool] = {}
        self._panel_revisions: Dict[str, int] = {}
        self._panel_pages: Dict[str, int] = {}

        # Uplink Strip captures (decoded directly from WowCompanionStrip RGB cells)
        self.strip_payloads: List[str] = []
        self.fact = None
        self.stream_ad: bool = True

    def bind(self, sim: Any) -> None:
        """Bind onto a freshly spawned Lua VM before addons load (and before TaintAudit snapshot)."""
        self.sim = sim
        g = sim.lua.globals()
        g.WowCompanion_Build = self.build
        self._active_sounds.clear()

        # Reset per-session Mail writes on every fresh VM (cold boot or sim.reload())
        self.bell = 0
        self.writes = []

        cb = self._py_callbacks()
        self._cb_ref = cb
        self._cb_lua_tbl = sim.lua.table_from(cb)
        setup = sim.lua.eval(f"function(...) {_LINK_SOUND_STRIP_LUA} end")
        setup(self._cb_lua_tbl)
        self.install_stream_font_hooks()

        # On reload (or pre-connected boot), seed WowCompanion_Mail just like WowCompanion_Mailbox/Mail.lua on disk
        if self.connected:
            self._seed_startup_mail()

    def install_stream_font_hooks(self) -> None:
        """Install FSB2 font-meter hooks on REGION_METHODS."""
        if self.sim is None or self.sim.lua is None or getattr(self, "_cb_ref", None) is None:
            return
        self._cb_lua_tbl = self.sim.lua.table_from(self._cb_ref)
        fn = self.sim.lua.eval(f"function(...) {_LINK_STREAM_FONT_HOOKS_LUA} end")
        fn(self._cb_lua_tbl)

    def _current_loads(self) -> int:
        if self.sim is None or self.sim.lua is None:
            return 1
        g = self.sim.lua.globals()
        db = g.WowCompanionLinkDB
        if db is not None and db.loads is not None:
            return int(db.loads)
        return 1

    def _current_owner(self) -> str:
        if self.sim is not None and self.sim.lua is not None:
            g = self.sim.lua.globals()
            db = g.WowCompanionLinkDB
            if db is not None and db.mailOwner:
                return str(db.mailOwner)
        if self.sim is not None and self.sim.world is not None:
            return self.sim.world.player_guid
        return "Player-5827-00000001"

    def _stream_descriptor(self) -> Dict[str, Any]:
        return {
            "v": 2,
            "build": self.build,
            "generation": self.stream_generation,
            "capacity": FSB2_CAPACITY,
            "next_slot": self.stream_next_slot,
            "next_seq": self.stream_next_seq,
        }

    def _seed_startup_mail(self) -> None:
        """Populate `WowCompanion_Mail` before PLAYER_ENTERING_WORLD for the first Mail read."""
        if self.sim is None or self.sim.lua is None:
            return
        # Predict the `loads` value after Link's ADDON_LOADED increments it (+1)
        prev_loads = 0
        sv = self.sim.sv_account.get("WowCompanion_Link", "")
        m = re.search(r'\["loads"\]\s*=\s*(\d+)|\bloads\s*=\s*(\d+)', sv)
        if m:
            prev_loads = int(m.group(1) or m.group(2))
        next_loads = prev_loads + 1
        if "mailOwner" not in sv and prev_loads == 0:
            owner = self._current_owner()
            self.sim.sv_account["WowCompanion_Link"] = (
                f'WowCompanionLinkDB = {{ ["mailOwner"] = "{owner}", ["loads"] = 1 }}\n'
            )
            next_loads = 2
        mail = {
            "owner": self._current_owner(),
            # The last UI session left its Mail on disk.
            "session": max(1, next_loads - 1),
            "set": 0,
            "bell": 0,
            "writes": [],
            "lines": [],
            "stream": self._stream_descriptor() if self.stream_next_slot > 1 else None,
        }
        self.sim.lua.globals().WowCompanion_Mail = _to_lua(self.sim.lua, mail)

    def _ensure_strip_hook(self) -> None:
        if self.sim is None or self.sim.lua is None:
            return
        g = self.sim.lua.globals()
        if g.WowCompanionStrip is not None and g._SIM_INSTALL_STRIP_HOOK is not None:
            g._SIM_INSTALL_STRIP_HOOK()

    def load_slot(self) -> None:
        """Run a virtual slot's Mail.lua when the addon loader reaches it."""
        mail = {
            "owner": self._current_owner(),
            "session": self._current_loads(),
            "set": 0,
            "bell": self.bell,
            "writes": self.writes,
        }
        if self.stream_ad:
            mail["stream"] = self._stream_descriptor()
        self.sim.lua.globals().WowCompanion_Mail = _to_lua(self.sim.lua, mail)

    # ---- Lua -> Python callbacks (sound bells, FSB2 font meter, strip capture) ----
    def _py_callbacks(self) -> Dict[str, Any]:
        def play_sound_file(path: str = "", channel: str = "Master") -> Tuple[bool, int]:
            self._next_sound_handle += 1
            h = self._next_sound_handle
            self._active_sounds[h] = path
            return True, h

        def stop_sound(handle: Any = None) -> None:
            if handle is not None:
                self._active_sounds.pop(int(handle), None)

        def is_sound_playing(handle: Any = None) -> bool:
            if handle is None:
                return False
            path = self._active_sounds.get(int(handle))
            if not path:
                return False
            low = path.replace("/", "\\").lower()
            # 1. Heartbeat bells (Status.lua)
            if low.endswith("\\pulse-a.wav"):
                return self.heartbeat_bell == "a"
            if low.endswith("\\pulse-b.wav"):
                return self.heartbeat_bell == "b"
            # 2. Mail bells (Link.lua): g<set>-<nnn>.wav
            m_mail = re.search(r"\\g(\d+)-(\d{3})\.wav$", low)
            if m_mail:
                bset = int(m_mail.group(1))
                bnum = int(m_mail.group(2))
                return bset == 0 and bnum <= self.bell
            # 3. Stream bells (Stream.lua): s-<nn>.wav
            m_stream = re.search(r"\\s-(\d{2})\.wav$", low)
            if m_stream:
                snum = int(m_stream.group(1))
                return bool(self.stream_seq_ready.get(snum, False))
            return False

        def stream_set_font(path: str, size: float, flags: str) -> bool:
            if abs(size - 64.0) > 0.1 or flags != "":
                return False
            low = path.replace("/", "\\").lower()
            if low.endswith("\\cal.ttf"):
                return True
            m = re.search(r"\\bank\\(\d{5})\.ttf$", low)
            if m:
                slot = int(m.group(1))
                return slot in self.stream_bank
            return False

        def stream_glyph_width(path: str, idx: int, scale: float) -> Optional[float]:
            low = path.replace("/", "\\").lower()
            if low.endswith("\\cal.ttf"):
                data = FSB2_RAMP
            else:
                m = re.search(r"\\bank\\(\d{5})\.ttf$", low)
                if not m:
                    return None
                data = self.stream_bank.get(int(m.group(1)))
                if data is None:
                    return None
            if idx == 0:
                v = 0
            elif idx == 1:
                v = 255
            elif idx == 2:
                v = 16
            else:
                byte_idx = idx - 3
                if not (0 <= byte_idx < len(data)):
                    return None
                v = data[byte_idx]
            return (64.0 + 4.0 * v) * float(scale) + 7.375

        def on_strip_drawn(lua_cells: Any) -> None:
            cells: Dict[int, Tuple[int, int, int]] = {}
            for idx, rgb in lua_cells.items():
                cells[int(idx)] = (int(rgb[1]), int(rgb[2]), int(rgb[3]))
            if 0 in cells:
                self.observe(decode_strip_cells(cells))
            start = 256 // 8
            if start in cells:
                self.strip_payloads.append(decode_strip_cells({k-start: v for k, v in cells.items() if k >= start}))

        return {
            "play_sound_file": play_sound_file,
            "stop_sound": stop_sound,
            "is_sound_playing": is_sound_playing,
            "stream_set_font": stream_set_font,
            "stream_glyph_width": stream_glyph_width,
            "on_strip_drawn": on_strip_drawn,
        }

    def observe(self, text: str) -> None:
        kind, owner, session, count = text.split(" ")
        assert kind == "read" and owner == self._current_owner() and int(session) == self._current_loads()
        if self.connected and self.bell == (0 if count == "?" else int(count)):
            self.send_mail([], pump=False, stream_ad=self.stream_ad)

    def sample(self) -> None:
        self._ensure_strip_hook()
        self.sim.lua.execute("if WowCompanionStrip and WowCompanionStrip:IsShown() then WowCompanionStrip:Show() end")

    # ---- High-level PC Companion Actions ----
    def connect(self, pump: bool = True) -> None:
        """Bring the simulated PC companion online and establish the real heartbeat (`COMPANION_HEARD(true)`)."""
        self.connected = True
        if self.sim is None or self.sim.lua is None:
            return
        self.sample()
        # Ensure Status.lua observes two distinct heartbeat bells ("a" then "b") so changedAt is set
        self.heartbeat_bell = "a"
        if pump:
            self.sim.tick(0.25, frames=6)  # 1.5 s -> check(1)/check(2) see "a"
            self.heartbeat_bell = "b"
            self.sim.tick(0.25, frames=6)  # 1.5 s -> check(1)/check(2) see "b"
            self.sim.tick(0.25, frames=5)  # decide() sees change -> COMPANION_HEARD(true)

    def disconnect(self) -> None:
        """Take the simulated PC companion offline (clears heartbeat bells)."""
        self.connected = False
        self.heartbeat_bell = None
        if self.sim is not None and self.sim.lua is not None:
            self.sim.tick(0.25, frames=6)
            self.sim.tick(0.25, frames=5)

    def pulse(self) -> None:
        """Swap heartbeat bell `a` <-> `b` so Status.lua stays fresh."""
        self.heartbeat_bell = "b" if self.heartbeat_bell == "a" else "a"

    def send_mail(
        self,
        messages: Sequence[Dict[str, Any]],
        pump: bool = True,
        stream_ad: bool = True,
    ) -> int:
        """Write a Mail batch, ring the real `g<set>-<nnn>.wav` bell, and pump Link.lua until delivered."""
        self.stream_ad = stream_ad
        self.bell += 1
        self.writes.append({"n": self.bell, "messages": list(messages)})
        if pump and self.sim is not None and self.sim.lua is not None:
            # Ensure Strip hook is installed if Strip has been drawn or before dev_load draws it
            self._install_strip_capture_on_send()
            # Poll takes up to 0.5 s when unheard or 0.1 s when heard, plus 0.02 s ASK delay
            self.sim.tick(0.05, frames=14)
            self._ensure_strip_hook()
        return self.bell

    def _install_strip_capture_on_send(self) -> None:
        """Ensure WowCompanionStrip's Show() is hooked right after Strip.lua lazily creates it."""
        if self.sim is None or self.sim.lua is None:
            return
        self.sim.lua.execute(r"""
            if WowCompanion_Strip and not WowCompanion_Strip._simWrapSend then
                WowCompanion_Strip._simWrapSend = true
                local origSend = WowCompanion_Strip.Send
                function WowCompanion_Strip.Send(text, seconds)
                    local n = origSend(text, seconds)
                    if WowCompanionStrip and not WowCompanionStrip._simStripHooked then
                        _SIM_INSTALL_STRIP_HOOK()
                        -- Capture the very first strip that just called Show() during build()
                        WowCompanionStrip:Show()
                    end
                    return n
                end
                local origCmd = WowCompanion_Strip.Command
                function WowCompanion_Strip.Command(words, done)
                    local key = origCmd(words, done)
                    if WowCompanionStrip and not WowCompanionStrip._simStripHooked then
                        _SIM_INSTALL_STRIP_HOOK()
                        WowCompanionStrip:Show()
                    end
                    return key
                end
            end
        """, name="@sim_strip_wrap.lua")

    def pop_strips(self) -> List[str]:
        """Return and clear all decoded `WowCompanionStrip` uplink payloads."""
        out = list(self.strip_payloads)
        self.strip_payloads.clear()
        return out

    def ensure_stream_armed(self) -> Dict[str, Any]:
        """Ensure `WC.Stream` is armed via a real Mail advertisement and calibrated via `Cal.ttf`."""
        self._install_strip_capture_on_send()
        self.stream_ad = True
        state = self.stream_state()
        if not state.get("armed"):
            # Deliver a real Mail write whose inbox.stream advertises (next_slot, next_seq)
            self.send_mail([{"kind": "status", "settings": {"speech": "none"}}], pump=True, stream_ad=True)
        # Pump ticks so Cal.ttf calibration finishes (if not calibrated yet)
        self.sim.tick(0.05, frames=6)
        return self.stream_state()

    def stream_state(self) -> Dict[str, Any]:
        if self.sim is None or self.sim.lua is None:
            return {}
        st = self.sim.lua.eval("WC and WC.Stream and WC.Stream.State and WC.Stream.State() or {}")
        return {str(k): st[k] for k in st}

    def stage_fsb2_records(self, record_list: Sequence[bytes], compress: bool = False) -> Tuple[int, int]:
        """Stage one or more FSB2 records into Bank/<slot>.ttf and ring the `s-<nn>.wav` bell."""
        start_slot = self.stream_next_slot
        seq = self.stream_next_seq
        end_slot = start_slot + len(record_list) - 1
        for i, rec in enumerate(record_list):
            slot = start_slot + i
            pkt = encode_fsb2_packet(
                [rec],
                generation=self.stream_generation,
                seq=seq,
                slot=slot,
                end_slot=end_slot,
                compress=compress,
            )
            self.stream_bank[slot] = pkt
        self.stream_next_slot = end_slot + 1
        self.stream_next_seq = seq + 1
        bell_idx = 1 + (seq - 1) % 16
        self.stream_seq_ready[bell_idx] = True
        return start_slot, seq

    def pump_stream(self, max_steps: int = 80, step_dt: float = 0.05) -> Dict[str, Any]:
        """Advance client time in realistic steps until Stream.lua finishes decoding staged batches."""
        self._install_strip_capture_on_send()
        for _ in range(max_steps):
            self.sim.tick(step_dt, frames=1)
            st = self.stream_state()
            if st.get("armed") and not st.get("decoding") and st.get("next_slot") == self.stream_next_slot:
                break
        # Clear completed bell signals that have been consumed
        st = self.stream_state()
        cur_seq = int(st.get("next_seq") or 1)
        for s_idx in list(self.stream_seq_ready.keys()):
            if cur_seq >= self.stream_next_seq:
                self.stream_seq_ready[s_idx] = False
        return st

    def stream_panel(
        self,
        slot: str,
        spec: Optional[Dict[str, Any]],
        revision: Optional[int] = None,
        page: Optional[int] = None,
        job: int = 0,
        writer: int = 0,
        clear: bool = False,
        compress: bool = False,
        pump: bool = True,
    ) -> int:
        """Stream a real FSB2 `kind = 2` panel revision, numbered as the panel file numbers it;
        a new page unless `page` names one."""
        if revision is None:
            revision = self._panel_revisions.get(slot, 0) + 1
        self._panel_revisions[slot] = revision
        page = revision if page is None else page
        self._panel_pages[slot] = page
        recs = encode_panel_records(slot=slot, spec=spec, revision=revision, page=page, job=job, writer=writer, clear=clear)
        if pump:
            self.ensure_stream_armed()
        self.stage_fsb2_records(recs, compress=compress)
        if pump:
            self.pump_stream()
        return revision

    def panel_page(self, slot: str) -> int:
        """The page of the slot's last streamed revision: pass it to grow that page."""
        return self._panel_pages[slot]

    def stream_activity(
        self,
        slot: str,
        lead: int,
        caption: str = "Working",
        detail: str = "",
        revision: int = 1,
        pump: bool = True,
    ) -> None:
        """Stream a real FSB2 `kind = 0` activity update."""
        rec = encode_activity_record(slot=slot, lead=lead, caption=caption, detail=detail, revision=revision)
        if pump:
            self.ensure_stream_armed()
        self.stage_fsb2_records([rec])
        if pump:
            self.pump_stream()

    def stream_chat(
        self,
        slot: str,
        text: str,
        lead: int,
        revision: int = 1,
        pump: bool = True,
    ) -> None:
        """Stream a real FSB2 `kind = 1` chat text chunk."""
        rec = encode_chat_record(slot=slot, text=text, lead=lead, revision=revision)
        if pump:
            self.ensure_stream_armed()
        self.stage_fsb2_records([rec])
        if pump:
            self.pump_stream()

    def ack_strip(self, key: str, pump: bool = True) -> None:
        """Send a real `kind = "read"` Mail receipt to retire a displayed `WowCompanionStrip` payload."""
        self.send_mail([{"kind": "read", "key": key}], pump=pump)

    def dev_load(
        self,
        changes: Sequence[Dict[str, str]],
        key: str = "devload-1",
        holder: Optional[str] = "sim-agent",
        preview: Optional[str] = "sim-edit-1",
        lease: Optional[int] = None,
    ) -> str:
        """Deliver a real `kind = "dev_load"` message via Mail bells and return the Strip reply."""
        self.pop_strips()
        previous = str(self.sim.lua.eval("WC.Link.PreviewOwner()"))
        now = int(self.sim.lua.eval("time()"))
        msg: Dict[str, Any] = {
            "kind": "dev_load",
            "key": key,
            "due": now + 60,
            "build": self.build,
            "previous": previous,
            "preview": preview or f"{previous}-next",
            "changes": list(changes),
        }
        if holder is not None:
            msg["holder"] = holder
        if lease is not None:
            msg["lease"] = lease
        self.send_mail([msg], pump=True)
        replies = self.pop_strips()
        reply = replies[-1] if replies else ""
        if reply:
            self.ack_strip(key, pump=True)
        return reply

    def dev_restore(
        self,
        key: str = "devrestore-1",
        holder: Optional[str] = "sim-agent",
        owner: Optional[str] = None,
    ) -> str:
        """Restore a `dev_load` edit (holder restore or leased preview release) via real Mail + Strip."""
        self.pop_strips()
        previous = str(self.sim.lua.eval("WC.Link.PreviewOwner()"))
        now = int(self.sim.lua.eval("time()"))
        msg: Dict[str, Any] = {
            "kind": "dev_load",
            "key": key,
            "due": now + 60,
            "build": self.build,
            "previous": previous,
        }
        if owner is not None:
            msg["owner"] = owner
            msg["release"] = True
        else:
            msg["holder"] = holder
            msg["restore"] = True
        self.send_mail([msg], pump=True)
        replies = self.pop_strips()
        reply = replies[-1] if replies else ""
        if reply:
            self.ack_strip(key, pump=True)
        return reply
