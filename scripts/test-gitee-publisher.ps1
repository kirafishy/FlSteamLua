#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixture = Join-Path $tempRoot ('flsl-gitee-' + [Guid]::NewGuid().ToString('N'))
$oldToken = $env:GITEE_ACCESS_TOKEN
$global:giteePublisherFixture = @{
    calls = [Collections.Generic.List[string]]::new()
    existingRelease = $false
    missingStatus = 404
    tagExists = $true
    wrongSize = $false
    completeRelease = $false
    wrongChecksum = $false
    commit = '1' * 40
}

function git {
    if ($args[0] -eq 'check-ref-format') { $global:LASTEXITCODE = 0; return }
    if ($args[0] -ne 'ls-remote' -or $args[2] -ne 'git@gitee.com:LoyDgIk/FlSteamLua.git') {
        throw 'Unexpected Git call.'
    }
    $global:LASTEXITCODE = if ($global:giteePublisherFixture.tagExists) { 0 } else { 2 }
    if ($global:giteePublisherFixture.tagExists) {
        ('2' * 40) + "`trefs/tags/v0.2.0"
        $global:giteePublisherFixture.commit + "`trefs/tags/v0.2.0^{}"
    }
}

function Invoke-WebRequest {
    param($Uri, $Headers, [switch]$SkipHttpErrorCheck, $TimeoutSec)
    if ($Uri -ne 'https://gitee.com/api/v5/repos/LoyDgIk/FlSteamLua/releases/tags/v0.2.0' -or
        $Headers.Authorization -ne 'Bearer fixture-token') { throw 'Unexpected release lookup.' }
    $global:giteePublisherFixture.calls.Add('lookup')
    [pscustomobject]@{
        StatusCode = if ($global:giteePublisherFixture.existingRelease) { 200 } else { $global:giteePublisherFixture.missingStatus }
        Content = if ($global:giteePublisherFixture.existingRelease) { '{"id":123}' } else { 'null' }
    }
}

