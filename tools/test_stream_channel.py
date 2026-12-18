"""Offline FSB2 oracle. Rust supplies a private directory for its cross-language cases."""
import io
import json
import re
import random
import struct
import unittest
import sys
import zlib
from pathlib import Path

from lupa import lua51
from PIL import ImageFont

ROOT = Path(__file__).resolve().parents[1]
LINK = ROOT / "addon/WowCompanion_Link"
SCALES = (.53, .60, .64, .71, .75, .85, .90, 1, 1.10, 1.15, 1.25, 1.33)
HEADER = struct.Struct(">4sBIHHHHH")
PART = struct.Struct(">IIHHH")
KEYS = json.loads("[" + re.search(r"local keys = \{(.*)\}", (LINK/"Catalog.lua").read_text()).group(1) + "]")
RAMP = bytes(range(256)) + bytes.fromhex("29058c73")
STARTUP = (LINK.parent / "WowCompanion/Startup.lua").read_bytes().split(b"-- kept >>>")[1].split(b"\n", 1)[1].split(b"-- <<< kept")[0]


def crc(data):
    return struct.pack(">I", zlib.crc32(data))


def value(v):
    if isinstance(v, bool):
        return bytes([v])
    if isinstance(v, int):
        size = max(1, (v.bit_length()+7)//8)
        return bytes([6, size]) + v.to_bytes(size, "big")
    if isinstance(v, bytes):
        return struct.pack(">BH", 2, len(v)) + v
    if isinstance(v, list):
        return struct.pack(">BH", 4, len(v)) + b"".join(map(value, v))
    return struct.pack(">BH", 5, len(v)) + b"".join(
        bytes([KEYS.index(k)+1]) + value(item) for k, item in v.items())


def part(edit, base=0, at=0, total=None, msg=1024):
    return PART.pack(msg, base, at, len(edit) if total is None else total, len(edit)) + edit


def literal(msg, pos=1024):
    data = value(msg)
    return part(struct.pack(">BH", 0, len(data)) + data, msg=pos)


def record(conv=0, detail=b"", lead=42, caption=b"Hi", thought=b"", steps=None,
           active=0, helpers=0, total=None, event=0, **changes):
    slot = [b"", b"l1", b"l2", b"r1", b"r2", b"quick"][conv] if conv < 6 else f"c{conv-5}".encode()
    steps = steps or []
    msg = dict(kind=b"activity", slot=slot, lead=lead, attempt=1, round=0, revision=1,
               phase=2 if event else 4, tool=int(bool(event)), event=event,
               active=active, helpers=helpers, total=len(steps) if total is None else total,
               detail=detail, caption=caption, thought=thought, steps=steps)
    msg.update(changes)
    return literal(msg)


def chat(data):
    return literal(dict(kind=b"draft", slot=b"", lead=42, attempt=1, round=0,
                        revision=1, text=data, omitted=False))


def packet(slot=1, seq=1, end=None, raw=None, compress=False):
    end = end or slot
    if raw is None:
        raw = record()
    if slot > 1:
        raw = struct.pack(">I", slot*1024) + raw[4:]
    body = zlib.compress(raw) if compress else raw
    head = HEADER.pack(b"FSB2", 2*(end > slot)+compress, 1, seq, slot, end, len(raw), len(body))
    return head + body + crc(head + body)


# Exact Lua 5.1, signed bit results and only the widget methods used by the
# receiver. Touching UIParent, a foreign font or an unknown method fails.
MOCK = rb"""
local function noop() end
function reset()
  t, cpu, cost, prior, busy = 0, 0, 0, 0, false
  combat, stale, focus, volume, sound, bg = false, false, true, "1", "1", "1"
  listeners, files, binds, active, sounds, views, timers, attempts = {}, {}, {}, {}, {}, {}, {}, {}
  frames, owned, clears, scale, writes, serial = {}, nil, 0, 1, 0, 0
  WowCompanionLinkDB, WowCompanion_Build = {}, "build"
  WC.kept = {}
  WC.Link = { Unheard=function() return stale end }
  WC.Conversations = {list={"","l1","l2","r1","r2","quick"}, Wire=function() return "main" end}
  WC.Perf = {Call=function(_, fn, ...) return pcall(fn, ...) end, Used=function() return prior,0 end}
  WC.Module = function() return { On=function(_, key, fn) listeners[key]=fn end } end
  WC.Send = function(key, v)
    if key == "STREAM_PAUSED" then clears=clears+1 end
    if listeners[key] then listeners[key](v) end
  end
  WC.Link.Dispatch = function(msg, carrier, label, check, size)
    assert(carrier=="Stream" and WC.Wire.Check(msg, carrier, check, size))
    return function()
      views[#views+1]=msg
      if preview then preview(msg) end
      return msg
    end
  end
  WC.AfterCombat, WC.Saved, WC.Held = noop, noop, InCombatLockdown
  WC.Problem, WC.Say = error, error
  SlashCmdList = {}
  files.Cal = ramp
  mask, lastPlay, maxUsed, seenBind = false, -1, 0, false
end
function GetBuildInfo() return "1.60.1", "71427", "", 16001 end
function GetTimePreciseSec() return t end
GetTime, time = GetTimePreciseSec, GetTimePreciseSec
function debugprofilestop() cpu=cpu+cost return cpu end
function InCombatLockdown() return combat end
function IsWindowFocused() return focus end
C_CVar = {GetCVar=function(k)
  return ({Sound_MasterVolume=volume, Sound_EnableAllSound=sound, Sound_EnableSoundWhenGameIsInBG=bg})[k]
end}
UIParent = setmetatable({GetEffectiveScale=function() return scale end},{__newindex=error})
local meter = {
  SetPoint=function(m,_,p) assert(not combat and p==m.parent) end,
  SetWordWrap=function(_,v) assert(v==false) end,
  SetNonSpaceWrap=function(_,v) assert(v==false) end, SetAlpha=function(_,a) assert(a==0) end,
  GetFont=function(m) return m.font:GetFont() end,
  SetFontObject=function(m,f) assert(f==owned) m.font=f end,
  SetText=function(m,v) m.text=v end,
  GetStringWidth=function(m)
    if widthCost then
      assert(cpu < limit, "started a width past deadline")
      cpu = cpu + widthCost
    end
    local a,b,c=m.text:byte(1,3)
    assert(a==238 and m.text:sub(4)==string.char(238,128,130))
    local i=(b-128)*64+c-128
    if widths then return widths[i+1] end
    local v=({[0]=0,[1]=255,[2]=16})[i] or assert(m.font.data:byte(i-2),"past end")
    return (64+4*v)*scale+7.375
  end
}
function CreateFrame(kind,name,parent,template)
  assert(not combat and kind=="Frame" and name==nil and not template and parent==nil)
  local f = {events={},
    RegisterEvent=function(self,k) self.events[k]=true end,
    UnregisterEvent=function(self,k) self.events[k]=nil end,
    UnregisterAllEvents=function(self) self.events={} end,
    SetParent=function(self,p) assert(not combat and p==UIParent) self.parent=p end,
    SetSize=function(self,x,y) assert(not combat and x>0 and y>0) self.sized=true end,
    SetPoint=function(self,_,p) assert(not combat and p==UIParent) self.anchored=true end,
    SetScript=function(self,k,v) self[k]=v end,
    CreateFontString=function(self)
      assert(not combat and self.parent==UIParent and self.sized and self.anchored)
      meter.parent=self
      return meter
    end}
  frames[#frames+1]=f
  return f
end
function fight(on)
  combat=on
  local event=on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED"
  for _,f in ipairs(frames) do
    if f.events[event] then f:OnEvent(event) end
  end
end
function CreateFont(name)
  assert(not combat and not owned and name=="WowCompanionStreamMeterFont")
  owned = {
    SetFont=function(self,path,size,flags)
      assert(self==owned and size==64 and flags=="")
      local key=path:match("([^\\]+)%.ttf$")
      if key~="test" then
        assert(not seenBind)
        seenBind=true
        if key~="Cal" then
          key=tonumber(key)
          assert(WowCompanionLinkDB.stream.spent>=key and not attempts[key])
          attempts[key]=true
          binds[#binds+1]=key
        end
      end
      if failFont then return false end
      self.data, self.path=assert(files[key],"unexpected font"),path
      return nil
    end,
    GetFont=function(self) return self.path,64 end
  }
  return owned
end
function PlaySoundFile(path,channel)
  assert(channel=="Master")
  if not path:find("s%-%d%d%.wav$") then return true,-1 end
  assert(next(active)==nil and t-lastPlay>=0.399999)
  lastPlay=t
  serial=serial+1
  sounds[serial]=tonumber(path:match("s%-(%d+)%.wav$"))
  if missing then return false,nil end
  active[serial]=t
  return true,serial
end
function StopSound(h)
  if h==-1 then return end
  assert(active[h],"double stop")
  active[h]=nil
end
C_Sound = {IsPlaying=function(h)
  if h==-1 then return true end
  assert(t-active[h]>=0.149999)
  if failSound then error("sound failure") end
  return mask
end}
C_Timer = {After=function(delay,call)
  assert(delay==0.15)
  timers[#timers+1]=call
end}
function tick()
  cpu, seenBind = 0, false
  WC.Stream.Tick(0.016,busy,math.min(5,8-prior))
  maxUsed=math.max(maxUsed,cpu)
  assert(cpu<=5+cost*2+0.0001,"over budget")
end
function start(k,q)
  writes=writes+1
  return WC.Stream.Join(ad(k,q),writes)
end
function ad(k,q)
  return {v=WC.Wire.Version,capacity=8192,generation=1,build="build",next_slot=k,next_seq=q}
end
function play(v,delay)
  t=t+0.251
  tick()
  assert(#timers==1,WC.Stream.State().reason or "no timer")
  t=t+(delay or 0.151)
  mask=v
  table.remove(timers,1)()
  assert(next(active)==nil)
end
function calibrated()
  tick()
  for i=1,200 do
    if not WC.Stream.State().decoding then break end
    tick()
  end
  assert(WC.Stream.State().calibrated==scale,WC.Stream.State().reason)
end
function drain(n)
  for i=1,500 do
    local s=WC.Stream.State()
    if not s.armed or s.next_seq~=n then return end
    tick()
  end
  error("drain stalled")
end
function run(task,slice)
  for i=1,20000 do
    cpu=0
    local status,v=WC.Inflate.Step(task,slice)
    if status~="pending" then return status,v,i end
  end
  error("no progress")
end
function decode(data,slice)
  files.test=data
  local e={slot=1,generation=1,seq=1,capacity=8192,path="test.ttf"}
  local status, batch, slices = run(WC.StreamDecode.Start(e,meter,owned),slice)
  if status=="done" then
    for i,send in ipairs(batch) do if send then batch[i]=send() end end
  end
  return status,batch,slices
end
function inflate(data,limit,slice)
  return run(WC.Inflate.Start(data,limit),slice)
end
reset()
"""


def runtime():
    lua = lua51.LuaRuntime(encoding=None, unpack_returned_tuples=True)
    g = lua.globals()
    g.ramp = RAMP
    g.bxor = lambda a, b: ((int(a) ^ int(b)) + 2**31) % 2**32 - 2**31
    lua.execute(b"bit={bxor=bxor,bnot=function(a) return bxor(a,-1) end,rshift=function(a,n) return math.floor(a%2^32/2^n) end}; WC={}")
    lua.execute(STARTUP)
    lua.execute(MOCK)
    for name in ("Catalog", "Wire", "Inflate", "StreamDecode", "Stream"):
        lua.execute((LINK / (name + ".lua")).read_bytes())
    return lua


class RustChannel(unittest.TestCase):
    def test_panel_gap_clear_and_resync(self):
        lua = runtime()
        g = lua.globals()
        g.files[1] = packet(raw=part(b"\1\0\1", base=1))
        g.files[2] = (self.fixtures / "close.bin").read_bytes()
        lua.execute(b"""
            requests=0
            WC.Strip={Post=function(cmd) assert(cmd.kind=="stream") requests=requests+1 end}
            assert(start(1,1)) calibrated() play(true) play(true) drain(1)
            assert(requests==1 and #views==0 and writes==1)
            play(true) play(true) drain(2)
            assert(writes==1 and #views==1 and views[1].kind=="panel" and views[1].body==nil)
            assert(views[1].rev==42 and views[1].page==40 and views[1].job==1 and views[1].writer==3)
            assert(start(4,4) and requests==2)
        """)

    def test_fonts(self):
        lua = runtime()
        g = lua.globals()
        blank = (ROOT / "src/stream/blank.ttf").read_bytes()
        for key in ["Cal", "0", "37", "1043", "Batch"]:
            data = (self.fixtures / (key + ".ttf")).read_bytes()
            self.assertEqual(len(data), 9996)
            self.assertEqual(sum(struct.unpack(">2499I", data)) & 0xffffffff, 0xb1b0afba)
            table = {name: (start, n) for name, _, start, n in
                     struct.iter_unpack(">4sIII", data[12:12+16*struct.unpack_from(">H", data, 4)[0]])}
            cmap, length = table[b"cmap"]
            self.assertEqual(length, 2144)
            self.assertEqual(struct.unpack_from(">5I", data, cmap), (2, 3, 20, 0x30001, 20))
            gids = struct.unpack_from(">1046H", data, cmap+52)
            changed = bytearray(data)
            head = table[b"head"][0]
            changed[head+8:head+12] = bytes(4)
            checksum = sum(struct.unpack(">2499I", changed))
            self.assertEqual((0xb1b0afba-checksum) & 0xffffffff, struct.unpack_from(">I", data, head+8)[0])
            directory = data.index(b"cmap", 12, 172)
            for start, stop in [(directory+4, directory+8), (head+8, head+12), (cmap+58, cmap+2144)]:
                changed[start:stop] = blank[start:stop]
            self.assertEqual(changed, blank)
            actual = bytes(v-1 for v in gids)
            self.assertEqual(actual[:3], b"\0\xff\x10")
            if key == "Batch":
                frame = actual[3:]
                _, flags, gen, seq, k, end, plain, n = HEADER.unpack_from(frame)
                self.assertEqual((flags, gen, seq, k, end), (1, 1, 1, 1, 1))
                self.assertEqual(crc(frame[:19+n]), frame[19+n:23+n])
                raw = zlib.decompress(frame[19:19+n])
                expected = b""
                for i in range(6):
                    expected += struct.pack(">I", 1024+len(expected)) + record(i)[4:]
                self.assertEqual(raw, expected)
                self.assertEqual(len(raw), plain)
            else:
                want = RAMP if key == "Cal" else bytes(i % 256 for i in range(int(key)))
                self.assertEqual(actual[3:], want.ljust(1043, b"\0"))
            for scale in SCALES:
                f = ImageFont.truetype(io.BytesIO(data), round(64*scale), layout_engine=ImageFont.Layout.BASIC)
                widths = [f.getlength(chr(0xe000+i)+"\ue002") for i in range(1046)]
                self.assertEqual(bytes(round((w-widths[0])*255/(widths[1]-widths[0])) for w in widths), actual)
                if key == "Batch":
                    g.widths = lua.table_from(widths)
                    status, views, _ = g.decode(frame, 5)
                    self.assertEqual((status, len(views)), (b"done", 6))
        print("FreeType: 5 Rust fonts x 1,046 cells x 12 scales, 6-record compressed batch decoded")

    def rust_frames(self, name):
        lua = runtime()
        g = lua.globals()
        frames = (self.fixtures / name).read_bytes()
        index = 0
        while frames:
            index += 1
            n = HEADER.unpack_from(frames)[-1]+23
            g.files[index], frames = frames[:n], frames[n:]
        g.cost = .02
        lua.execute((LINK.parent / "WowCompanion_Agent/JobsModel.lua").read_bytes())
        return lua

    def test_rust_panels_grow_resync_and_clear(self):
        lua = self.rust_frames("panels.bin")
        lua.execute(b"""
            -- Panels stream independently of any running job, with
            -- their page, the job whose page it is and the job that wrote the revision
            -- (src/stream/mod.rs `panel`: 1, 7, 7)
            assert(start(1,1)) calibrated()
            local updates, lastRev = {}, 0
            for seq=1,5 do
                play(true) play(true) drain(seq)
                local v = views[seq]
                assert(#views==seq and v.kind=="panel" and v.slot=="")
                assert(v.page==1 and v.job==7 and v.writer==7, "page "..tostring(v.page)..", job "..tostring(v.job)..", writer "..tostring(v.writer))
                if v.rev > lastRev then
                    lastRev = v.rev
                    updates[#updates+1] = v.body and #v.body.sections or 0
                end
                if seq<=3 then
                    assert(updates[seq]==seq and #v.body.sections[1].entries[1].label==500)
                end
            end
            -- seq 4 was a duplicate snapshot (same revision), seq 5 cleared.
            assert(#updates==4 and updates[4]==0 and clears==0)
        """)

    def test_pending_chat_truncated_to_its_exact_prefix(self):
        for name, unit in [("ascii", b"ab"), ("utf8", "界".encode())]:
            lua = self.rust_frames(f"prefix-{name}.bin")
            lua.globals().expected = unit * (4950 // len(unit))
            lua.execute(b"""
                assert(start(1,1)) calibrated()
                play(true) play(true) drain(1)
                play(true) play(true) drain(2)
                assert(#views==3 and views[2].kind=="draft" and #views[2].text==6000)
                assert(views[3].kind=="draft" and views[3].text==expected and WC.Stream.State().armed)
            """)

    def test_rust_drafts(self):
        lua = self.rust_frames("drafts.bin")
        g = lua.globals()
        self.assertIn(len(g.files), range(1, 7))
        g.expected = "Growing 🚀\n".encode()*180
        lua.execute(b"""
            assert(start(1,1)) calibrated() play(true) play(true) drain(1)
            local panel
            local model = WC.JobsModel.new({store={},lines={},now=GetTime,wall=time,heard=function() return true end,command=function() end})
            model:Mail({{kind="job",job=42,state="running",slot="",lead=42,attempt=1}})
            for _,v in ipairs(views) do
                if v.kind == "panel" then
                    panel = v.body
                else
                    assert(model:Preview(v))
                end
            end
            assert(model.views[""].caption=="Hi" and model:Job(42).reply.text==expected)
            assert(panel.title=="Live" and panel.sections[1].rows[1].n==42 and #panel.sections[2].entries[1].label==1500)
            assert(not model.store.jobs[42].reply and not model.store.jobs[42].details)
            -- from a cancel's press on, the job's stream shows nothing more: a newer
            -- view is shown before the press and refused after it
            local last
            for _,v in ipairs(views) do if v.kind == "activity" then last = v end end
            local function newer(by)
                local v = {}
                for k, x in pairs(last) do v[k] = x end
                v.revision = last.revision + by
                return v
            end
            assert(model:Preview(newer(1)))
            model:CancelJob(42)
            assert(not model:Preview(newer(2)))
            -- Failing the job clears its chat reply, never the slot's live panel.
            model:Mail({{kind="job",slot="",job=42,state="failed"}})
            assert(panel.title=="Live" and not model:Job(42).reply and not model.store.jobs[42].reply)
        """)

    def test_activity(self):
        g = runtime().globals()
        frame = (self.fixtures / "activity.bin").read_bytes()
        self.assertEqual(HEADER.unpack_from(frame)[-2:], (len(frame)-23,)*2)
        status, views, _ = g.decode(frame, 5)
        self.assertEqual(status, b"done")
        v = views[1]
        self.assertEqual((v.total, v.active, v.helpers, len(v.steps)), (65535, 1, 1, 8))
        self.assertEqual((v.detail, v.caption, v.thought), (b"x"*160, b"c"*112, "🚀".encode()*35))
        h = v.steps[1]
        self.assertEqual((h.tool, h.status, h.secs, h.helper.id, h.label, h.helper.child),
                         (6, 1, 65535, 42, b"Researcher", "é".encode()*32))
        for i in range(2, 9):
            s = v.steps[i]
            self.assertEqual((s.tool, s.status, s.secs, s.label),
                             (1, 3 if i == 2 else 2, 65535, "é".encode()*32))


class Channel(unittest.TestCase):
    def test_join_at_next_cursor_preserves_admitted_batch(self):
        lua = runtime()
        g = lua.globals()
        g.files[1] = packet(end=2)
        g.files[2] = packet(2, 1, raw=record(1))
        lua.execute(b"""
            WC.Strip={Post=function() error("unexpected resync") end}
            assert(start(1,1)) calibrated() play(true) play(true)
            for i=1,500 do
                tick()
                if WC.Stream.State().slot==2 then break end
            end
            assert(WC.Stream.State().slot==2 and #views==1)
            assert(start(3,2) and start(3,2))
            drain(1)
            assert(#views==2 and WC.Stream.State().next_seq==2 and WC.Stream.State().next_slot==3)
        """)

    def test_reject_malformed_parts(self):
        g = runtime().globals()
        for raw in [part(b""), part(b"x", total=0), part(b"x", msg=0),
                    part(b"x", base=1024), part(b"\1\0\1"), part(b"\3\0\1x"),
                    part(b"\0\0\0"), part(b"\2\xff\xffx\2\0\1x"),
                    part(b"\0\0\3\5\0\0"), part(b"\0\0\2x"),
                    literal(dict(kind=b"notice", text=b"not a preview")),
                    literal(dict(kind=b"act", slot=b"", of=1, steps=[]))]:
            self.assertEqual(g.decode(packet(raw=raw), 5)[0], b"reject")

    def test_inflate(self):
        lua = runtime()
        g = lua.globals()
        rng = random.Random(71346)
        kinds = set()
        for i in range(128):
            raw = bytes(rng.randrange(4+i % 32) for _ in range(1+8*i))
            wire = zlib.compress(raw, i % 10)
            kinds.add(wire[2] >> 1 & 3)
            g.cost = 0
            self.assertEqual(g.inflate(wire, len(raw), 5)[:2], (b"done", raw))
            g.cost = 0.125
            self.assertEqual(g.inflate(wire, len(raw), 1)[:2], (b"done", raw))
            for bad in (wire[:-1], wire[:-1]+bytes([wire[-1] ^ 1])):
                self.assertEqual(g.inflate(bad, len(raw), 1)[0], b"reject")
        self.assertEqual(kinds, {0, 1, 2})
        for bad, n in [(zlib.compress(bytes(1025)), 1025), (wire+wire, len(raw)), (wire+b"!", len(raw)),
                       (zlib.compress(bytes(100000)), 1024), (wire, len(raw)-1), (b"\x78\x9c\x03\x02\0"+bytes(4), 3),
                       (b"\x78\x20"+wire[2:], len(raw)), (b"\x88\x1c"+wire[2:], len(raw))]:
            self.assertEqual(g.inflate(bad, n, 1)[0], b"reject")
        print("Inflate: 128 sliced and unsliced, 257 hostile plus 7 boundary cases")

    def test_records(self):
        lua = runtime()
        g = lua.globals()
        g.cost = .1
        text = "🐉 |Hitem:1|h".encode()
        good = packet(raw=record(lead=2**53-1, detail=text))
        status, views, slices = g.decode(good, 1)
        self.assertEqual((status, views[1].lead, views[1].detail), (b"done", 2**53-1, text))
        self.assertGreater(slices, 1)
        for i in range(6, 255):
            status, views, _ = g.decode(packet(raw=record(i)), 1)
            self.assertEqual((status, views[1].slot), (b"done", f"c{i-5}".encode()))
        self.assertEqual(g.decode(packet(end=8), 1)[0], b"done")
        for off, val in enumerate([b"FSB1", 4, 2, 2, 2, 8193, 1025, 1021]):
            fields = list(HEADER.unpack_from(good))
            fields[off] = val
            data = HEADER.pack(*fields) + good[19:-4]
            self.assertEqual(g.decode(data+crc(data), 1)[0], b"reject")
        for change in [dict(kind=b"unknown"), dict(slot=b"say"), dict(lead=2**53), dict(attempt=0),
                       dict(revision=0), dict(phase=9), dict(tool=8), dict(event=4), dict(helpers=1)]:
            self.assertEqual(g.decode(packet(raw=record(**change)), 1)[0], b"reject")
        for bad in [b"\0", b"\x7f", b"\t", b"\xc0\x80", b"\xc2\x80", b"\xed\xa0\x80", b"\xf4\x90\x80\x80",
                    b"\xff", b"\xe0\x80\x80", b"\xf0\x80\x80\x80", b"\xf0\x90", b"\xc3a"]:
            self.assertEqual(g.decode(packet(raw=chat(bad)), 1)[0], b"reject")
        for raw in [b"\0", b"\x61"+record(), record(lead=0), record()[:-1], record()+b"!",
                    record()*2, record(detail=b"x"*161),
                    record(caption=b"x"*113), record(detail=b"\n")]:
            self.assertEqual(g.decode(packet(raw=raw), 1)[0], b"reject")
        for n in [1020, 1024]:
            raw = chat(b"a"*(n-len(chat(b""))))
            self.assertEqual(len(raw), n)
            self.assertEqual(g.decode(packet(raw=raw, compress=n > 1020), 1)[0], b"done")
        print("FSB2: header, record, UTF-8, pipe, CRC, length and 53-bit boundaries")

    def test_activity_steps(self):
        g = runtime().globals()

        def step(tool=1, status=2, label=b"x"):
            return dict(tool=tool, status=status, secs=123, label=label)

        bad = [step(0), step(8), step(status=0), step(status=1), step(status=4), dict(tool=1), step(tool=6), dict(step(), helper=dict(id=1, child=b""))]
        bad += [step(label=s) for s in (b"", b"x"*65, b"\n", b"\xff", b"\0")]
        running = step(status=1)
        for event in (1, 2, 3):
            data = record(detail=b"x", steps=[step(status=event)], active=int(event == 1), event=event)
            status, views, _ = g.decode(packet(raw=data), 5)
            self.assertEqual((status, views[1].event, views[1].steps[1].status), (b"done", event, event))
        for data in [record(steps=[s]) for s in bad] + [
                record(detail=b"x", event=1), record(detail=b"x", event=2, active=1, steps=[running]),
                record(thought=b"x"*141), record(thought=b"\xed\xa0\x80"), record(thought=b"\n"),
                record(steps=[step()]*9), record(steps=[step()], total=2),
                record(steps=[running], active=1, helpers=1), record(steps=[step(), running], active=1),
                record(steps=[running]*8, active=257, total=257)]:
            self.assertEqual(g.decode(packet(raw=data), 5)[0], b"reject", data)

    def test_schedules(self):
        rng = random.Random(1600171346)
        lua = runtime()
        g = lua.globals()
        receiver = (LINK / "Stream.lua").read_bytes()
        for i in range(500):
            g.reset()
            lua.execute(receiver)
            q, size = rng.randrange(1, 1025), rng.randrange(1, 7)
            k = rng.randint(q, 1+(q-1)*6)
            end = k+size-1
            g.k, g.q, g.last = k, q, end
            g.cost, g.scale = rng.choice([0, .01, .05, .1]), rng.choice(SCALES)
            for slot in range(k, end+1):
                g.files[slot] = packet(slot, q, end, record(slot-k, b"abc"*50), True)
            lua.execute(b"""
                assert(start(k,q))
                busy=true tick() busy=false
                prior=4 tick() prior=0
                assert(not owned.path)
                calibrated()
                play(false) play(true) play(false) play(true)
                assert(#binds==0 and WC.Stream.State().streak==1 and sounds[1]==1+(q-1)%16)
            """)
            case = i % 10
            if case == 0:
                g.files[k] = bytes(4)
                lua.execute(b"""
                    play(true) drain(q)
                    assert(WC.Stream.State().reason=="blank" and #binds==1 and clears==1)
                    assert(not start(k,q))
                    tick()
                    assert(#binds==1 and #views==0 and start(last+1,q+1))
                """)
                g.files[end+1] = packet(end+1, q+1)
                lua.execute(b"play(true) play(true) drain(q+1) assert(#views==1 and #binds==2)")
            elif case in [1, 2, 3]:
                failed = k if case != 3 else rng.randint(k, end)
                body = g.files[failed]
                g.files[failed] = b"FSB1"+body[4:] if case == 2 else body[:-1]+bytes([body[-1] ^ 1])
                lua.execute(b"play(true) drain(q) assert(not WC.Stream.State().armed)")
                self.assertEqual((len(g.binds), len(g.views)), (failed-k+1, failed-k))
            elif case == 4:
                lua.execute(b"""
                    t=t+.26 tick()
                    assert(start(last+1,q+1))
                    t=t+.16 mask=true table.remove(timers,1)()
                    assert(next(active)==nil and WC.Stream.State().streak==0 and #binds==0)
                """)
            elif case == 5:
                mode = rng.choice([b"stale=true", b"volume='0'", b"sound='0'",
                                   b"bg='0' focus=false",
                                   b"frames[1]:OnEvent('LOADING_SCREEN_ENABLED')", b"failSound=true"])
                lua.execute(b"t=t+.26 tick() "+mode+b"""
                    t=t+.16 mask=true table.remove(timers,1)()
                    tick()
                    assert(not WC.Stream.State().armed and next(active)==nil and #binds==0 and clears==1)
                    failSound=nil
                """)
            elif case == 6:
                lua.execute(b"play(true,.51) assert(not WC.Stream.State().armed and #binds==0)")
            elif case == 7:
                lua.execute(b"""
                    play(true) tick()
                    scale=scale+0.1 tick()
                    assert(#binds==1 and not WC.Stream.State().armed and not start(k,q))
                    assert(start(last+1,q+1))
                    calibrated()
                """)
            else:
                lua.execute(b"""
                    play(true) tick()
                    assert(WC.Stream.State().decoding)
                    fight(true) drain(q)
                    assert(#views==last-k+1 and #binds==#views and WC.Stream.State().next_slot==last+1)
                    fight(false)
                    assert(WC.Stream.State().armed and clears==0 and next(active)==nil)
                """)
        print("500 adversarial schedules, seed 1600171346")

    def test_fail_closed(self):
        lua = runtime()
        g = lua.globals()
        g.files[1] = packet()
        lua.execute(b"""
            files.Cal=string.rep("a",260)
            assert(start(1,1))
            tick() tick()
            assert(not WC.Stream.State().armed and #binds==0 and serial==0)
            files.Cal=ramp
            assert(start(1,1)) calibrated()
            play(true)
            missing=true t=t+.26 tick() missing=false
            assert(WC.Stream.State().streak==0 and #timers==0)
            t=t+.16 play(true) play(true)
            failFont=true tick() failFont=nil
            assert(WC.Stream.State().spent==1 and not start(1,1) and #views==0)
            assert(start(2,2))
            assert(not WC.Stream.Join(nil,6) and not WC.Stream.State().armed)
            assert(not WC.Stream.Join(ad(2,2),6))
            local wrong=ad(2,2)
            wrong.generation=2
            assert(not WC.Stream.Join(wrong,7))
            wrong.generation=1 wrong.build=""
            assert(not WC.Stream.Join(wrong,8))
            assert(WC.Stream.Join(ad(12,3),9))
            bg="0" IsWindowFocused=nil
            assert(not WC.Stream.Join(ad(2,2),10))
        """)

    def test_install_then_reload_keeps_the_process_cursor(self):
        old = runtime()
        old.globals().files[1] = packet()
        old.globals().files[2] = packet(2, 2, raw=chat(b"before reload"))
        old.execute(b"""
            assert(start(1,1)) calibrated()
            play(true) play(true) drain(1)
            assert(#views==1 and WowCompanionLinkDB.stream.spent==1)
            local newer=ad(2,2)
            newer.build="update"
            assert(WC.Stream.Join(newer,2))
            play(true) play(true) drain(2)
            assert(#views==2 and views[2].text=="before reload" and clears==0)
        """)
        # A new Lua session has only the saved spent floor, not the old watch.
        new = runtime()
        new.globals().floor = old.globals().WowCompanionLinkDB.stream.spent
        new.globals().files[3] = packet(3, 3, raw=chat(b"new draft"))
        new.execute(b"""
            WowCompanion_Build="update"
            WowCompanionLinkDB.stream={generation=1,spent=floor}
            local wrong=ad(3,3)
            wrong.build="update" wrong.v=2
            assert(not WC.Stream.Join(wrong,1) and WC.Stream.State().reason=="unavailable")
            local spent=ad(2,2)
            spent.build="update"
            assert(not WC.Stream.Join(spent,2) and WC.Stream.State().reason=="spent")
            local fresh=ad(3,3)
            fresh.build="update"
            assert(WC.Stream.Join(fresh,3)) calibrated()
            play(true) play(true) drain(3)
            assert(#binds==1 and #views==1 and views[1].text=="new draft")
            assert(WowCompanionLinkDB.stream.spent==3 and WC.Stream.State().next_slot==4)
            local incompatible=ad(4,4)
            incompatible.v=2
            assert(not WC.Stream.Join(incompatible,4))
            WC.Send("COMPANION_HEARD",true)
            assert(not WC.Stream.State().armed and WC.Stream.State().reason=="unavailable")
        """)

    def test_wrap_exhaustion_and_floors(self):
        lua = runtime()
        g = lua.globals()
        for i in range(1, 19):
            g.files[i] = packet(i, i)
        lua.execute(b"""
            assert(start(1,1)) calibrated()
            for q=1,18 do
                play(true) play(true) drain(q)
                assert(sounds[2*q-1]==1+(q-1)%16 and sounds[2*q]==sounds[2*q-1])
                assert(#views==q)
            end
            assert(not start(21,19) and not start(18,18))
        """)
        g.files[8192] = packet(8192, 8192)
        lua.execute(b"assert(start(8192,8192)) play(true) play(true) drain(8192) assert(not WC.Stream.State().armed and #binds==19)")
        g.reset()
        lua.execute((LINK/"Stream.lua").read_bytes())
        lua.execute(b"WowCompanionLinkDB.stream={generation=1,spent=1} assert(not start(1,1) and start(2,2))")
        print("16-bell wrap, exhaustion and saved slot exclusion")

    def test_frame_budget(self):
        lua = runtime()
        lua.execute(b"Enum={}")
        lua.execute((LINK.parent / "WowCompanion/Perf.lua").read_bytes())
        lua.globals().files[1] = packet()
        lua.execute(b"""
            WC.Perf.Call("outer",function()
                cpu=cpu+1
                WC.Perf.Call("inner",function() cpu=cpu+2 end)
                cpu=cpu+1
            end)
            assert(WC.Perf.Used()==4)
            assert(start(1,1))
            WC.Stream.Tick(.016,false,8)
            assert(not owned.path)
            t=t+1
            assert(WC.Perf.Used()==0)
            fight(true)
            calibrated()
            play(true) play(true)
            tick()
            assert(WC.Stream.State().decoding)
            widthCost=.25
            for i=1,20 do
                t=t+.016 cpu=0
                WC.Perf.Call("Link stream",function() cpu=cpu+1 end)
                WC.Perf.Call("layout",function() cpu=cpu+4 end)
                local used,stream=WC.Perf.Used("Link stream")
                assert(used==5 and stream==1)
                limit=cpu+math.min(5-stream,8-used)
                WC.Stream.Tick(.016,false,limit)
                used,stream=WC.Perf.Used("Link stream")
                assert(used<=8 and stream<=5 and cpu<=limit)
                if #views==1 then break end
            end
            assert(#views==1 and #binds==1 and t>1.86)
        """)
        print("Current-frame budgets: nested calls counted once, 5 ms stream / 8 ms total")

    def test_cancellation(self):
        lua = runtime()
        wire = zlib.compress(b"hello"*60)
        lua.globals().wire = wire
        lua.execute(b"""
            cost=.125
            local status,expected,n=inflate(wire,300,.5)
            assert(status=="done" and n>1)
            for stop=1,n-1 do
                local task=WC.Inflate.Start(wire,300)
                for i=1,stop do
                    cpu=0
                    assert(WC.Inflate.Step(task,.5)=="pending")
                end
                task=nil
                assert(select(2,inflate(wire,300,.5))==expected)
            end
        """)

    def test_live_preview_across_combat_and_idle(self):
        lua = runtime()
        lua.execute((LINK.parent / "WowCompanion_Agent/JobsModel.lua").read_bytes())
        lua.globals().files[1] = packet()
        lua.globals().files[2] = packet(2, 2, raw=record(caption=b"Working", revision=2))
        lua.execute(b"""
            local model=WC.JobsModel.new({store={},lines={},now=GetTime,wall=time,
                heard=function() return not stale end})
            preview=function(v) model:Preview(v) end
            listeners.STREAM_PAUSED=function() model:Preview(nil) end
            model:Mail({{kind="job",job=42,state="running",slot="",lead=42,attempt=1}})
            assert(WC.Stream.Join(ad(1,1),1))
            calibrated() play(true) play(true) drain(1)
            assert(model.views[""].caption=="Hi")
            WC.Strip={Post=function() error("unexpected resync") end}
            t=t+.26 tick()
            assert(WC.Stream.State().playing)
            fight(true)
            t=t+.16 table.remove(timers,1)()
            assert(WC.Stream.State().streak==1 and model.views[""].caption=="Hi")
            play(true) drain(2)
            assert(model.views[""].caption=="Working" and WC.Stream.State().next_slot==3)
            fight(false)
            assert(clears==0 and #binds==2 and #views==2)
            WC.Strip=nil
            stale=true tick()
            assert(not next(model.views) and not WC.Stream.State().armed)
            stale=false
            WC.Send("COMPANION_HEARD",true)
            assert(WC.Stream.State().armed)
            -- Finishing all jobs keeps Stream armed for idle/cross-slot panel updates.
            model:Mail({{kind="job",job=42,state="answered",slot=""}})
            assert(WC.Stream.State().armed)
        """)

    def test_blizzard_ownership(self):
        """Run the real Lua walk over the mock's Blizzard-owned roots, with a positive control."""
        lua = runtime()
        lua.execute((LINK.parent / "WowCompanion_Agent/TaintAudit.lua").read_bytes())
        lua.globals().files[1] = packet()
        lua.execute(b"""
            local secure = {UIParent=UIParent, C_Sound=C_Sound, C_Timer=C_Timer, C_CVar=C_CVar}
            local before = {}
            for name,root in pairs(secure) do
                before[root]={}
                for k,v in pairs(root) do before[root][k]=v end
            end
            function issecretvalue() return false end
            function issecurevariable(root,key)
                if key==nil then return secure[root]~=nil end
                if before[root] and before[root][key]==root[key] then return true end
                return false,"test writer"
            end
            local runner = frames[#frames]
            local function audit()
                WowCompanion_TaintAudit.Start()
                while runner.OnUpdate do runner:OnUpdate() end
                local a=WowCompanion_TaintAudit.result
                assert(a.done and a.tables==4 and a.entries>0)
                return a.count
            end
            C_Sound.control=true
            assert(audit()==1)
            C_Sound.control=nil
            fight(true)
            assert(start(1,1)) calibrated() play(true) play(true) drain(1)
            assert(#views==1 and WC.Stream.State().next_slot==2)
            WC.Stream.Stop("done")
            for name,root in pairs(secure) do
                assert(_G[name]==root)
                for k,v in pairs(before[root]) do assert(root[k]==v) end
            end
            assert(audit()==0)
        """)
        print("Offline TaintAudit.lua walk: positive control detected, zero writes to mock Blizzard roots")

    def test_a_jump_and_equal_reads_cannot_admit_a_dead_process(self):
        lua = runtime()
        lua.execute((LINK/"Link.lua").read_bytes())
        lua.execute(b"""
            local poll, link=frames[2],frames[3]
            WowCompanionLinkDB.mailOwner="Player-1"
            link:OnEvent("ADDON_LOADED","WowCompanion_Link")
            local mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=1,
                writes={{n=1,messages={{kind="notice",text="old"}}}}}
            WowCompanion_Mail=mail
            C_AddOns={GetNumAddOns=function() return 512 end,GetAddOnInfo=function() return "WowCompanion_S001" end,
                LoadAddOn=function() WowCompanion_Mail=mail return true end}
            local got={}
            WC.Link.Handle("notice",function(m) table.insert(got,m.text) end)
            link:OnEvent("PLAYER_ENTERING_WORLD",true,false)
            local function read(n)
                mail.bell=n
                t=t+.11 poll:OnUpdate(.11)
                t=t+.03 poll:OnUpdate(.03)
            end
            read(1)
            assert(#got==0,"a false ring dispatched the boot file")
            read(4) read(4)
            assert(#got==0,"a single late publication was admitted")
            mail.writes={{n=3,messages={{kind="notice",text="early"}}},{n=5,messages={{kind="notice",text="now"}}}}
            read(5) read(5)
            assert(table.concat(got,",")=="early,now","the whole current backlog must run once")
        """)

    def test_receiver_survives_a_broken_display(self):
        lua = runtime()
        lua.execute((LINK/"Link.lua").read_bytes())
        lua.execute(b"""
            WC.ChildFrame=function() error("paint failed") end
            WC.Say=function() end
            WC.Problem=function() end
        """)
        lua.execute((LINK/"Strip.lua").read_bytes())
        lua.execute(b"""
            local poll, link=frames[2],frames[3]
            WowCompanionLinkDB.mailOwner="Player-1"
            link:OnEvent("ADDON_LOADED","WowCompanion_Link")
            WowCompanion_Mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=0}
            C_AddOns={GetNumAddOns=function() return 512 end,GetAddOnInfo=function() return "WowCompanion_S001" end,
                LoadAddOn=function() return false,"failed" end}
            local asked=0
            function WC.Link.PromptReload() asked=asked+1 end
            WC.Link.Heartbeat(true)
            local ok,err=pcall(link.OnEvent,link,"PLAYER_ENTERING_WORLD",true,false)
            assert(poll.OnUpdate, "painting prevented poll installation: "..tostring(err))
            assert(ok,err)
            for i=1,513 do t=t+.11 poll:OnUpdate(.11) end
            assert(asked==1, "failed slot loads must request a reload")
        """)

    def test_read_cursor_and_capacity(self):
        for bell, slots, shown in [(0,512,True), (None,512,True), (510,512,True),
                                   (511,512,False), (512,512,False), (0,0,False), (0,1,False)]:
            lua = runtime()
            lua.execute((LINK/"Link.lua").read_bytes())
            g = lua.globals()
            g.BELL, g.SLOTS = bell, slots
            lua.execute(b"""
                WC.Link.SetStrip({Post=function(v) shown=v end})
                asked=0
                function WC.Link.PromptReload() asked=asked+1 end
                poll,link=frames[2],frames[3]
                link:OnEvent("ADDON_LOADED","WowCompanion_Link")
                WowCompanionLinkDB.mailOwner="Player-1"
                WowCompanion_Mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=BELL}
                C_AddOns={GetNumAddOns=function() return SLOTS end,GetAddOnInfo=function() return "WowCompanion_S001" end}
                link:OnEvent("PLAYER_ENTERING_WORLD",true,false)
            """)
            if shown:
                self.assertEqual((g.shown.kind, g.shown.owner, g.shown.loads, g.shown.read),
                                 (b"position", b"Player-1", 1, bell))
            else:
                self.assertIsNone(g.shown)
                self.assertEqual(g.asked, 1)
            lua.execute(b"""
                link:OnEvent("PLAYER_LOGOUT")
                WC.Link.Heartbeat(true)
                assert(not shown and not poll.OnUpdate)
            """)

    def test_reload_needs_no_proof_writes(self):
        lua = runtime()
        lua.execute((LINK/"Link.lua").read_bytes())
        lua.execute(b"""
            local poll, link=frames[2],frames[3]
            WowCompanionLinkDB.mailOwner="Player-1"
            link:OnEvent("ADDON_LOADED","WowCompanion_Link")
            WC.Link.SetStrip({Post=function(value) assert(not value) end})
            local got=0
            WC.Link.Handle("notice",function() got=got+1 end)
            local mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=1,writes={{n=1,messages={{kind="notice",text="now"}}}}}
            WowCompanion_Mail=mail
            C_AddOns={GetNumAddOns=function() return 512 end,GetAddOnInfo=function() return "WowCompanion_S001" end,
                LoadAddOn=function() WowCompanion_Mail=mail return true end}
            link:OnEvent("PLAYER_ENTERING_WORLD",false,true)
            t=t+.11 poll:OnUpdate(.11)
            t=t+.03 poll:OnUpdate(.03)
            assert(got==1 and WC.Link.Slots()==1)
        """)

    def test_incompatible_mail_never_dispatches_at_boot_or_on_a_bell(self):
        lua = runtime()
        lua.execute((LINK/"Link.lua").read_bytes())
        lua.execute(b"""
            local poll, link=frames[2],frames[3]
            WowCompanionLinkDB.mailOwner="Player-1"
            link:OnEvent("ADDON_LOADED","WowCompanion_Link")
            WC.Link.SetStream(WC.Stream)
            WC.Link.Unheard=function() return nil end
            local status, calls={},0
            WC.Say=function(text) table.insert(status,text) end
            local function count() calls=calls+1 end
            WC.Link.Handle("notice",count)
            WC.Link.Handle("panel",count)
            listeners.JOBS=count
            local msg={kind="notice",text="old"}
            local mail={owner="Player-1",set=0,session=1,bell=1,stream=ad(1,1),
                state={{key="panel.main",v=1,msg={kind="panel",slot="main",rev=1,page=1,title="old"}}},
                lines={msg},jobs={},writes={{n=1,messages={msg}}}}
            WowCompanion_Mail=mail
            C_AddOns={GetNumAddOns=function() return 512 end,GetAddOnInfo=function() return "WowCompanion_S001" end,
                LoadAddOn=function() WowCompanion_Mail=mail return true end}
            link:OnEvent("PLAYER_ENTERING_WORLD",false,true)
            local function read(v,n)
                mail.v,mail.bell=v,n
                t=t+.11 poll:OnUpdate(.11)
                t=t+.03 poll:OnUpdate(.03)
            end
            read(nil,1)
            read(WC.Wire.Version+1,2)
            assert(calls==0 and not WC.Stream.State().armed)
            assert(#status==1 and status[1]=="Messages are in a newer format. Update the companion and addons together, then /reload.")
            mail.state,mail.writes={},{}
            read(WC.Wire.Version,3)
            assert(WC.Stream.State().armed)
            read(nil,4)
            WC.Send("COMPANION_HEARD",true)
            assert(not WC.Stream.State().armed and WC.Stream.State().reason=="unavailable" and #status==1)
        """)

    def test_link_and_reload(self):
        lua = runtime()
        lua.execute((LINK/"Link.lua").read_bytes())
        lua.execute(b"""
            WC.Link.SetStream(WC.Stream)
            WC.Link.Unheard=function() return nil end
            function UnitGUID() return "Player-1" end
            local poll, link=frames[2],frames[3]
            link:OnEvent("ADDON_LOADED","WowCompanion_Link")
            WowCompanionLinkDB.mailOwner="Player-1"
            WowCompanion_Mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=3,stream=ad(1,1)}
            C_AddOns={GetNumAddOns=function() return 512 end,GetAddOnInfo=function() return "WowCompanion_S001" end,
                LoadAddOn=function() WowCompanion_Mail=mail return true end}
            link:OnEvent("PLAYER_ENTERING_WORLD")
            assert(not WC.Stream.State().armed)
            local function receive(n,k)
                mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=n,stream=ad(k,k)}
                t=t+.11 poll:OnUpdate(.11)
                t=t+.03 poll:OnUpdate(.03)
            end
            receive(3,1)
            assert(WC.Stream.State().next_slot==nil)
            receive(4,2)
            assert(not WC.Stream.State().armed and not WC.Stream.State().next_slot)
            receive(4,3)
            assert(not WC.Stream.State().armed)
            receive(5,3)
            assert(WC.Stream.State().armed and WC.Stream.State().next_slot==3 and not owned.path)
            calibrated()
            play(true)
            t=t+.26 tick()
            assert(WC.Stream.State().streak==1 and next(active) and #timers==1)
        """)
        for name in ["Inflate", "StreamDecode", "Stream"]:
            lua.execute((LINK/(name + ".lua")).read_bytes())
        lua.execute(b"""
            assert(WC.Stream.State().next_slot==3 and next(active)==nil)
            t=t+.16 table.remove(timers,1)()
            assert(WC.Stream.State().streak==0)
            play(true) play(true)
        """)
        lua.globals().files[3] = packet(3, 3)
        lua.execute(b"""
            WC.Link.Handle("activity", function(v) views[#views+1]=v end)
            drain(3)
            assert(#views==1)
            mail={v=WC.Wire.Version,owner="Player-1",set=0,session=1,bell=6}
            t=t+.11 frames[2]:OnUpdate(.11)
            t=t+.03 frames[2]:OnUpdate(.03)
            assert(not WC.Stream.State().armed)
        """)
        print("Link Mail floor, busy frame, stale writes, repeat-load with live cursor")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--fixtures"]:
        RustChannel.fixtures = Path(sys.argv.pop(2))
        sys.argv.pop(1)
        suite = RustChannel
    else:
        suite = Channel
    unittest.main(defaultTest=suite.__name__, verbosity=2)
