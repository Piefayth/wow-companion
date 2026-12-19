# The addons the release ships: what install lays down with the agents on
# (src/install.rs, companion_addons, whose test holds this copy to it): the addons
# whose .toc says `## Group: WowCompanion`, and every addon they require
# (`## Dependencies`, `## RequiredDeps`), transitively. Sorted names.
function Get-CompanionAddons([string] $Suite) {
    $meta = @{}
    $wanted = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($dir in [System.IO.Directory]::EnumerateDirectories($Suite)) {
        $name = [System.IO.Path]::GetFileName($dir)
        $toc = Join-Path $dir "$name.toc"
        if (-not [System.IO.File]::Exists($toc)) { throw "Missing $toc" }
        $isGroup = $false
        $deps = [System.Collections.Generic.List[string]]::new()
        foreach ($line in [System.IO.File]::ReadLines($toc)) {
            if ($line.StartsWith("## Group:", [System.StringComparison]::Ordinal)) {
                foreach ($v in $line.Substring(9).Split(',')) {
                    if ($v.Trim() -eq "WowCompanion") { $isGroup = $true }
                }
            } elseif ($line.StartsWith("## Dependencies:", [System.StringComparison]::Ordinal)) {
                foreach ($v in $line.Substring(16).Split(',')) {
                    $t = $v.Trim()
                    if ($t.Length -gt 0) { $deps.Add($t) }
                }
            } elseif ($line.StartsWith("## RequiredDeps:", [System.StringComparison]::Ordinal)) {
                foreach ($v in $line.Substring(16).Split(',')) {
                    $t = $v.Trim()
                    if ($t.Length -gt 0) { $deps.Add($t) }
                }
            }
        }
        $meta[$name] = $deps
        if ($isGroup -and $seen.Add($name)) { $wanted.Add($name) }
    }
    for ($at = 0; $at -lt $wanted.Count; $at++) {
        $cur = $wanted[$at]
        foreach ($dep in $meta[$cur]) {
            if (-not $meta.ContainsKey($dep)) { throw "$cur requires $dep, which is not in $Suite" }
            if ($seen.Add($dep)) { $wanted.Add($dep) }
        }
    }
    $sorted = $wanted.ToArray()
    [Array]::Sort($sorted, [System.StringComparer]::Ordinal)
    $sorted
}
