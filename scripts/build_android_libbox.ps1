param(
    [string]$Target = 'android',
    [string]$SourceDir = (Join-Path $env:TEMP 'strata-sing-box-v1.14.7')
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } elseif ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
if (-not (Test-Path $sdk)) { throw "Android SDK not found: $sdk" }
$ndk = if ($env:ANDROID_NDK_HOME) {
    Get-Item $env:ANDROID_NDK_HOME -ErrorAction SilentlyContinue
} else {
    Get-ChildItem (Join-Path $sdk 'ndk') -Directory | Sort-Object Name -Descending | Select-Object -First 1
}
if (-not $ndk) { throw 'Install an Android NDK through Android Studio first.' }

$env:ANDROID_HOME = $sdk
$env:ANDROID_NDK_HOME = $ndk.FullName
$env:GOTOOLCHAIN = 'go1.26.11'

if (-not (Test-Path (Join-Path $SourceDir '.git'))) {
    git clone --depth 1 --branch v1.14.7 https://github.com/SagerNet/sing-box.git $SourceDir
    if ($LASTEXITCODE -ne 0) { throw 'sing-box clone failed' }
}
$tag = (git -C $SourceDir describe --tags --exact-match).Trim()
if ($tag -ne 'v1.14.7') { throw "Expected sing-box v1.14.7, found $tag" }

go install github.com/sagernet/gomobile/cmd/gomobile@v0.1.13
if ($LASTEXITCODE -ne 0) { throw 'gomobile install failed' }
go install github.com/sagernet/gomobile/cmd/gobind@v0.1.13
if ($LASTEXITCODE -ne 0) { throw 'gobind install failed' }
$goBin = (& go env GOBIN).Trim()
if (-not $goBin) { $goBin = Join-Path ((& go env GOPATH).Trim()) 'bin' }
$env:PATH = "$goBin;$env:PATH"
$aar = Join-Path $repoRoot 'app/android/app/libs/libbox.aar'
New-Item -ItemType Directory -Force (Split-Path $aar) | Out-Null
Push-Location $SourceDir
try {
    & (Join-Path $goBin 'gomobile.exe') bind -target $Target -androidapi 24 '-javapkg=io.nekohasekai' '-libname=box' '-ldflags=-checklinkname=0' '-tags=with_gvisor,with_quic,with_wireguard,with_utls,with_naive_outbound,with_clash_api,badlinkname,tfogo_checklinkname0' -o $aar ./experimental/libbox
    if ($LASTEXITCODE -ne 0) { throw 'libbox build failed' }
} finally {
    Pop-Location
}
Write-Host "Built $aar"
