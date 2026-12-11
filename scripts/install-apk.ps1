$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'

$candidates = @(
    (Join-Path $root 'build\app\outputs\apk\debug\app-debug.apk'),
    (Join-Path $root 'build\app\outputs\flutter-apk\app-debug.apk')
)
$apk = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $apk) {
    throw "找不到 APK。先运行 scripts\build-apk.ps1。"
}

& $adb devices
& $adb reverse tcp:8787 tcp:8787
& $adb install -r $apk
Write-Host "已安装。App 内服务器地址填 http://127.0.0.1:8787"