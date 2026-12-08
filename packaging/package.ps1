# Assemble a release folder and zip from built exes.
# Usage: powershell -File packaging/package.ps1 -Exe <wow-companion.exe> -Setup <wow-companion-setup.exe>
#          [-CpuExe <cpu build>] [-Extra <dll>...] -Name <zip name without .zip> [-Out <dir>] [-AllowDirty]
param(
    [Parameter(Mandatory)] [string] $Exe,
    [Parameter(Mandatory)] [string] $Setup,
    [string] $CpuExe,
    [string[]] $Extra = @(),
    [Parameter(Mandatory)] [string] $Name,
    [string] $Out = "dist",
    [switch] $AllowDirty
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot

if (-not $AllowDirty) {
    $dirty = @(git -C $root status --porcelain --untracked-files=no)
    if ($LASTEXITCODE -ne 0) { throw "git status failed: run this in a checkout of the repo" }
    if ($dirty.Count -gt 0) {
        throw "refusing to package a dirty working tree (pass -AllowDirty to override):`n$($dirty -join "`n")"
    }
}

$stage = Join-Path $Out $Name
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force $stage | Out-Null

Copy-Item $Exe (Join-Path $stage "wow-companion.exe")
Copy-Item $Setup (Join-Path $stage "wow-companion-setup.exe")
if ($CpuExe) { Copy-Item $CpuExe (Join-Path $stage "wow-companion-cpu.exe") }
foreach ($file in $Extra) { Copy-Item $file $stage }
# the streaming engine's libraries (sherpa-onnx, ONNX Runtime): the build puts
# them beside the exe, and the exe cannot start without them. Allowlisted so
# stray DLLs in a developer's target/ folder never leak into a release.
$requiredDlls = @("sherpa-onnx-c-api.dll", "onnxruntime.dll")
$companionDlls = @("sherpa-onnx-cxx-api.dll", "onnxruntime_providers_shared.dll")
$exeDir = Split-Path -Parent $Exe
foreach ($dll in $requiredDlls) {
    $src = Join-Path $exeDir $dll
    if (-not (Test-Path $src -PathType Leaf)) {
        throw "required DLL missing beside ${Exe}: $dll"
    }
    Copy-Item $src $stage
}
foreach ($dll in $companionDlls) {
    $src = Join-Path $exeDir $dll
    if (Test-Path $src -PathType Leaf) {
        Copy-Item $src $stage
    }
}
if ($CpuExe) {
    $cpuDir = Split-Path -Parent $CpuExe
    foreach ($dll in $requiredDlls) {
        if (-not (Test-Path (Join-Path $cpuDir $dll) -PathType Leaf)) {
            throw "required DLL missing beside CPU build ${CpuExe}: $dll"
        }
    }
}

# what the repository gives (shipped.ps1, which docs/shipping.md lists)
. (Join-Path $PSScriptRoot "shipped.ps1")
foreach ($item in Get-ShippedFiles $root) {
    $to = Join-Path $stage $item.To
    New-Item -ItemType Directory -Force (Split-Path -Parent $to) | Out-Null
    Copy-Item (Join-Path $root $item.From) $to
}
foreach ($dir in "player", "models") {
    New-Item -ItemType Directory -Force (Join-Path $stage $dir) | Out-Null
}

$zip = Join-Path $Out "$Name.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path (Join-Path $stage "*") -DestinationPath $zip
Get-Item $zip | Select-Object Name, Length
