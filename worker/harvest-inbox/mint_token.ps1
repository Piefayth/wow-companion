<#
.SYNOPSIS
    Mint or revoke a Harvest Inbox bearer token in Cloudflare KV.
.EXAMPLE
    .\mint_token.ps1 -Contributor friend1
    .\mint_token.ps1 -Revoke <token>
#>
param(
    [string]$Contributor,
    [string]$Revoke
)

$ErrorActionPreference = "Stop"
Push-Location $PSScriptRoot
try {
    if ($Revoke) {
        npx --yes wrangler kv key delete --binding=TOKENS --remote $Revoke
        Write-Host "Revoked token: $Revoke"
        exit 0
    }
    if (-not $Contributor -or $Contributor -notmatch '^[A-Za-z0-9_-]{1,64}$') {
        Write-Error "Provide -Contributor (alphanumeric, -, _, 1-64 chars) or -Revoke <token>"
        exit 1
    }
    $bytes = New-Object byte[] 24
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $token = -join ($bytes | ForEach-Object { $_.ToString("x2") })
    npx --yes wrangler kv key put --binding=TOKENS --remote $token $Contributor | Out-Null
    Write-Host "Contributor : $Contributor"
    Write-Host "Token       : $token"
} finally {
    Pop-Location
}
