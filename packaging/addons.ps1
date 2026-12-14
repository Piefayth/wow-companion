# The addons the release ships: what install lays down with the agents on
# (src/install.rs, companion_addons, whose test holds this copy to it): the addons
# whose .toc says `## Group: WowCompanion`, and every addon they require
# (`## Dependencies`, `## RequiredDeps`), transitively. Sorted names.
function Get-CompanionAddons([string] $Suite) {
    function Get-TocValues([string] $Name, [string] $Field) {
        $toc = Join-Path $Suite "$Name\$Name.toc"
        if (-not (Test-Path -LiteralPath $toc -PathType Leaf)) { throw "Missing $toc" }
        foreach ($line in Get-Content -Encoding UTF8 $toc) {
            if ($line.StartsWith("## ${Field}:")) {
                $line.Substring("## ${Field}:".Length).Split(",") | ForEach-Object { $_.Trim() } | Where-Object { $_ }
            }
        }
    }
    $wanted = [System.Collections.Generic.List[string]]::new()
    foreach ($dir in Get-ChildItem $Suite -Directory) {
        if ((Get-TocValues $dir.Name "Group") -contains "WowCompanion") { $wanted.Add($dir.Name) }
    }
    for ($at = 0; $at -lt $wanted.Count; $at++) {
        foreach ($dep in @(Get-TocValues $wanted[$at] "Dependencies") + @(Get-TocValues $wanted[$at] "RequiredDeps")) {
            if (-not (Test-Path (Join-Path $Suite $dep) -PathType Container)) { throw "$($wanted[$at]) requires $dep, which is not in $Suite" }
            if (-not $wanted.Contains($dep)) { $wanted.Add($dep) }
        }
    }
    $sorted = $wanted.ToArray()
    [Array]::Sort($sorted, [System.StringComparer]::Ordinal)
    $sorted
}
