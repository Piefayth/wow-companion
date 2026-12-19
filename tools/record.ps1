# Records the screen, video only: tools/record.ps1 start | stop
# Written as .mkv, which survives ffmpeg being stopped, then copied to .mp4.
# Ends by itself after 30 minutes; stop still makes the .mp4.
# HDR is off while it records (docs/history.md, HDR video). A hidden copy of this
# script waits for ffmpeg to end, however it ends, and turns it back on.
param(
	[Parameter(Mandatory)][ValidateSet('start', 'stop', 'restore')][string]$Do,
	[int]$Ffmpeg,
	[string]$Displays
)

Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class RecordHdr {
	[StructLayout(LayoutKind.Sequential)] struct Luid { public uint Lo; public int Hi; }
	[StructLayout(LayoutKind.Sequential)] struct Head { public int type; public int size; public Luid adapter; public uint id; }
	[StructLayout(LayoutKind.Sequential)] struct SetState { public Head h; public uint enable; }
	[StructLayout(LayoutKind.Sequential)] struct Info { public Head h; public uint flags; public int encoding; public int bits; }
	[DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint f, out uint p, out uint m);
	[DllImport("user32.dll")] static extern int QueryDisplayConfig(uint f, ref uint np, [Out] byte[] paths, ref uint nm, [Out] byte[] modes, IntPtr t);
	[DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref Info i);
	[DllImport("user32.dll")] static extern int DisplayConfigSetDeviceInfo(ref SetState s);
	const uint ActivePaths = 2; const int PathSize = 72, ModeSize = 64, GetColor = 9, SetColor = 10;

	static void Put(Head h, bool on) {
		SetState s = new SetState(); s.h = h; s.h.type = SetColor;
		s.h.size = Marshal.SizeOf(typeof(SetState)); s.enable = on ? 1u : 0u;
		int err = DisplayConfigSetDeviceInfo(ref s);
		if (err != 0) throw new Exception("HDR switch failed: " + err);
	}

	// turns HDR off on every display that has it, and names them for Restore
	public static string TurnOff() {
		uint np, nm; GetDisplayConfigBufferSizes(ActivePaths, out np, out nm);
		byte[] p = new byte[np * PathSize], m = new byte[nm * ModeSize];
		QueryDisplayConfig(ActivePaths, ref np, p, ref nm, m, IntPtr.Zero);
		List<string> off = new List<string>();
		for (int i = 0; i < np; i++) {
			Head h = new Head();
			h.adapter.Lo = BitConverter.ToUInt32(p, i * PathSize + 20);
			h.adapter.Hi = BitConverter.ToInt32(p, i * PathSize + 24);
			h.id = BitConverter.ToUInt32(p, i * PathSize + 28);
			Info info = new Info(); info.h = h; info.h.type = GetColor; info.h.size = Marshal.SizeOf(typeof(Info));
			if (DisplayConfigGetDeviceInfo(ref info) != 0 || (info.flags & 2) == 0) continue;
			Put(h, false);
			off.Add(h.adapter.Lo + ":" + h.adapter.Hi + ":" + h.id);
		}
		return string.Join(",", off.ToArray());
	}

	public static void Restore(string displays) {
		foreach (string d in displays.Split(',')) {
			string[] f = d.Split(':');
			Head h = new Head(); h.adapter.Lo = uint.Parse(f[0]); h.adapter.Hi = int.Parse(f[1]); h.id = uint.Parse(f[2]);
			Put(h, true);
		}
	}
}
'@

if ($Do -eq 'restore') {
	Wait-Process -Id $Ffmpeg -ErrorAction SilentlyContinue
	[RecordHdr]::Restore($Displays)
	exit
}

$dataHome = $env:WOW_COMPANION_DATA
if (-not $dataHome) {
	$defaultHome = Join-Path $env:LOCALAPPDATA 'wow-companion'
	$pointer = Join-Path $defaultHome 'data-home.txt'
	if (Test-Path -LiteralPath $pointer) {
		$configured = (Get-Content -Raw -Encoding UTF8 -LiteralPath $pointer).Trim()
		if ($configured) { $dataHome = $configured }
	}
	if (-not $dataHome) { $dataHome = $defaultHome }
}
$state = Join-Path $dataHome 'recording.txt'
$folder = 'S:\Videos\WoW'

if ($Do -eq 'start') {
	if (Test-Path $state) {
		$running = Get-Process -Id (Get-Content $state)[0] -ErrorAction SilentlyContinue
		if ($running -and $running.Name -eq 'ffmpeg') { 'already recording'; exit }
	}
	New-Item -ItemType Directory -Force $folder | Out-Null
	$out = Join-Path $folder ('wow-' + (Get-Date -Format 'yyyy-MM-dd-HHmmss') + '.mkv')
	$off = [RecordHdr]::TurnOff()
	if ($off) { Start-Sleep -Seconds 2 } # the desktop settles in its new format
	$p = Start-Process ffmpeg -WindowStyle Hidden -PassThru -ArgumentList @(
		'-hide_banner', '-y', '-filter_complex', 'ddagrab=framerate=60:draw_mouse=0',
		'-c:v', 'h264_nvenc', '-preset', 'p4', '-cq', '23', '-t', '1800', "`"$out`"")
	if ($off) {
		Start-Process powershell -WindowStyle Hidden -ArgumentList @(
			'-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"",
			'restore', '-Ffmpeg', $p.Id, '-Displays', $off)
	}
	Set-Content $state @($p.Id, $out)
	"recording to $out"
	exit
}

if (-not (Test-Path $state)) { 'not recording'; exit }
$id, $mkv = Get-Content $state
$running = Get-Process -Id $id -ErrorAction SilentlyContinue
if ($running -and $running.Name -eq 'ffmpeg') {
	Stop-Process -Id $id -Force
	$running.WaitForExit(5000) | Out-Null
}
Remove-Item $state
$mp4 = [IO.Path]::ChangeExtension($mkv, '.mp4')
$copy = Start-Process ffmpeg -WindowStyle Hidden -Wait -PassThru -ArgumentList @(
	'-hide_banner', '-y', '-i', "`"$mkv`"", '-c', 'copy', '-movflags', '+faststart', "`"$mp4`"")
if ($copy.ExitCode -eq 0 -and (Test-Path $mp4)) {
	Remove-Item $mkv
	"saved $mp4"
} else {
	"kept $mkv (the .mp4 copy failed)"
}
