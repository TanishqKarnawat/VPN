<#
.SYNOPSIS
  Builds, verifies, bundles (sing-box + wintun.dll + notices), and packages
  Strata for Windows x64.
#>
[CmdletBinding()]
param(
    [switch]$SkipBuild,
    [switch]$SkipSmoke,
    [string]$CacheDir = (Join-Path $env:TEMP 'strata-build-cache'),
    [string]$OutputDir
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$appDir = Join-Path $repoRoot 'app'
$releaseDir = Join-Path $appDir 'build\windows\x64\runner\Release'
if (-not $OutputDir) {
    $OutputDir = Join-Path $repoRoot 'dist'
}

$singboxVersion = '1.14.7'
$singboxUrl = "https://github.com/SagerNet/sing-box/releases/download/v$singboxVersion/sing-box-$singboxVersion-windows-amd64.zip"
$singboxZipSha256 = '61B1041BF371C8C275FCA15987419110A1A4F4FAE3221D89B40C6B4B84CB9924'

$wintunVersion = '0.14.1'
$wintunUrl = "https://www.wintun.net/builds/wintun-$wintunVersion.zip"
$wintunZipSha256 = '07C256185D6EE3652E09FA55C0B673E2624B565E02C4B9091C79CA7D2F24EF51'
$wintunDllSha256 = 'E5DA8447DC2C320EDC0FC52FA01885C103DE8C118481F683643CACC3220DAFCE'

function Ensure-VerifiedDownload {
    param(
        [string]$Url,
        [string]$DestPath,
        [string]$ExpectedSha256
    )
    if (Test-Path -LiteralPath $DestPath) {
        $existing = (Get-FileHash -LiteralPath $DestPath -Algorithm SHA256).Hash
        if ($existing -eq $ExpectedSha256) {
            return
        }
        Remove-Item -LiteralPath $DestPath -Force
    }
    Write-Host "Downloading $Url ..."
    curl.exe -fsSL --retry 3 -o $DestPath $Url
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to download $Url"
    }
    $actual = (Get-FileHash -LiteralPath $DestPath -Algorithm SHA256).Hash
    if ($actual -ne $ExpectedSha256) {
        throw "SHA-256 mismatch for $DestPath (expected $ExpectedSha256, got $actual)"
    }
}

if (-not $SkipBuild) {
    Write-Host 'Building Flutter Windows release...'
    Push-Location $appDir
    try {
        flutter pub get
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        flutter build windows --release
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    } finally {
        Pop-Location
    }
}

if (-not (Test-Path -LiteralPath (Join-Path $releaseDir 'strata.exe'))) {
    throw "Windows release binary not found at $releaseDir\strata.exe"
}

New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

$singboxZip = Join-Path $CacheDir "sing-box-$singboxVersion-windows-amd64.zip"
$wintunZip = Join-Path $CacheDir "wintun-$wintunVersion.zip"

Ensure-VerifiedDownload -Url $singboxUrl -DestPath $singboxZip -ExpectedSha256 $singboxZipSha256
Ensure-VerifiedDownload -Url $wintunUrl -DestPath $wintunZip -ExpectedSha256 $wintunZipSha256

$singboxExtract = Join-Path $CacheDir "sing-box-$singboxVersion-windows-amd64"
$wintunExtract = Join-Path $CacheDir "wintun-$wintunVersion"
if (Test-Path -LiteralPath $singboxExtract) { Remove-Item -LiteralPath $singboxExtract -Recurse -Force }
if (Test-Path -LiteralPath $wintunExtract) { Remove-Item -LiteralPath $wintunExtract -Recurse -Force }

Expand-Archive -LiteralPath $singboxZip -DestinationPath $singboxExtract -Force
Expand-Archive -LiteralPath $wintunZip -DestinationPath $wintunExtract -Force

$singboxBinDir = Join-Path $singboxExtract "sing-box-$singboxVersion-windows-amd64"
$wintunDllSrc = Join-Path $wintunExtract 'wintun\bin\amd64\wintun.dll'

$actualWintun = (Get-FileHash -LiteralPath $wintunDllSrc -Algorithm SHA256).Hash
if ($actualWintun -ne $wintunDllSha256) {
    throw "wintun.dll SHA-256 mismatch (expected $wintunDllSha256, got $actualWintun)"
}

$coreTarget = Join-Path $releaseDir 'core'
New-Item -ItemType Directory -Force -Path $coreTarget | Out-Null
Copy-Item -LiteralPath (Join-Path $singboxBinDir 'sing-box.exe') -Destination $coreTarget -Force
Copy-Item -LiteralPath (Join-Path $singboxBinDir 'libcronet.dll') -Destination $coreTarget -Force
Copy-Item -LiteralPath $wintunDllSrc -Destination $coreTarget -Force
Copy-Item -LiteralPath (Join-Path $repoRoot 'LICENSE') -Destination $releaseDir -Force
Copy-Item -LiteralPath (Join-Path $repoRoot 'THIRD_PARTY_NOTICES.md') -Destination $releaseDir -Force

$bundledSingbox = Join-Path $coreTarget 'sing-box.exe'
& $bundledSingbox version
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

if (-not $SkipSmoke) {
    Write-Host 'Running Windows core smoke test against bundled sing-box.exe...'
    Push-Location (Join-Path $repoRoot 'scripts')
    try {
        dart pub get
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        $prev = $env:STRATA_SINGBOX_BIN
        $env:STRATA_SINGBOX_BIN = $bundledSingbox
        try {
            dart smoke_core.dart
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        } finally {
            $env:STRATA_SINGBOX_BIN = $prev
        }
    } finally {
        Pop-Location
    }
}

$zipOut = Join-Path $OutputDir 'strata-windows-x64.zip'
if (Test-Path -LiteralPath $zipOut) { Remove-Item -LiteralPath $zipOut -Force }
Compress-Archive -Path (Join-Path $releaseDir '*') -DestinationPath $zipOut -Force
Write-Host "Created portable archive: $zipOut"

# Verify critical bundled files inside the archive.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [System.IO.Compression.ZipFile]::OpenRead($zipOut)
try {
    $entries = $archive.Entries | ForEach-Object { $_.FullName -replace '\\', '/' }
    foreach ($required in @('strata.exe', 'core/sing-box.exe', 'core/libcronet.dll', 'core/wintun.dll', 'LICENSE', 'THIRD_PARTY_NOTICES.md')) {
        if ($entries -notcontains $required) {
            throw "Windows archive is missing required file: $required"
        }
    }
} finally {
    $archive.Dispose()
}

# Build Inno Setup installer when ISCC.exe is installed (e.g. GitHub windows-latest).
$iscc = Get-Command iscc.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -ErrorAction SilentlyContinue
if (-not $iscc) {
    $candidates = @(
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
        "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
    )
    $iscc = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}

if ($iscc) {
    Write-Host "Building Windows installer with $iscc ..."
    & $iscc "/O$OutputDir" (Join-Path $PSScriptRoot 'strata.iss')
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Host "Created installer: $(Join-Path $OutputDir 'strata-windows-x64-setup.exe')"
} else {
    Write-Host 'Inno Setup (ISCC.exe) not installed locally; skipped setup.exe build.'
}
