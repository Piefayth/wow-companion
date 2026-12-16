# What a release ships from the repository: the one rule package.ps1 copies by and
# index.ps1 lists (docs/shipping.md). Each item: From (a tracked path) and To (its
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
    "tools/agent_usage.py",
    "tools/auction_catalogue.py",
    "tools/auctions.py",
    "tools/audit.py",
    "tools/chatshot.py",
    "tools/combatlog.py",
    "tools/compendium.py",
    "tools/crafts.py",
    "tools/data/eglink.py",
    "tools/data/eglink_pack.py",
    "tools/data/fetch.py",
    "tools/feedback.py",
    "tools/dev_load_refused.txt",
    "tools/farm.py",
    "tools/game.py",
    "tools/gamedata.py",
    "tools/guard.py",
    "tools/harvest.py",
    "tools/harvest_upload.py",
    "tools/inputs.py",
    "tools/itemdb.py",
    "tools/items.py",
    "tools/item_availability.py",
    "tools/journal.py",
    "tools/companion_boot.txt",
    "tools/luarules_control.lua",
    "tools/market.py",
    "tools/perf.py",
    "tools/plan.py",
    "tools/preview.py",
    "tools/recipes.py",
    "tools/requirements.txt",
    "tools/saves.py",
    "tools/scan_math.py",
    "tools/scans.py",
    "tools/shot.ps1",
    "tools/taint_audit.py"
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
    $addons = @(Get-CompanionAddons (Join-Path $Root "addon"))
    $tracked = @(git -C $Root ls-files)
    if ($LASTEXITCODE -ne 0) { throw "git ls-files failed: run this in a checkout of the repo" }
    foreach ($listed in $Docs + $Tools + $RootFiles + @($ProfileTemplate)) {
        if ($listed -notin $tracked) { throw "$listed is listed to ship but git does not track it" }
    }
    $files = foreach ($file in $tracked) {
        if ($file -match '^addon/WowCompanion_Link/Stream/') { continue }
        $include = ($file -match '^addon/([^/]+)/' -and $Matches[1] -in $addons) -or
                   ($file -match '^(agent|integrations|src|crates)/') -or
                   ($file -in $Docs) -or
                   ($file -in $Tools) -or
                   ($file -in $RootFiles)
        if (-not $include) { continue }
        [pscustomobject]@{ From = $file; To = $file }
    }
    # Unzipping an update must preserve the player's profile.
    $files += [pscustomobject]@{ From = $ProfileTemplate; To = "player/profile.template.md" }

    $readme = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $Root "README.md")
    Assert-ReadmeLinks $readme $files.To
    $files
}

# Check inline links and reference definitions against destinations in the extracted zip.
function Assert-ReadmeLinks([string] $Readme, [string[]] $Destinations) {
    $links = '(?m)(?:\]\(|^[ \t]*\[[^\]\r\n]+\]:)\s*(?:<(?<url>[^>\r\n]+)>|(?<url>[^\s)]+))'
    foreach ($link in [regex]::Matches($Readme, $links)) {
        $url = $link.Groups['url'].Value
        if ($url -match '^(https?://|#)') { continue }
        $path = [uri]::UnescapeDataString(($url -split '[?#]', 2)[0]) -replace '^\./', ''
        if ($path -cnotin $Destinations) { throw "README.md links to missing release file $path" }
    }
}
