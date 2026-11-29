# 青匣：把内核打包成 qx-second-screen-core-<Version>-win-x64.zip，并生成 SHA256SUMS.txt。
# 用法：package-core.ps1 -OutDir <dir> -Version 0.3.6-1 [-Upstream v0.3.6]
# 前置：已 cargo build --release -p eternal-host；FFmpeg DLL 在 C:\ffmpeg\bin（或 -FfmpegBin）。
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutDir,
    [Parameter(Mandatory)][string]$Version,
    [string]$Upstream = 'v0.3.6',
    [string]$FfmpegBin = 'C:\ffmpeg\bin'
)
$ErrorActionPreference = 'Stop'

# 上游 release.yml 的固定值：按 tag 与资产 SHA-256 双重固定，字节不符即失败。
$VddTag    = '25.5.2'
$VddAsset  = 'Virtual.Display.Driver-v25.05.03-setup-x64.exe'
$VddSha256 = 'ca10b85babecfb636c85b3f04d2306968d4f940dd3dd35767f866207bfba846e'

$Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$HostExe = Join-Path $Root 'target\release\eternal-host.exe'
if (-not (Test-Path -LiteralPath $HostExe)) { throw "找不到 $HostExe，请先 cargo build --release -p eternal-host" }
if (-not (Test-Path -LiteralPath $FfmpegBin)) { throw "找不到 FFmpeg 目录 $FfmpegBin" }

New-Item -ItemType Directory -Force $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path
$Stage = Join-Path $OutDir 'stage'
if (Test-Path $Stage) { Remove-Item -Recurse -Force $Stage }
foreach ($d in '', 'driver', 'scripts', 'LICENSES') { New-Item -ItemType Directory -Force (Join-Path $Stage $d) | Out-Null }

function Get-WithRetry($uri, $out) {
    $waits = 10, 20, 30, 60
    for ($try = 1; ; $try++) {
        try { Invoke-WebRequest -Uri $uri -OutFile $out -UseBasicParsing; return }
        catch {
            $status = 0
            if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
            $transient = $status -eq 0 -or $status -eq 429 -or $status -ge 500
            if (-not $transient -or $try -gt $waits.Count) { throw }
            Write-Warning "下载 $uri 失败（第 $try 次）：$($_.Exception.Message)，$($waits[$try - 1]) 秒后重试"
            Start-Sleep -Seconds $waits[$try - 1]
        }
    }
}

# 1. 主程序与 FFmpeg DLL
Copy-Item -LiteralPath $HostExe -Destination (Join-Path $Stage 'qx-host.exe')
$dlls = @(Get-ChildItem -LiteralPath $FfmpegBin -Filter '*.dll' -File)
if ($dlls.Count -eq 0) { throw "$FfmpegBin 下没有 DLL" }
$dlls | Copy-Item -Destination $Stage

# 2. VDD 安装件（校验固定哈希）
$vddTmp = Join-Path $OutDir $VddAsset
Get-WithRetry "https://github.com/VirtualDrivers/Virtual-Display-Driver/releases/download/$VddTag/$VddAsset" $vddTmp
$hash = (Get-FileHash $vddTmp -Algorithm SHA256).Hash.ToLower()
Write-Host "VDD downloaded: $hash"
Write-Host "VDD pinned:     $VddSha256"
if ($hash -ne $VddSha256) { throw 'VDD 安装件哈希不符：上游字节已变，更新固定值前须重新审查驱动。' }
Move-Item -LiteralPath $vddTmp -Destination (Join-Path $Stage 'driver\vdd-setup-x64.exe')

# 3. 脚本：自有安装/卸载脚本 + 上游辅助脚本（计划任务与安装脚本会用到的全部 *.ps1）
Copy-Item (Join-Path $Root 'installer\qingxia\*.ps1') (Join-Path $Stage 'scripts')
Copy-Item (Join-Path $Root 'installer\scripts\*.ps1') (Join-Path $Stage 'scripts')
foreach ($need in 'install-driver.ps1', 'uninstall-driver.ps1', 'vdd-toggle.ps1', 'vdd-tasks-setup.ps1', 'vdd-tasks-remove.ps1', 'vdd-driver-verify.ps1', 'vdd-driver-repair.ps1', 'vdd-driver-remove.ps1', 'display-guard.ps1') {
    if (-not (Test-Path (Join-Path $Stage "scripts\$need"))) { throw "缺少脚本 $need" }
}

# 4. 许可证
Copy-Item (Join-Path $Root 'installer\qingxia\LICENSES\*') (Join-Path $Stage 'LICENSES')

# 5. manifest.json（相对路径用正斜杠，按字典序，便于对比）
$files = [ordered]@{}
Get-ChildItem -LiteralPath $Stage -Recurse -File | Sort-Object FullName | ForEach-Object {
    $rel = $_.FullName.Substring($Stage.Length + 1).Replace('\', '/')
    $files[$rel] = (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower()
}
$manifest = [ordered]@{ coreVersion = $Version; upstream = $Upstream; files = $files }
$json = $manifest | ConvertTo-Json -Depth 5
[System.IO.File]::WriteAllText((Join-Path $Stage 'manifest.json'), $json, [System.Text.UTF8Encoding]::new($false))

# 6. zip 与 SHA256SUMS.txt
$zipName = "qx-second-screen-core-$Version-win-x64.zip"
$zip = Join-Path $OutDir $zipName
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path (Join-Path $Stage '*') -DestinationPath $zip -CompressionLevel Optimal
$zipHash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
[System.IO.File]::WriteAllText((Join-Path $OutDir 'SHA256SUMS.txt'), "$zipHash  $zipName`n", [System.Text.UTF8Encoding]::new($false))
Remove-Item -Recurse -Force $Stage
Write-Host "已生成 $zip ($([math]::Round((Get-Item $zip).Length / 1MB, 1)) MB)，sha256 $zipHash"
