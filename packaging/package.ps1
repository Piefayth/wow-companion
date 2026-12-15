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

if ($Name -notmatch '^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$') { throw "Expected a literal archive name" }
$cuda = @("cudart64_12.dll", "cublas64_12.dll", "cublasLt64_12.dll")
if ($Extra.Count -and (Compare-Object $cuda @($Extra | ForEach-Object { Split-Path -Leaf $_ }))) {
    throw "Only the CUDA 12.9.1 runtime set is supported"
}
$parent = (New-Item -ItemType Directory -Force $Out).FullName
$stage = (New-Item -ItemType Directory (Join-Path $parent ([guid]::NewGuid().ToString()))).FullName
try {
    Copy-Item $Exe (Join-Path $stage "wow-companion.exe")
    Copy-Item $Setup (Join-Path $stage "wow-companion-setup.exe")
    $dev = Join-Path $root "crates/wc-dev"
    python -I (Join-Path $root "tools/guard.py") (Join-Path $root "tools/cargo.py") build -j 2 --release --locked --manifest-path (Join-Path $dev "Cargo.toml") --target-dir (Join-Path $dev "target")
    if ($LASTEXITCODE) { throw "Building wc-dev failed" }
    Copy-Item (Join-Path $dev "target/release/wc-dev.exe") $stage
    if ($CpuExe) { Copy-Item $CpuExe (Join-Path $stage "wow-companion-cpu.exe") }
    foreach ($file in $Extra) {
        if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing $file" }
        Copy-Item -LiteralPath $file -Destination $stage
    }
    # Windows x64 shared MT binaries distributed with sherpa-onnx 2.0.1.
    $native = @{
        "onnxruntime.dll" = "7F66F939A881BAF4F46A2216496798EDF4A1429878B646D12674AA62F27D8A25"
        "onnxruntime_providers_shared.dll" = "551D0E1FE4C227D8542314BA718D52F4379E0C7BFE729A37C59833A884E27B4D"
        "sherpa-onnx-c-api.dll" = "0965A6E4C0254DA2BEFF489CF7A8AAFFAF7DC94F90B43B3E66448B8CAB4177EA"
        "sherpa-onnx-cxx-api.dll" = "ADA772889F966426AD9CABA5B5125BFFB836163573791FDDA99541280D45DAFA"
    }
    $optional = @("sherpa-onnx-cxx-api.dll", "onnxruntime_providers_shared.dll")
    foreach ($dll in $native.Keys) {
        foreach ($binary in @($Exe, $CpuExe)) {
            if (!$binary) { continue }
            $src = Join-Path (Split-Path -Parent $binary) $dll
            if ($dll -in $optional -and !(Test-Path -LiteralPath $src)) { continue }
            if ((Get-FileHash -LiteralPath $src).Hash -ne $native[$dll]) { throw "Unreviewed runtime $src" }
            Copy-Item -LiteralPath $src -Destination $stage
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

    $dest = Join-Path $parent "$Name.zip"
    python -I (Join-Path $root "tools/guard.py") (Join-Path $PSScriptRoot "inventory.py") $stage $dest $Notices
    if ($LASTEXITCODE) { throw "Release archive verification failed" }
    Get-Item -LiteralPath $dest | Select-Object Name, Length
} finally {
    if ((Split-Path -Parent $stage) -eq $parent) {
        Remove-Item -LiteralPath $stage -Recurse -Force
        if (Test-Path -LiteralPath "$stage.zip") { Remove-Item -LiteralPath "$stage.zip" -Force }
    }
}
