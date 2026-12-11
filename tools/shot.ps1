# Screenshot of the primary screen, halved, for the agent to look at with Read.
# Purely on the PC: nothing in the game is touched, read or automated.
# Usage: powershell -NoProfile -File tools/shot.ps1   -> prints the PNG path
# The companion runs agents on a hidden desktop (WowCompanionHidden, 4e09f7cb, 2026-12-08), where
# a screen copy fails with "The handle is invalid": the capture runs on a fresh thread moved onto
# the visible (input) desktop. PowerShell's own thread cannot move (it owns windows: error 170).
# DPI-aware, else Windows hands back 150%-scaled bounds and only the top-left two thirds.
param([string]$OutFile = (Join-Path $env:LOCALAPPDATA "wow-companion\shots\now.png"))
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System; using System.Runtime.InteropServices; using System.Threading; using System.Drawing;
public static class WcShot {
 [DllImport("user32.dll", SetLastError=true)] static extern IntPtr OpenInputDesktop(uint f, bool inh, uint acc);
 [DllImport("user32.dll", SetLastError=true)] static extern bool SetThreadDesktop(IntPtr h);
 [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
 [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
 public static string Take(string path) {
  string r = "";
  var t = new Thread(() => { try {
   SetProcessDPIAware();
   IntPtr h = OpenInputDesktop(0, false, 0x10000000);
   if (h == IntPtr.Zero || !SetThreadDesktop(h)) { r = "error: cannot reach the visible desktop (" + Marshal.GetLastWin32Error() + ")"; return; }
   int w = GetSystemMetrics(0), hh = GetSystemMetrics(1);
   using (var b = new Bitmap(w, hh)) {
    using (var g = Graphics.FromImage(b)) g.CopyFromScreen(0, 0, 0, 0, new Size(w, hh));
    using (var s = new Bitmap(b, w / 2, hh / 2)) s.Save(path);
   }
   r = path;
  } catch (Exception e) { r = "error: " + e.Message; } });
  t.Start(); t.Join(); return r;
 }
}
"@
$dir = Split-Path -Parent ([IO.Path]::GetFullPath($OutFile))
New-Item -ItemType Directory -Force $dir | Out-Null
$r = [WcShot]::Take($OutFile)
$r
if ($r -like "error:*") { exit 1 }
