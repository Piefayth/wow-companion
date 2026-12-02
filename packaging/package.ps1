# Assemble a release folder and zip from built exes.
# Usage: powershell -File packaging/package.ps1 -Exe <wow-companion.exe> -Setup <wow-companion-setup.exe>
#          [-CpuExe <cpu build>] [-Extra <dll>...] -Name <zip name without .zip> [-Out <dir>]
param(
    [Parameter(Mandatory)] [string] $Exe,
    [Parameter(Mandatory)] [string] $Setup,
    [string] $CpuExe,
    [string[]] $Extra = @(),
    [Parameter(Mandatory)] [string] $Name,
    [string] $Out = "dist"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$stage = Join-Path $Out $Name
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force $stage | Out-Null

Copy-Item $Exe (Join-Path $stage "wow-companion.exe")
Copy-Item $Setup (Join-Path $stage "wow-companion-setup.exe")
if ($CpuExe) { Copy-Item $CpuExe (Join-Path $stage "wow-companion-cpu.exe") }
foreach ($file in $Extra) { Copy-Item $file $stage }
# the streaming engine's libraries (sherpa-onnx, ONNX Runtime): the build puts
# them beside the exe, and the exe cannot start without them. Both builds use
# the same ones.
$dlls = @(Get-ChildItem (Split-Path -Parent $Exe) -Filter *.dll)
if ($dlls.Count -eq 0) { throw "no DLLs beside ${Exe}: the streaming engine's libraries are missing from the build" }
$dlls | Copy-Item -Destination $stage

# what the repository gives (shipped.ps1, which docs/shipping.md lists)
. (Join-Path $PSScriptRoot "shipped.ps1")
foreach ($item in Get-ShippedFiles $root) {
    $to = Join-Path $stage $item.To
    New-Item -ItemType Directory -Force (Split-Path -Parent $to) | Out-Null
    Copy-Item (Join-Path $root $item.From) $to
}
foreach ($dir in "player", "modules", "models") {
    New-Item -ItemType Directory -Force (Join-Path $stage $dir) | Out-Null
}

$zip = Join-Path $Out "$Name.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path (Join-Path $stage "*") -DestinationPath $zip
Get-Item $zip | Select-Object Name, Length
