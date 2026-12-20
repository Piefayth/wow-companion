$ErrorActionPreference = "Stop"
$target = New-Item -ItemType Directory -Force "$PSScriptRoot/target"
$exe = Join-Path $target.FullName "bootstrap.exe"
$stale = -not (Test-Path $exe)
if (-not $stale) {
    $builtAt = (Get-Item $exe).LastWriteTimeUtc
    $stale = (Get-Item "$PSScriptRoot/bootstrap.rs").LastWriteTimeUtc -gt $builtAt -or
        (Get-Item "$PSScriptRoot/src/job.rs").LastWriteTimeUtc -gt $builtAt -or
        (Get-Item "$PSScriptRoot/build-cache/src/lease.rs").LastWriteTimeUtc -gt $builtAt
}
if ($stale) {
    rustc --edition=2024 "$PSScriptRoot/bootstrap.rs" --out-dir $target.FullName
    if ($LASTEXITCODE) { throw "Compiling the wc-dev bootstrap failed" }
}
& $exe
if ($LASTEXITCODE) { throw "Building wc-dev failed" }
