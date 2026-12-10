"""Minimal live probe for docs/proposals/combat-window.md Check 0 (Finding 1 gate).

Tests both focus-binding hinges live in Forever 1.60.1 via `strip --send` with no addon
reinstall (a `/reload` removes all probe frames cleanly):

  Part A (Finding 1 — WCWindowState child of WowCompanionLog.FrameGlow):
    python -I tools/combat_probe.py install-1a
    python -I tools/combat_probe.py read-1a

  Part B (Option B — WCWindowStop OnEnter/OnLeave, zero FrameGlow/NineSlice protection):
    python -I tools/combat_probe.py install-1b
    python -I tools/combat_probe.py enable-1b-inset   # only if EnableMouse(false) suppresses FocusEnter
    python -I tools/combat_probe.py read-1b

Temporary probe for review/combat-window; remove once Check 0 is measured and recorded.
"""
import argparse
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402


def send(lua, seconds=30):
    while True:
        out = subprocess.run(
            [game.companion(), "strip", "--send", lua, str(seconds)],
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        if not out.stdout.startswith("WAITING"):
            break
        print("waiting for the fight to end", file=sys.stderr)
        time.sleep(3)
    if out.returncode != 0 or out.stdout.startswith("LUA ERROR"):
        sys.exit((out.stdout + out.stderr).strip())
    return out.stdout.rstrip("\n")


INSTALL_1A = r"""
local w = WowCompanionLog or (WC.Companion and WC.Companion.window and WC.Companion.window())
if not (w and w.FrameGlow and w.NineSlice) then
	WowCompanion_Strip.Send("ERR: WowCompanionLog/FrameGlow/NineSlice missing; open Companion once first")
	return
end
if WC.CombatProbe1A then
	WowCompanion_Strip.Send("ERR: Probe 1A already installed; /reload first")
	return
end
if InCombatLockdown() then
	WowCompanion_Strip.Send("ERR: Run install-1a out of combat")
	return
end
local function styleName()
	local s = C_InputInterfaceStyle and C_InputInterfaceStyle.GetCurrentStyle and C_InputInterfaceStyle.GetCurrentStyle()
	if not s then return "?" end
	if Enum and Enum.InputDeviceInterfaceType then
		if s == Enum.InputDeviceInterfaceType.Mkb then return "Mkb" end
		if s == Enum.InputDeviceInterfaceType.Gamepad then return "Pad" end
	end
	return tostring(s)
end
local function blockedCount()
	return #(WowCompanionAgentDB and WowCompanionAgentDB.blockedNotices or {})
end
local gP0, gE0 = w.FrameGlow:IsProtected()
local nP0, nE0 = w.NineSlice:IsProtected()
local gS0, gB0 = issecurevariable(w, "FrameGlow")
local fS0, fB0 = issecurevariable(w, "isFocused")
local P = {
	w = w,
	t0 = GetTime(),
	blocked0 = blockedCount(),
	clicks = 0,
	combatClicks = 0,
	events = {},
}
local function push(tag, note)
	if #P.events >= 120 then return end
	local line = ("+%.2fs %-9s cbt=%s sty=%s foc=%s glow=%s pad3=%s%s"):format(
		GetTime() - P.t0,
		tag,
		InCombatLockdown() and "1" or "0",
		styleName(),
		WC.IsFocused(w) and "1" or "0",
		w.FrameGlow:IsShown() and "1" or "0",
		GetBindingAction("PAD3", true) or "",
		note and (" " .. note) or ""
	)
	P.events[#P.events + 1] = line
end
P.push = push
local owner = CreateFrame("Frame", "WCProbe1AOwner", UIParent, "SecureHandlerBaseTemplate")
local btn = CreateFrame("Button", "WCProbe1AKey", UIParent)
btn:SetScript("OnClick", function()
	P.clicks = P.clicks + 1
	if InCombatLockdown() then P.combatClicks = P.combatClicks + 1 end
	push("CLICK", ("n=%d"):format(P.clicks))
end)
local state = CreateFrame("Frame", "WCProbe1AState", w.FrameGlow, "SecureHandlerShowHideTemplate")
SecureHandlerSetFrameRef(state, "owner", owner)
state:SetAttribute("_onshow", [[
	self:SetAttribute("shows", (self:GetAttribute("shows") or 0) + 1)
	local o = self:GetFrameRef("owner")
	if o then
		o:ClearBindings()
		o:SetBindingClick(true, "PAD3", "WCProbe1AKey")
	end
]])
state:SetAttribute("_onhide", [[
	self:SetAttribute("hides", (self:GetAttribute("hides") or 0) + 1)
	local o = self:GetFrameRef("owner")
	if o then o:ClearBindings() end
]])
w.FrameGlow:HookScript("OnShow", function() push("GLOW_SHOW") end)
w.FrameGlow:HookScript("OnHide", function() push("GLOW_HIDE") end)
w:HookScript("OnHide", function() push("WIN_HIDE") end)
local lastKey = ""
P.ticker = C_Timer.NewTicker(0.2, function()
	local k = table.concat({
		InCombatLockdown() and "1" or "0",
		styleName(),
		WC.IsFocused(w) and "1" or "0",
		w.FrameGlow:IsShown() and "1" or "0",
		GetBindingAction("PAD3", true) or "",
	}, "|")
	if k ~= lastKey then
		lastKey = k
		push("STATE")
	end
end)
P.owner, P.btn, P.state = owner, btn, state
WC.CombatProbe1A = P
local gP1, gE1 = w.FrameGlow:IsProtected()
local nP1, nE1 = w.NineSlice:IsProtected()
local gS1, gB1 = issecurevariable(w, "FrameGlow")
local fS1, fB1 = issecurevariable(w, "isFocused")
push("INSTALLED")
WowCompanion_Strip.Send(table.concat({
	"Probe 1A installed on WowCompanionLog.FrameGlow",
	("BEFORE: glowProt=%s(%s) nineProt=%s(%s) glowSec=%s(%s) focSec=%s(%s) blocked=%d"):format(
		tostring(gP0), tostring(gE0), tostring(nP0), tostring(nE0),
		tostring(gS0), tostring(gB0), tostring(fS0), tostring(fB0), P.blocked0),
	("AFTER:  glowProt=%s(%s) nineProt=%s(%s) glowSec=%s(%s) focSec=%s(%s) shows=%d hides=%d pad3=%s"):format(
		tostring(gP1), tostring(gE1), tostring(nP1), tostring(nE1),
		tostring(gS1), tostring(gB1), tostring(fS1), tostring(fB1),
		state:GetAttribute("shows") or 0, state:GetAttribute("hides") or 0,
		GetBindingAction("PAD3", true) or ""),
}, "\n"))
"""


READ_1A = r"""
local P = WC.CombatProbe1A
if not P then
	WowCompanion_Strip.Send("ERR: Probe 1A not installed")
	return
end
local w, s = P.w, P.state
local notices = WowCompanionAgentDB and WowCompanionAgentDB.blockedNotices or {}
local delta = #notices - P.blocked0
local gP, gE = w.FrameGlow:IsProtected()
local nP, nE = w.NineSlice:IsProtected()
local gS, gB = issecurevariable(w, "FrameGlow")
local fS, fB = issecurevariable(w, "isFocused")
local out = {
	("Probe 1A summary: shows=%d hides=%d clicks=%d (combat=%d) blockedDelta=%d"):format(
		s:GetAttribute("shows") or 0, s:GetAttribute("hides") or 0, P.clicks, P.combatClicks, delta),
	("NOW: glowProt=%s(%s) nineProt=%s(%s) glowSec=%s(%s) focSec=%s(%s) glowShown=%s pad3=%s"):format(
		tostring(gP), tostring(gE), tostring(nP), tostring(nE),
		tostring(gS), tostring(gB), tostring(fS), tostring(fB),
		tostring(w.FrameGlow:IsShown()), GetBindingAction("PAD3", true) or ""),
}
if delta > 0 then
	out[#out + 1] = "NEW BLOCKED NOTICES:"
	for i = math.max(1, P.blocked0 + 1), #notices do
		out[#out + 1] = "  " .. tostring(notices[i])
	end
end
out[#out + 1] = ("TIMELINE (%d events):"):format(#P.events)
for _, line in ipairs(P.events) do
	out[#out + 1] = "  " .. line
end
local text = table.concat(out, "\n")
if #text > 5800 then text = text:sub(1, 5780) .. "\n... (truncated)" end
WowCompanion_Strip.Send(text)
"""


INSTALL_1B = r"""
if WC.CombatProbe1B then
	WowCompanion_Strip.Send("ERR: Probe 1B already installed; /reload first")
	return
end
if InCombatLockdown() then
	WowCompanion_Strip.Send("ERR: Run install-1b out of combat")
	return
end
local function styleName()
	local s = C_InputInterfaceStyle and C_InputInterfaceStyle.GetCurrentStyle and C_InputInterfaceStyle.GetCurrentStyle()
	if not s then return "?" end
	if Enum and Enum.InputDeviceInterfaceType then
		if s == Enum.InputDeviceInterfaceType.Mkb then return "Mkb" end
		if s == Enum.InputDeviceInterfaceType.Gamepad then return "Pad" end
	end
	return tostring(s)
end
local function curName()
	local b = SmartNavigation and SmartNavigation.currentButton
	return b and (b:GetName() or b:GetDebugName() or "?") or "nil"
end
local function blockedCount()
	return #(WowCompanionAgentDB and WowCompanionAgentDB.blockedNotices or {})
end
local win = CreateFrame("Frame", "WCProbeStopWin", UIParent,
	"ButtonFrameTemplate, GamepadBaseDialogTemplate, SecureHandlerStateTemplate")
win:SetSize(260, 140)
win:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
win:SetFrameStrata("DIALOG")
win:Hide()
WC.Style.NoPortrait(win)
if win.SetTitle then win:SetTitle("Combat Probe 1B") end
for _, child in ipairs({ win:GetChildren() }) do
	if child ~= win.FrameGlow then WC.MarkIgnored(child) end
end
local closeX = CreateFrame("Button", "WCProbeStopX", win, "SecureHandlerClickTemplate")
closeX:SetSize(24, 24)
closeX:SetPoint("TOPRIGHT", -6, -6)
closeX:SetFrameLevel(win:GetFrameLevel() + 10)
local xLabel = closeX:CreateFontString(nil, "OVERLAY", "GameFontNormal")
xLabel:SetPoint("CENTER")
xLabel:SetText("X")
closeX:SetAttribute("_onclick", [[ self:GetParent():Hide() ]])
WC.MarkIgnored(closeX)

local P = {
	win = win,
	t0 = GetTime(),
	blocked0 = blockedCount(),
	clicks = 0,
	combatClicks = 0,
	backs = 0,
	events = {},
}
local function push(tag, note)
	if #P.events >= 120 then return end
	local line = ("+%.2fs %-9s cbt=%s sty=%s foc=%s glow=%s cur=%s p3=%s p1=%s up=%s%s"):format(
		GetTime() - P.t0,
		tag,
		InCombatLockdown() and "1" or "0",
		styleName(),
		WC.IsFocused(win) and "1" or "0",
		win.FrameGlow and (win.FrameGlow:IsShown() and "1" or "0") or "?",
		curName(),
		GetBindingAction("PAD3", true) or "",
		GetBindingAction("PAD1", true) or "",
		GetBindingAction("PADDUP", true) or "",
		note and (" " .. note) or ""
	)
	P.events[#P.events + 1] = line
end
P.push = push

local btn = CreateFrame("Button", "WCProbeStopBtn", UIParent)
btn:SetScript("OnClick", function()
	P.clicks = P.clicks + 1
	if InCombatLockdown() then P.combatClicks = P.combatClicks + 1 end
	push("CLICK", ("n=%d"):format(P.clicks))
end)
local back = CreateFrame("Button", "WCProbeStopBack", UIParent)
back:SetScript("OnClick", function()
	P.backs = P.backs + 1
	push("BACK", ("n=%d"):format(P.backs))
end)

local stop = CreateFrame("Button", "WCProbeStop", win, "SecureFrameTemplate")
stop:SetSize(1, 1)
stop:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", 4, 4)
stop:EnableMouse(false)
WC.MarkFocusable(stop)
WC.HoldCursor(stop)

SecureHandlerWrapScript(stop, "OnEnter", win, [[
	control:SetAttribute("enters", (control:GetAttribute("enters") or 0) + 1)
	control:ClearBindings()
	control:SetBindingClick(true, "PAD3", "WCProbeStopBtn")
	control:SetBindingClick(true, "PADDUP", "WCProbeStopBtn")
	control:SetBindingClick(true, "PAD1", "WCProbeStopBtn")
	control:SetBindingClick(true, "PADLSHOULDER", "WCProbeStopBtn")
	control:SetBindingClick(true, "PAD2", "WCProbeStopBack")
]])
SecureHandlerWrapScript(stop, "OnLeave", win, [[
	control:SetAttribute("leaves", (control:GetAttribute("leaves") or 0) + 1)
	control:ClearBindings()
]])
SecureHandlerWrapScript(win, "OnHide", win, [[
	self:SetAttribute("hides", (self:GetAttribute("hides") or 0) + 1)
	self:ClearBindings()
]])
stop:HookScript("OnEnter", function() push("STOP_IN") end)
stop:HookScript("OnLeave", function() push("STOP_OUT") end)
win:HookScript("OnHide", function() push("WIN_HIDE") end)

local lastKey = ""
P.ticker = C_Timer.NewTicker(0.2, function()
	local k = table.concat({
		InCombatLockdown() and "1" or "0",
		styleName(),
		WC.IsFocused(win) and "1" or "0",
		win.FrameGlow and (win.FrameGlow:IsShown() and "1" or "0") or "?",
		curName(),
		GetBindingAction("PAD3", true) or "",
		GetBindingAction("PAD1", true) or "",
	}, "|")
	if k ~= lastKey then
		lastKey = k
		push("STATE")
	end
end)
P.stop, P.closeX, P.btn, P.back = stop, closeX, btn, back
WC.CombatProbe1B = P
win:Show()
local gP, gE = win.FrameGlow and win.FrameGlow:IsProtected()
local nP, nE = win.NineSlice and win.NineSlice:IsProtected()
push("INSTALLED")
WowCompanion_Strip.Send(table.concat({
	"Probe 1B installed & shown (WCProbeStopWin, EnableMouse=false)",
	("glowProt=%s(%s) nineProt=%s(%s) enters=%d leaves=%d cur=%s pad3=%s blocked=%d"):format(
		tostring(gP), tostring(gE), tostring(nP), tostring(nE),
		win:GetAttribute("enters") or 0, win:GetAttribute("leaves") or 0,
		curName(), GetBindingAction("PAD3", true) or "", P.blocked0),
}, "\n"))
"""


ENABLE_1B_INSET = r"""
local P = WC.CombatProbe1B
if not P then
	WowCompanion_Strip.Send("ERR: Probe 1B not installed")
	return
end
if InCombatLockdown() then
	WowCompanion_Strip.Send("ERR: Run enable-1b-inset out of combat")
	return
end
P.stop:EnableMouse(true)
P.stop:SetHitRectInsets(1, 1, 1, 1)
P.push("INSET_ON")
WowCompanion_Strip.Send(("WCProbeStop set to EnableMouse(true) + SetHitRectInsets(1,1,1,1); enters=%d leaves=%d"):format(
	P.win:GetAttribute("enters") or 0, P.win:GetAttribute("leaves") or 0))
"""


READ_1B = r"""
local P = WC.CombatProbe1B
if not P then
	WowCompanion_Strip.Send("ERR: Probe 1B not installed")
	return
end
local win = P.win
local notices = WowCompanionAgentDB and WowCompanionAgentDB.blockedNotices or {}
local delta = #notices - P.blocked0
local gP, gE = win.FrameGlow and win.FrameGlow:IsProtected()
local nP, nE = win.NineSlice and win.NineSlice:IsProtected()
local out = {
	("Probe 1B summary: enters=%d leaves=%d hides=%d clicks=%d (combat=%d) backs=%d blockedDelta=%d"):format(
		win:GetAttribute("enters") or 0, win:GetAttribute("leaves") or 0, win:GetAttribute("hides") or 0,
		P.clicks, P.combatClicks, P.backs, delta),
	("NOW: glowProt=%s(%s) nineProt=%s(%s) mouse=%s pad3=%s pad1=%s up=%s"):format(
		tostring(gP), tostring(gE), tostring(nP), tostring(nE),
		tostring(P.stop:IsMouseEnabled()),
		GetBindingAction("PAD3", true) or "",
		GetBindingAction("PAD1", true) or "",
		GetBindingAction("PADDUP", true) or ""),
}
if delta > 0 then
	out[#out + 1] = "NEW BLOCKED NOTICES:"
	for i = math.max(1, P.blocked0 + 1), #notices do
		out[#out + 1] = "  " .. tostring(notices[i])
	end
end
out[#out + 1] = ("TIMELINE (%d events):"):format(#P.events)
for _, line in ipairs(P.events) do
	out[#out + 1] = "  " .. line
end
local text = table.concat(out, "\n")
if #text > 5800 then text = text:sub(1, 5780) .. "\n... (truncated)" end
WowCompanion_Strip.Send(text)
"""


COMMANDS = {
    "install-1a": INSTALL_1A,
    "read-1a": READ_1A,
    "install-1b": INSTALL_1B,
    "enable-1b-inset": ENABLE_1B_INSET,
    "read-1b": READ_1B,
}


def main():
    p = argparse.ArgumentParser(description="Live probe for combat-window Check 0 (Finding 1 gate).")
    p.add_argument("cmd", choices=sorted(COMMANDS), help="Probe command to send to the live client")
    args = p.parse_args()
    print(send(COMMANDS[args.cmd]))


if __name__ == "__main__":
    main()