function Invoke-RestMethod {
    param($Method = 'Get', $Uri, $Headers, $ContentType, $Body, $Form, $TimeoutSec)
    if ($Uri -eq 'https://gitee.com/fixture/setup.zip.sha256') {
        $global:giteePublisherFixture.calls.Add('checksum')
        return $(if ($global:giteePublisherFixture.wrongChecksum) { 'wrong checksum' } else { 'fixture checksum' })
    }
    if ($Headers.Authorization -ne 'Bearer fixture-token') { throw 'Missing Gitee authorization.' }
    if ($Method -eq 'Post' -and $Uri -eq 'https://gitee.com/api/v5/repos/LoyDgIk/FlSteamLua/releases') {
        $data = [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json
        if ($data.tag_name -ne 'v0.2.0' -or $data.target_commitish -ne $global:giteePublisherFixture.commit -or
            $data.body -ne "更新说明`nSecond line" -or $data.prerelease) { throw 'Invalid release payload.' }
        $global:giteePublisherFixture.calls.Add('create')
        return [pscustomobject]@{ id = 123 }
    }
    if ($Method -eq 'Get' -and $Uri -eq 'https://gitee.com/api/v5/repos/LoyDgIk/FlSteamLua/releases/123/attach_files?per_page=100&page=1') {
        $global:giteePublisherFixture.calls.Add('attachments')
        if ($global:giteePublisherFixture.existingRelease) {
            # Invoke-RestMethod emits a JSON array as one pipeline object.
            $attachments = @(
                [pscustomobject]@{ name = 'setup.zip'; size = $(if ($global:giteePublisherFixture.wrongSize) { 1 } else { 7 }) },
                [pscustomobject]@{ name = 'other.zip'; size = 999 }
            )
            if ($global:giteePublisherFixture.completeRelease) {
                $attachments += [pscustomobject]@{ name = 'setup.zip.sha256'; size = 16; browser_download_url = 'https://gitee.com/fixture/setup.zip.sha256' }
            }
            return ,$attachments
        }
        return ,@()
    }
    if ($Method -eq 'Post' -and $Uri -eq 'https://gitee.com/api/v5/repos/LoyDgIk/FlSteamLua/releases/123/attach_files') {
        if ($Form.file -isnot [IO.FileInfo]) { throw 'Attachment must be an actual multipart file.' }
        $global:giteePublisherFixture.calls.Add('upload:' + $Form.file.Name)
        return [pscustomobject]@{ name = $Form.file.Name; size = $Form.file.Length }
    }
    throw 'Unexpected API request.'
}

try {
    $null = New-Item -ItemType Directory -Path $fixture
    $notes = Join-Path $fixture 'notes.md'
    [IO.File]::WriteAllText($notes, "更新说明`nSecond line", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $fixture 'setup.zip'), 'fixture')
    [IO.File]::WriteAllText((Join-Path $fixture 'setup.zip.sha256'), 'fixture checksum')
    $env:GITEE_ACCESS_TOKEN = 'fixture-token'
    $publisher = Join-Path $PSScriptRoot 'publish-gitee-release.ps1'
    $arguments = @{ Tag = 'v0.2.0'; NotesPath = $notes; Files = @(Join-Path $fixture 'setup.*') }
    & $publisher @arguments | Out-Null
    if (($global:giteePublisherFixture.calls -join ',') -ne 'lookup,create,attachments,upload:setup.zip,upload:setup.zip.sha256') {
        throw "Unexpected create sequence: $global:giteePublisherFixture.calls"
    }
    $global:giteePublisherFixture.calls.Clear()
    $global:giteePublisherFixture.missingStatus = 200
    & $publisher @arguments | Out-Null
    if (($global:giteePublisherFixture.calls -join ',') -ne 'lookup,create,attachments,upload:setup.zip,upload:setup.zip.sha256') {
        throw 'Gitee HTTP 200/null must create the missing release.'
    }
    $global:giteePublisherFixture.calls.Clear()
    $global:giteePublisherFixture.existingRelease = $true
    & $publisher @arguments | Out-Null
    if (($global:giteePublisherFixture.calls -join ',') -ne 'lookup,attachments,upload:setup.zip.sha256') {
        throw "Unexpected resume sequence: $global:giteePublisherFixture.calls"
    }
    $global:giteePublisherFixture.calls.Clear()
    $global:giteePublisherFixture.wrongSize = $true
    try {
        & $publisher @arguments | Out-Null
        throw 'Conflicting attachment was accepted.'
    } catch {
        if ($_.Exception.Message -notlike 'Published attachment differs*') { throw }
    }
    if (($global:giteePublisherFixture.calls -join ',') -ne 'lookup,attachments') {
        throw 'Conflicting attachment must not be overwritten.'
    }
    $global:giteePublisherFixture.calls.Clear()
    $global:giteePublisherFixture.wrongSize = $false
    $global:giteePublisherFixture.completeRelease = $true
    & $publisher @arguments | Out-Null
    if (($global:giteePublisherFixture.calls -join ',') -ne 'lookup,attachments,checksum') {
        throw 'Complete release must verify the checksum without uploading again.'
    }
    $global:giteePublisherFixture.calls.Clear()
    $global:giteePublisherFixture.wrongChecksum = $true
    try {
        & $publisher @arguments | Out-Null
        throw 'Conflicting checksum was accepted.'
    } catch {
        if ($_.Exception.Message -notlike 'Published checksum differs*') { throw }
    }
    $global:giteePublisherFixture.calls.Clear()
    $global:giteePublisherFixture.tagExists = $false
    try {
        & $publisher @arguments | Out-Null
        throw 'Missing remote tag was accepted.'
    } catch {
        if ($_.Exception.Message -ne 'Push the release tag to Gitee before publishing.') { throw }
    }
    if ($global:giteePublisherFixture.calls.Count) { throw 'Missing tag must not create a remote release.' }
    Write-Output 'PASS: create, resume, conflicting attachment and missing-tag boundary; no external writes.'
} finally {
    $env:GITEE_ACCESS_TOKEN = $oldToken
    Remove-Variable -Name giteePublisherFixture -Scope Global
    $resolved = [IO.Path]::GetFullPath($fixture)
    if (!$resolved.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid fixture cleanup path.' }
    if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
