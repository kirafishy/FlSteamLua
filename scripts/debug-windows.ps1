[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$debugTemp = Join-Path $projectRoot '.temp\windows-debug'
$flutterBin = Join-Path $projectRoot '.flutter-sdk\bin'
$flutterCommand = Join-Path $flutterBin 'flutter.bat'
$previousTemp = $env:TEMP
$previousTmp = $env:TMP
$previousPath = $env:PATH
$debugExitCode = 0

New-Item -ItemType Directory -Path $debugTemp -Force | Out-Null
Push-Location -LiteralPath $projectRoot
try {
    $env:TEMP = $debugTemp
    $env:TMP = $debugTemp
    $env:PATH = "$flutterBin;$previousPath"
    & $flutterCommand --suppress-analytics --print-dtd run -d windows --debug --target lib/main.dart
    $debugExitCode = $LASTEXITCODE
}
finally {
    $env:TEMP = $previousTemp
    $env:TMP = $previousTmp
    $env:PATH = $previousPath
    Pop-Location
}

exit $debugExitCode
