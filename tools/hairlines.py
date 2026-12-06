"""Every hairline of ours on the real engine: present, and exactly one screen pixel.

    python -I tools/hairlines.py [--keep shot.png]

A test frame of ours (top-left corner, the TOOLTIP layer, hidden by itself after six seconds)
holds 24 of Style.Container's frames, 24 of Style.Hairframe's round a small square and 24 rows
each with Style.Hairline's divider across its foot (a list's row's), inside a
scroll frame at the Companion window's scale, each a fractional step from the last so their edges
fall everywhere on the pixel grid. Beside each, the same part with its lines snapped to the pixel
grid again, the way they were before 2026-12-05. The screen is captured at its full resolution
and every line's pixels counted across its middle.

What it found (2026-12-06, a 3840 x 2160 screen, the window at 0.768): unsnapped, 192 lines of
192 are one full-strength pixel. Snapped, 4 are not drawn at all and 8 are two pixels: the game
rounds a snapped line's two edges on their own around a threshold, and a line whose edge falls
near it comes out none or two (a container's foot missing under Collect, a top on Errands). So
Style.Hairframe's lines are never snapped, and this tool fails if one of them is missing or wide.
A list's row dividers were still snapped then, and one was missing live (under the Counter's first
door, the player's photo of 2026-12-06): they are Style.Hairline's now, counted here with the rest.

Needs the game on the primary screen, the companion running, WowCompanion loaded, out of a fight
and away from the mailbox, the auction house and vendors (it shows nothing otherwise)."""
import argparse
import glob
import os
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
import game  # noqa: E402,F401 (it puts the tools' packages in reach)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
N, STEP = 24, 12.37  # frames a column, units from one to the next
AT = (40.3, 180.7)   # the test frame's corner from the screen's top left, in UIParent's units

PROBE = r"""
local N, STEP = %d, %s
local S = WC.Style
if InCombatLockdown() or (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or (MailFrame and MailFrame:IsShown())
	or (MerchantFrame and MerchantFrame:IsShown()) or (WC.Market and WC.Market.Open and WC.Market.Open())
	or (WC.Mail and WC.Mail.Open and WC.Mail.Open()) then
	WowCompanion_Strip.Send("BUSY")
	return
end
local f = WCHairlines or CreateFrame("Frame", "WCHairlines", UIParent)
f:SetFrameStrata("TOOLTIP")
f:SetScale(WowCompanionLog:GetEffectiveScale() / UIParent:GetEffectiveScale())
f:ClearAllPoints()
f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", %s / f:GetScale(), -%s / f:GetScale())
f:SetSize(200, N * STEP + 20)
if not f.scroll then
	f.bg = f:CreateTexture(nil, "BACKGROUND", nil, -8)
	f.bg:SetAllPoints()
	f.bg:SetColorTexture(0, 0, 0, 1)
	f.scroll = CreateFrame("ScrollFrame", nil, f)
	f.scroll:SetPoint("TOPLEFT", 3.3, -3.7)
	f.scroll:SetPoint("BOTTOMRIGHT", -3, 3)
	f.content = CreateFrame("Frame", nil, f.scroll)
	f.content:SetSize(190, N * STEP + 10)
	f.scroll:SetScrollChild(f.content)
	f.boxes, f.icons = {}, {}
	for k = 1, N do
		f.boxes[k], f.icons[k] = {}, {}
		for c = 1, 2 do
			f.boxes[k][c] = S.Container(f.content)
			local t = f.content:CreateTexture(nil, "ARTWORK")
			t:SetColorTexture(0.2, 0.2, 0.2, 1)
			t.lit = S.Hairframe(f.content, t, { 1, 1, 0, 1 }, S.Pixel(f.content))
			f.icons[k][c] = t
		end
	end
end
if not f.rows then
	f.rows = {}
	for k = 1, N do
		f.rows[k] = {}
		for c = 1, 2 do
			local row = CreateFrame("Frame", nil, f.content)
			row.rule = S.Hairline(row, "BACKGROUND", 3)
			row.rule:SetPoint("BOTTOMLEFT", 1, 0)
			row.rule:SetPoint("BOTTOMRIGHT", -1, 0)
			row.rule:SetVertexColor(c == 1 and 1 or 0, c == 1 and 0 or 1, 1, 1)
			f.rows[k][c] = row
		end
	end
end
f.scroll:SetVerticalScroll(0.37)
for k = 1, N do
	local top = -(2 + (k - 1) * STEP)
	for c = 1, 2 do
		local box, t = f.boxes[k][c], f.icons[k][c]
		box:Set(2 + (c - 1) * 40, top, 34, 7.3 + (k %% 5) * 0.31)
		box.hair:Colour(c == 1 and 1 or 0, c == 1 and 0 or 1, 0, 1)
		t:ClearAllPoints()
		t:SetPoint("CENTER", f.content, "TOPLEFT", 100 + (c - 1) * 30 + k * 0.11, top - 5)
		t:SetSize(8 - 2 * S.Pixel(f.content), 8 - 2 * S.Pixel(f.content))
		t.lit:SetShown(true)
		local row = f.rows[k][c]
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", f.content, "TOPLEFT", 150 + (c - 1) * 20, top)
		row:SetSize(16, 6.1 + (k %% 7) * 0.23)
		row.rule:Fit()
		if c == 2 then
			row.rule:SetSnapToPixelGrid(true)
			row.rule:SetTexelSnappingBias(0.3)
			for i = 1, 4 do
				box.hair[i]:SetSnapToPixelGrid(true)
				box.hair[i]:SetTexelSnappingBias(0.3)
				t.lit[i]:SetSnapToPixelGrid(true)
				t.lit[i]:SetTexelSnappingBias(0.3)
			end
		end
	end
end
f:Show()
C_Timer.After(6, function() f:Hide() end)
local s = f:GetEffectiveScale() * select(2, GetPhysicalScreenSize()) / 768
WowCompanion_Strip.Send(string.format("%%.4f %%.4f %%.6f", f:GetLeft() * s, select(2, GetPhysicalScreenSize()) - f:GetTop() * s, s))
""" % (N, STEP, AT[0], AT[1])

