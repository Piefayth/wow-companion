# What a release ships from the repository: the one rule package.ps1 copies by and
# index.ps1 lists (SHIPPING.md in each release). Each item: From (a tracked path) and To (its
# path in the release). Beside these the release holds the build's exes and DLLs and
# the player template and empty models/ (package.ps1).
#
# What the companion and its agents read beside the exe (home() in src/main.rs), and
# the source. Of addon/, only what install lays down (addons.ps1); of docs/ and tools/,
# only what the agents read or run ($Docs, $Tools). Never CLAUDE.md (the developers')
# nor the repo's own machinery; the player's data (player/) is a repository of its own,
# never tracked here.
. (Join-Path $PSScriptRoot "addons.ps1")

# every doc agent/, the system prompt (src/agent.rs, src/context.rs) and these docs
# point the agents at; docs/wow-ui-source is fetched, never tracked
$Docs = @(
    "docs/game-code-rules.md",
    "docs/taint-model.md",
    "docs/api-useful.md",
    "docs/api-surface.md",
    "docs/api-surface.tsv",
    "docs/api-1.60.1-signatures.txt",
    "docs/api-1.60.1.txt",
    "docs/third-party/ImprovedForever-notes.md"
)

# every tool agent/ and the companion (src/) run, what those import, and the list of
# packages the setup window installs for them (tools/requirements.txt); the art
# makers, the tests, the replays and evals, and the trials are the developers'
$Tools = @(
    "tools/dev_load_refused.txt",
    "tools/game.py",
    "tools/guard.py",
    "tools/luarules_control.lua",
    "tools/preview.py",
    "tools/requirements.txt",
    "tools/shot.ps1"
)

# package.ps1 stages the bootstrapped wc-dev.exe alongside the application.
# Native components in the Windows x64 builds. Changing a lock requires reviewing the notices.
$Notices = @(
    "THIRD-PARTY-LICENSES/lua-5.1.5.txt",
    "THIRD-PARTY-LICENSES/sherpa-onnx-2.0.1.txt",
    "THIRD-PARTY-LICENSES/onnxruntime-1.28.2.txt",
    "THIRD-PARTY-LICENSES/whisper.cpp-whisper-rs-sys-0.15.0.txt"
)

# tracked root/build files explicitly allowlisted to ship alongside src/ and crates/
$RootFiles = $Notices + @(
    "CONTRIBUTING.md",
    "Cargo.lock",
    "Cargo.toml",
    "LICENSE",
    "README.md",
    "assets/sample.wav",
    "build.rs",
    "rust-toolchain.toml"
)

$ProfileTemplate = "packaging/profile.template.md"

function Get-ShippedFiles([string] $Root) {
    foreach ($pin in 'Cargo.lock sherpa-onnx-sys 2.0.1', 'Cargo.lock whisper-rs-sys 0.15.0', 'crates/wc-dev/Cargo.lock lua-src 550.0.0') {
        $path, $crate, $version = $pin.Split(' ')
        $lock = Get-Content -Raw -LiteralPath (Join-Path $Root $path)
        if ($lock.Replace("`r", "").IndexOf("name = `"$crate`"`nversion = `"$version`"") -lt 0) {
            throw "Review native notices for changed dependency $crate"
        }
    }
    foreach ($notice in $Notices) {
        $text = Get-Content -Raw -LiteralPath (Join-Path $Root $notice)
        if (!$text -or $text -notmatch 'Apache License|MIT License') { throw "Missing license in $notice" }
    }
    $ignoreCase = [System.StringComparison]::OrdinalIgnoreCase
    $addonSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@(Get-CompanionAddons (Join-Path $Root "addon")), [System.StringComparer]::OrdinalIgnoreCase)
    $tracked = [string[]]@(git -C $Root ls-files)
    if ($LASTEXITCODE -ne 0) { throw "git ls-files failed: run this in a checkout of the repo" }
    $trackedSet = [System.Collections.Generic.HashSet[string]]::new($tracked, [System.StringComparer]::OrdinalIgnoreCase)
    foreach ($listed in $Docs + $Tools + $RootFiles + @($ProfileTemplate)) {
        if (-not $trackedSet.Contains($listed)) { throw "$listed is listed to ship but git does not track it" }
    }
    $explicitSet = [System.Collections.Generic.HashSet[string]]::new([string[]]($Docs + $Tools + $RootFiles), [System.StringComparer]::OrdinalIgnoreCase)
    $files = [System.Collections.Generic.List[object]]::new($tracked.Count)
    $destinations = [System.Collections.Generic.List[string]]::new($tracked.Count)
    foreach ($file in $tracked) {
        if ($file.StartsWith("addon/WowCompanion_Link/Stream/", $ignoreCase)) { continue }
        $include = $false
        if ($file.StartsWith("addon/", $ignoreCase)) {
            $slash = $file.IndexOf('/', 6)
            if ($slash -gt 6) { $include = $addonSet.Contains($file.Substring(6, $slash - 6)) }
        } elseif ($file.StartsWith("agent/", $ignoreCase) -or
                  $file.StartsWith("integrations/", $ignoreCase) -or
                  $file.StartsWith("src/", $ignoreCase) -or
                  $file.StartsWith("crates/", $ignoreCase) -or
                  $explicitSet.Contains($file)) {
            $include = $true
        }
        if (-not $include) { continue }
        $files.Add([pscustomobject]@{ From = $file; To = $file })
        $destinations.Add($file)
    }
    # Unzipping an update must preserve the player's profile.
    $files.Add([pscustomobject]@{ From = $ProfileTemplate; To = "player/profile.template.md" })
    $destinations.Add("player/profile.template.md")

    $readme = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $Root "README.md")
    Assert-ReadmeLinks $readme $destinations
    $files
}

# Check inline links and reference definitions against destinations in the extracted zip.
function Assert-ReadmeLinks([string] $Readme, [string[]] $Destinations) {
    $destSet = [System.Collections.Generic.HashSet[string]]::new($Destinations, [System.StringComparer]::Ordinal)
    $links = '(?m)(?:\]\(|^[ \t]*\[[^\]\r\n]+\]:)\s*(?:<(?<url>[^>\r\n]+)>|(?<url>[^\s)]+))'
    foreach ($link in [regex]::Matches($Readme, $links)) {
        $url = $link.Groups['url'].Value
        if ($url -match '^(https?://|#)') { continue }
        $path = [uri]::UnescapeDataString(($url -split '[?#]', 2)[0]) -replace '^\./', ''
        if (-not $destSet.Contains($path)) { throw "README.md links to missing release file $path" }
    }
}
