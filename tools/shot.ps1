# Capture only WoW's client, even when the agent runs on a hidden desktop.
param(
    [string]$OutFile,
    [ValidatePattern('^(?:[0-9]+,){5}[0-9]+$')][string]$Crop
)
$ErrorActionPreference = "Stop"
if (-not $OutFile) {
    $dataHome = $env:WOW_COMPANION_DATA
    if (-not $dataHome) {
        $defaultHome = Join-Path $env:LOCALAPPDATA "wow-companion"
        $pointer = Join-Path $defaultHome "data-home.txt"
        if (Test-Path -LiteralPath $pointer) {
            $configured = (Get-Content -Raw -Encoding UTF8 -LiteralPath $pointer).Trim()
            if ($configured) { $dataHome = $configured }
        }
        if (-not $dataHome) { $dataHome = $defaultHome }
    }
    $OutFile = Join-Path $dataHome "shots\now.png"
}
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Threading;

public static class WcShot {
    [DllImport("user32.dll")] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")] static extern bool SetThreadDesktop(IntPtr desktop);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr window, out Rectangle rect);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);

    static void Capture(string path, int[] crop) {
        SetThreadDpiAwarenessContext(new IntPtr(-4));
        var clients = Process.GetProcessesByName("Wow");
        if (clients.Length == 0) throw new Exception("WoW is not running");
        if (clients.Length != 1) throw new Exception("Multiple WoW clients are running");
        IntPtr window = clients[0].MainWindowHandle;
        Rectangle bounds;
        if (window == IntPtr.Zero || !GetClientRect(window, out bounds) || bounds.Width <= 0 || bounds.Height <= 0)
            throw new Exception("WoW window unavailable");
        if (IsIconic(window)) throw new Exception("WoW is minimized");
        Rectangle region = bounds;
        if (crop != null) {
            if (bounds.Width != crop[4] || bounds.Height != crop[5])
                throw new Exception("WoW window size changed");
            region = Rectangle.Intersect(bounds, Rectangle.FromLTRB(crop[0],crop[1],crop[2],crop[3]));
        }
        using (var image = new Bitmap(bounds.Width, bounds.Height, PixelFormat.Format24bppRgb)) {
            using (var g = Graphics.FromImage(image)) {
                var dc = g.GetHdc();
                try {
                    // PW_CLIENTONLY | PW_RENDERFULLCONTENT. Never copy the desktop behind WoW.
                    if (!PrintWindow(window, dc, 3) || IsIconic(window))
                        throw new Exception("WoW window capture failed");
                } finally { g.ReleaseHdc(dc); }
            }
            if (region == bounds) image.Save(path, ImageFormat.Png);
            else using (var part = image.Clone(region, image.PixelFormat)) part.Save(path, ImageFormat.Png);
        }
    }

    public static void Take(string path, int[] crop) {
        IntPtr desktop = OpenInputDesktop(0, false, 0x10000000);
        if (desktop == IntPtr.Zero) throw new Exception("Cannot reach the visible desktop");
        Exception error = null;
        var worker = new Thread(() => {
            try {
                if (!SetThreadDesktop(desktop)) throw new Exception("Cannot switch to the visible desktop");
                Capture(path, crop);
            } catch (Exception e) { error = e; }
        }) { IsBackground = true };
        try {
            worker.Start();
            // PrintWindow can block on WoW. Start its clock after PowerShell and Add-Type finish.
            if (!worker.Join(TimeSpan.FromSeconds(5))) throw new TimeoutException("WoW window capture timed out after 5s");
        }
        finally { CloseDesktop(desktop); }
        if (error != null) throw error;
    }
}
"@
$path = [IO.Path]::GetFullPath($OutFile)
New-Item -ItemType Directory -Force (Split-Path -Parent $path) | Out-Null
$bounds = if ($Crop) { [int[]]($Crop -split ',') }
try {
    [WcShot]::Take($path, $bounds)
    $path
} catch {
    [Console]::Error.WriteLine($_.Exception.GetBaseException().Message)
    exit 1
}
