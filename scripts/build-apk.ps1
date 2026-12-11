$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

$env:Path = 'D:\flutter\bin;' + $env:Path
$env:ANDROID_HOME = Join-Path $env:LOCALAPPDATA 'Android\Sdk'
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME

Push-Location (Join-Path $root 'android')
try {
    .\gradlew.bat assembleDebug `
        --project-cache-dir="$root\.gradle-build" `
        --init-script mirrors.init.gradle.kts `
        --console=plain
} finally {
    Pop-Location
}

$apk = Join-Path $root 'build\app\outputs\apk\debug\app-debug.apk'
if (Test-Path $apk) {
    Write-Host "APK: $apk"
} else {
    Write-Warning "构建结束但没找到 $apk，检查 Gradle 输出路径。"
}