SHOT = r"""
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Name Dpi -Namespace Win -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
[Win.Dpi]::SetProcessDPIAware() | Out-Null
$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
$bmp.Save($args[0], [System.Drawing.Imaging.ImageFormat]::Png)
"""


def companion():
    """The checkout's own build when it has one (it finds the companion's files by its place), else
    the running copy."""
    for root in (ROOT, game.CHECKOUT):  # a worktree has no build of its own: the main checkout's
        for build in ("release", "debug"):
            exe = os.path.join(root, "target", build, "wow-companion.exe")
            if os.path.exists(exe):
                return exe
    bins = glob.glob(os.path.join(os.environ["LOCALAPPDATA"], "wow-companion", "bin", "companion-*", "companion-*.exe"))
    if not bins:
        sys.exit("no companion found")
    return max(bins, key=os.path.getmtime)


def count(image, left, top, unit):
    """{way: {"lines", "missing", "wide"}}: each line's pixels across its middle. way 1 is the part
    as it is (unsnapped), way 2 the same with its lines snapped again."""
    px = image.load()
    cx, cy = left + 3.3 * unit, top + (3.7 - 0.37) * unit
    out = {}
    for c in (1, 2):
        want = (lambda p: p[0] > 200 and p[1] < 80 and p[2] < 80) if c == 1 else (lambda p: p[1] > 200 and p[0] < 80 and p[2] < 80)
        gold = lambda p: p[0] > 200 and p[1] > 200 and p[2] < 80  # noqa: E731
        rule = (lambda p: p[0] > 200 and p[1] < 80 and p[2] > 200) if c == 1 else (lambda p: p[0] < 80 and p[1] > 200 and p[2] > 200)
        lines = missing = wide = 0

        def tally(n):
            nonlocal lines, missing, wide
            lines += 1
            missing += n == 0
            wide += n > 1
        for k in range(1, N + 1):
            y0 = cy + (2 + (k - 1) * STEP) * unit
            h = (7.3 + (k % 5) * 0.31) * unit
            x0, w = cx + (2 + (c - 1) * 40) * unit, 34 * unit
            xm, ym = int(x0 + w / 2), int(y0 + h / 2)
            for y in (y0, y0 + h):
                tally(sum(1 for d in range(-3, 4) if want(px[xm, int(round(y)) + d])))
            for x in (x0, x0 + w):
                tally(sum(1 for d in range(-3, 4) if want(px[int(round(x)) + d, ym])))
            ix, iy = cx + (100 + (c - 1) * 30 + k * 0.11) * unit, y0 + 5 * unit
            half = (8 * unit - 2) / 2
            for y in (iy - half - 0.5, iy + half + 0.5):
                tally(sum(1 for d in range(-3, 4) if gold(px[int(ix), int(round(y)) + d])))
            for x in (ix - half - 0.5, ix + half + 0.5):
                tally(sum(1 for d in range(-3, 4) if gold(px[int(round(x)) + d, int(iy)])))
            # a row's divider, across its foot
            rx, ry = cx + (150 + (c - 1) * 20 + 8) * unit, y0 + (6.1 + (k % 7) * 0.23) * unit
            tally(sum(1 for d in range(-3, 4) if rule(px[int(rx), int(round(ry)) + d])))
        out[c] = {"lines": lines, "missing": missing, "wide": wide}
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--keep", help="keep the capture at this path")
    args = ap.parse_args()
    from PIL import Image
    lua = " ".join(line.strip() for line in PROBE.split("\n") if line.strip())
    said = subprocess.run([companion(), "strip", "--send", lua], capture_output=True, text=True, encoding="utf-8")
    answer = (said.stdout + said.stderr).strip()
    if answer.endswith("BUSY") or "WAITING" in answer:
        sys.exit("not now: a fight, the mailbox, the auction house or a vendor is open (nothing was shown)")
    try:
        left, top, unit = (float(x) for x in answer.split()[-3:])
    except ValueError:
        sys.exit(answer)
    time.sleep(1.2)
    shot = args.keep or os.path.join(tempfile.mkdtemp(prefix="wc-hairlines-"), "shot.png")
    script = os.path.join(os.path.dirname(shot) or ".", "wc-hairlines-shot.ps1")
    with open(script, "w", encoding="utf-8") as f:
        f.write(SHOT)
    subprocess.run(["powershell", "-NoProfile", "-File", script, shot], capture_output=True)
    os.remove(script)
    found = count(Image.open(shot).convert("RGB"), left, top, unit)
    ours, snapped = found[1], found[2]
    print("as built (unsnapped): %d lines, %d missing, %d wider than a pixel" % (ours["lines"], ours["missing"], ours["wide"]))
    print("snapped again, for comparison: %d lines, %d missing, %d wider than a pixel" % (snapped["lines"], snapped["missing"], snapped["wide"]))
    if not args.keep:
        os.remove(shot)
    if ours["missing"] or ours["wide"]:
        sys.exit("hairlines: %d missing, %d wide" % (ours["missing"], ours["wide"]))
    print("hairlines: every one present and one pixel")


if __name__ == "__main__":
    main()
