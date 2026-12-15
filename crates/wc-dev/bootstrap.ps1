$ErrorActionPreference = "Stop"
$target = New-Item -ItemType Directory -Force "$PSScriptRoot/target"
rustc --edition=2024 "$PSScriptRoot/bootstrap.rs" --out-dir $target.FullName
if ($LASTEXITCODE) { throw "Compiling the wc-dev bootstrap failed" }
& "$target/bootstrap.exe"
if ($LASTEXITCODE) { throw "Building wc-dev failed" }
