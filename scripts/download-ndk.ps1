# 从腾讯云镜像分段并行下载 Android NDK r28c，并安装到本机 Android SDK。
# 仅当 AGP 9 需要 NDK、而 dl.google.com 下载失败时使用。
$ErrorActionPreference = 'Stop'

$url = 'https://dl.google.com/android/repository/android-ndk-r28c-windows.zip'
$total = 748118221
$parts = 12
$dir = 'D:\ndk_install'
$dest = Join-Path $env:LOCALAPPDATA 'Android\Sdk\ndk\28.2.13676358'

New-Item -ItemType Directory -Force $dir | Out-Null
$chunk = [math]::Ceiling($total / $parts)

$running = @()
for ($i = 0; $i -lt $parts; $i++) {
    $start = $i * $chunk
    $end = [math]::Min($start + $chunk - 1, $total - 1)
    $expected = $end - $start + 1
    $out = Join-Path $dir ('part{0:D2}.bin' -f $i)

    if ((Test-Path $out) -and ((Get-Item $out).Length -eq $expected)) {
        Write-Host "part $i already complete"
        continue
    }

    Write-Host "part $i : bytes $start-$end"
    $argList = @(
        '-s', '-L', '--fail', '--retry', '5', '--retry-delay', '2',
        '-4', '--http1.1', '--tlsv1.2',
        '--max-time', '3600',
        '-r', "$start-$end",
        '-o', $out,
        $url
    )
    $proc = Start-Process -FilePath 'curl.exe' -ArgumentList $argList -NoNewWindow -PassThru
    $running += [pscustomobject]@{ Proc = $proc; Out = $out; Expected = $expected; Index = $i }
}

foreach ($item in $running) {
    $item.Proc.WaitForExit()
    if (-not (Test-Path $item.Out)) { throw "part $($item.Index) missing" }
    $len = (Get-Item $item.Out).Length
    if ($len -ne $item.Expected) {
        throw "part $($item.Index) size $len != expected $($item.Expected)"
    }
    Write-Host "part $($item.Index) ok ($([math]::Round($len / 1MB, 1)) MB)"
}

$full = Join-Path $dir 'android-ndk-r28c-windows.zip'
$files = @()
for ($i = 0; $i -lt $parts; $i++) {
    $files += (Join-Path $dir ('part{0:D2}.bin' -f $i))
}
$fullLen = (Get-Item $files[0]).Length
$mergeList = $files -join '+'
cmd /c "copy /b $mergeList `"$full`"" | Out-Null
Write-Host "merged: $([math]::Round((Get-Item $full).Length / 1MB, 1)) MB"

$extract = Join-Path $dir 'extract'
if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
New-Item -ItemType Directory -Force $extract | Out-Null
tar -xf $full -C $extract
$src = Join-Path $extract 'android-ndk-r28c'
if (-not (Test-Path $src)) { throw "extracted folder not found: $src" }

if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
New-Item -ItemType Directory -Force (Split-Path -Parent $dest) | Out-Null
Move-Item $src $dest

$props = Join-Path $dest 'source.properties'
if (-not (Test-Path $props)) { throw "NDK installed but source.properties missing" }
Write-Host "NDK installed at $dest"
Get-Content $props