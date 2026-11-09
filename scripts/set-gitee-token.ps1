#Requires -Version 7.0
[CmdletBinding()]
param(
    [string]$Repository = 'LoyDgIk/FlSteamLua',
    [Security.SecureString]$Token
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'gitee-auth.ps1')
if (!$IsWindows) { throw 'Saved credentials use Windows DPAPI. Use GITEE_ACCESS_TOKEN on other systems.' }
$path = Get-GiteeCredentialPath -Repository $Repository
if (!$Token) { $Token = Read-Host 'Gitee token (projects scope for this repository)' -AsSecureString }
if (!$Token.Length) { throw 'The token is empty.' }
$credential = [PSCredential]::new('gitee', $Token)
$headers = @{ Authorization = "Bearer $($credential.GetNetworkCredential().Password)"; Accept = 'application/json' }
Test-GiteePublishAccess -Repository $Repository -Headers $headers
New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
# Export-Clixml encrypts SecureString with DPAPI for the current Windows user.
$credential | Export-Clixml -LiteralPath $path -Encoding utf8
Write-Output "Gitee publishing credential saved for $Repository (Windows user encryption)."
