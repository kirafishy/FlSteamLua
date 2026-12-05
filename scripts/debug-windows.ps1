[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$debugTemp = Join-Path $projectRoot '.temp\windows-debug'
$flutterCommand = (Get-Command 'flutter' -ErrorAction Stop).Source
$previousTemp = $env:TEMP
$previousTmp = $env:TMP
$debugExitCode = 0

New-Item -ItemType Directory -Path $debugTemp -Force | Out-Null
Push-Location -LiteralPath $projectRoot
try {
    $env:TEMP = $debugTemp
    $env:TMP = $debugTemp
    & $flutterCommand --suppress-analytics --print-dtd run -d windows --debug --target lib/main.dart
    $debugExitCode = $LASTEXITCODE
}
finally {
    $env:TEMP = $previousTemp
    $env:TMP = $previousTmp
    Pop-Location
}

exit $debugExitCode
