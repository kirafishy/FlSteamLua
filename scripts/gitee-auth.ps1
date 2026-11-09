#Requires -Version 7.0

function Get-GiteeCredentialPath {
    param([string]$Repository)
    if ($Repository -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') {
        throw 'Repository must be owner/repository.'
    }
    Join-Path $env:LOCALAPPDATA "FlSteamLua/publishing/$($Repository.Replace('/', '-')).credential.xml"
}

function Get-GiteePublishHeaders {
    param([string]$Repository)
    $token = $env:GITEE_ACCESS_TOKEN
    if (!$token) {
        $path = Get-GiteeCredentialPath -Repository $Repository
        if (!(Test-Path -LiteralPath $path)) {
            throw 'Run scripts/set-gitee-token.ps1 once, or set GITEE_ACCESS_TOKEN before publishing.'
        }
        $credential = Import-Clixml -LiteralPath $path
        if ($credential -isnot [PSCredential]) { throw 'Invalid saved Gitee credential.' }
        $token = $credential.GetNetworkCredential().Password
    }
    @{ Authorization = "Bearer $token"; Accept = 'application/json' }
}

function Test-GiteePublishAccess {
    param([string]$Repository, [hashtable]$Headers)
    $repo = Invoke-RestMethod -Uri "https://gitee.com/api/v5/repos/$Repository" -Headers $Headers -TimeoutSec 30
    if (!$repo.permission.push -and !$repo.permission.admin) {
        throw "The Gitee token has no write access to $Repository. Grant projects access to this repository."
    }
}
