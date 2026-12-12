param(
    [Parameter(Mandatory = $true)][int]$VersionCode,
    [Parameter(Mandatory = $true)][string]$VersionName,
    [string]$Notes = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$apkDir = Join-Path $root 'build\app\outputs\flutter-apk'
$releaseDir = Join-Path $root 'server\releases'

$flutter = if (Get-Command flutter -ErrorAction SilentlyContinue) {
    'flutter'
} else {
    'D:\flutter\bin\flutter.bat'
}

Push-Location $root
try {
    & $flutter build apk --release --split-per-abi `
        --build-number $VersionCode --build-name $VersionName
} finally {
    Pop-Location
}

$abis = [ordered]@{
    'arm64-v8a'   = 'app-arm64-v8a-release.apk'
    'armeabi-v7a' = 'app-armeabi-v7a-release.apk'
    'x86_64'      = 'app-x86_64-release.apk'
}

# Flutter 分包 APK 的 versionCode = 构建号 * 1000 + ABI 序号。
$abiCodes = @{ 'armeabi-v7a' = 1; 'arm64-v8a' = 2; 'x86_64' = 4 }

New-Item -ItemType Directory -Force $releaseDir | Out-Null

$apks = [ordered]@{}
foreach ($abi in $abis.Keys) {
    $name = $abis[$abi]
    $src = Join-Path $apkDir $name
    if (-not (Test-Path $src)) {
        throw "找不到 $src，先确认 flutter build 成功。"
    }
    Copy-Item $src (Join-Path $releaseDir $name) -Force
    $file = Get-Item $src
    $apks[$abi] = [ordered]@{
        file         = $name
        version_code = ($VersionCode * 1000 + $abiCodes[$abi])
        size         = $file.Length
        sha256       = (Get-FileHash $src -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    Write-Host ("{0,-12} {1,10:N0} bytes  {2}" -f $abi, $file.Length, $apks[$abi].sha256)
}

$manifest = [ordered]@{
    version_code = $VersionCode
    version_name = $VersionName
    notes        = if ($Notes) { $Notes } else { "版本 $VersionName" }
    published_at = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    apks         = $apks
}

$json = $manifest | ConvertTo-Json -Depth 6
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText((Join-Path $releaseDir 'version.json'), $json, $utf8)

Write-Host ''
Write-Host "已生成 $releaseDir\version.json"
Write-Host '把发布目录同步到服务器（示例）：'
Write-Host '  scp -r server\releases\* <user>@<host>:/opt/accompany/server/releases/'