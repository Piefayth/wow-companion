# Writes the list of what a release ships, from shipped.ps1 (the rule package.ps1 copies
# by). package.ps1 writes it into each release as SHIPPING.md; it is never committed.
# Usage: powershell -NoProfile -File packaging/index.ps1 -Out <file>
param([Parameter(Mandatory)] [string] $Out)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot "shipped.ps1")
$shipped = @(Get-ShippedFiles $root | ForEach-Object { $_.To })

$groups = [ordered]@{ Agent = @(); Integrations = @(); Docs = @(); Tools = @(); Source = @(); Other = @() }
$addons = [ordered]@{}
foreach ($file in $shipped) {
    if ($file -match '^addon/([^/]+)/') {
        $addons[$Matches[1]] = 1 + $(if ($addons.Contains($Matches[1])) { $addons[$Matches[1]] } else { 0 })
        continue
    }
    $group = switch -regex ($file) {
        '^agent/' { "Agent" }
        '^integrations/' { "Integrations" }
        '^docs/' { "Docs" }
        '^tools/' { "Tools" }
        '^(src|crates)/|^Cargo\.(toml|lock)$|^rust-toolchain\.toml$' { "Source" }
        default { "Other" }
    }
    $groups[$group] += $file
}

function Sort-Ordinal([string[]] $Items) {
    $copy = [string[]]@($Items)
    [Array]::Sort($copy, [System.StringComparer]::Ordinal)
    $copy
}

$lines = [System.Collections.Generic.List[string]]::new()
$lines.Add("# What a release ships")
$lines.Add("")
$lines.Add("Written into this release by packaging/package.ps1 from packaging/shipped.ps1, the rule")
$lines.Add("it copies by. Beside these files the release holds the build's exes and their DLLs")
$lines.Add("and addon inventory. Player data, settings and models live outside the program folder")
$lines.Add("in your data home (%LOCALAPPDATA%\wow-companion, or off C: via wow-companion data-home).")
$lines.Add("")
$lines.Add("## Upgrade")
$lines.Add("")
$lines.Add("Quit the tray watcher and game. Extract into a fresh folder. Run the new Setup, choose")
$lines.Add("Save and install, and verify Start with Windows points at this copy. If upgrading from")
$lines.Add("an older release that stored player/ inside the program folder, run")
$lines.Add("``wow-companion data-home <folder>`` once to move it into the unified data home.")
$lines.Add("")
$lines.Add("## Native runtimes")
$lines.Add("")
$lines.Add("The standalone wc-dev.exe checks addon Lua with PUC-Rio Lua 5.1.5 (MIT).")
$lines.Add("The companion executables use whisper.cpp from whisper-rs-sys 0.15.0 (MIT).")
$lines.Add("The [sherpa-onnx 2.0.1 Windows x64 shared MT release](https://github.com/k2-fsa/sherpa-onnx/releases/tag/v2.0.1)")
$lines.Add("supplies the C and C++ API DLLs (Apache 2.0) and [ONNX Runtime 1.28.2](https://github.com/k2-fsa/sherpa-onnx/blob/v2.0.1/cmake/onnxruntime-win-x64.cmake)")
$lines.Add("including its shared provider when present (MIT). The CUDA edition also bundles")
$lines.Add("cudart64_12.dll, cublas64_12.dll and cublasLt64_12.dll from the NVIDIA CUDA 12.9.1")
$lines.Add("[Toolkit](https://docs.nvidia.com/cuda/archive/12.9.1/eula/index.html). Model weights ship separately.")
$lines.Add("")
$lines.Add("Agent Off keeps the local Compendium and dictation. Reinstall after changing mode.")
$lines.Add("Log in and /reload once to save a mailbox identity. Each local history belongs")
$lines.Add("to one saved account and install. The running companion listens for its global")
$lines.Add("Talk binding until paused or quit. Setup only records during a focused test.")
$lines.Add("")
$lines.Add("## Addons ($($addons.Count))")
$lines.Add("")
foreach ($name in Sort-Ordinal @($addons.Keys)) {
    $notes = Get-Content -Encoding UTF8 (Join-Path $root "addon\$name\$name.toc") |
        Where-Object { $_.StartsWith("## Notes:") } | ForEach-Object { $_.Substring("## Notes:".Length).Trim() }
    $count = $addons[$name]
    $lines.Add("- ``$name`` ($count file$(if ($count -ne 1) { 's' })): $notes")
}
foreach ($group in $groups.Keys) {
    $lines.Add("")
    $lines.Add("## $group ($($groups[$group].Count))")
    $lines.Add("")
    foreach ($file in Sort-Ordinal $groups[$group]) { $lines.Add("- $file") }
}
[System.IO.File]::WriteAllText($Out, ($lines -join "`n") + "`n", [System.Text.UTF8Encoding]::new($false))
