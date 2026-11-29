# 青匣副屏：驱动 / 计划任务 / 防火墙卸载脚本（对应 installer/EternalMonitor.iss 的 [UninstallRun] 段）。
# 必须以管理员运行。结果写入 -ResultFile（UTF-8 JSON）：{ok, error}。退出码：0 成功，1 失败。
# 各步骤相互独立，某一步失败不影响其余步骤；错误汇总后一并报告。
param(
    [Parameter(Mandatory = $true)][string]$CoreDir,
    [Parameter(Mandatory = $true)][string]$ResultFile
)

$ErrorActionPreference = 'Stop'

$TaskPrefix    = 'Qingxia SecondScreen VDD'
$FirewallRule  = 'Qingxia SecondScreen Host UDP'
$PowerShellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$NetshExe      = Join-Path $env:SystemRoot 'System32\netsh.exe'
$DataDir        = Join-Path (Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'Qingxia') 'SecondScreen'
$Marker         = Join-Path $DataDir 'driver\installed-by-eternalmonitor.txt'
$errors = New-Object System.Collections.Generic.List[string]

# 联接点安全的删除：rd /s /q 不会跟随联接点；Remove-Item -Recurse 在 PS 5.1 中会。
function Remove-TreeSafe([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return }
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        if ($item.PSIsContainer) { [IO.Directory]::Delete($Path) } else { [IO.File]::Delete($Path) }
    } elseif ($item.PSIsContainer) {
        $cmd = Join-Path $env:SystemRoot 'System32\cmd.exe'
        & $cmd /c rd /s /q "`"$Path`"" | Out-Null
    } else {
        [IO.File]::Delete($Path)
    }
    if (Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue) { throw "无法删除：$Path" }
}

function Write-Result([bool]$Ok, $Message) {
    $dir = Split-Path -Parent $ResultFile
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $json = ([ordered]@{ ok = $Ok; error = $Message } | ConvertTo-Json -Compress)
    [IO.File]::WriteAllText($ResultFile, $json, (New-Object Text.UTF8Encoding($false)))
}

try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $isAdmin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { Write-Result $false '需要管理员权限运行此脚本。'; exit 1 }

    $CoreDir = (Resolve-Path -LiteralPath $CoreDir).ProviderPath.TrimEnd('\')
    $hostExe = Join-Path $CoreDir 'qx-host.exe'

    # 1. 删除计划任务，并关闭虚拟显示设备（避免驱动卸载中途失败时残留幽灵显示器）。
    & $PowerShellExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'vdd-tasks-remove.ps1') -TaskNamePrefix $TaskPrefix
    $tasksOk = ($LASTEXITCODE -eq 0)
    if (-not $tasksOk) { $errors.Add("删除计划任务或关闭虚拟显示失败（退出码 $LASTEXITCODE）。") }
    # 脚本退出码不反映任务是否真的删掉：读回确认两个任务都已不存在。
    foreach ($taskName in "$TaskPrefix Enable", "$TaskPrefix Disable") {
        if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
            $tasksOk = $false
            $errors.Add("计划任务仍然存在：$taskName")
        }
    }

    # 2. 删除防火墙规则。
    [void](& $NetshExe advfirewall firewall delete rule "name=$FirewallRule")
    [void](& $NetshExe advfirewall firewall delete rule name=all dir=in "program=$hostExe")

    # 3. 仅移除登记为由我们安装的驱动（标记文件由 install-driver.ps1 写入，vdd-driver-remove.ps1 校验）。
    & $PowerShellExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'vdd-driver-remove.ps1') -Marker $Marker
    $driverExit = $LASTEXITCODE
    if ($driverExit -ne 0) { $errors.Add("移除虚拟显示驱动失败（退出码 $LASTEXITCODE）。") }

    # 4. 仅当计划任务已确认删除且驱动步骤成功时才删除 ProgramData 目录（联接点安全的删除）。
    #    任务删除失败时保留目录：SYSTEM 任务仍指向其中的脚本，不能让它落到用户可重建的路径上。
    $driverOk = ($driverExit -eq 0)
    if ($tasksOk -and $driverOk -and (Test-Path -LiteralPath $DataDir)) {
        Remove-TreeSafe $DataDir
        $parent = Split-Path -Parent $DataDir
        if ((Test-Path -LiteralPath $parent) -and -not (Get-ChildItem -LiteralPath $parent -Force)) { Remove-TreeSafe $parent }
    }
} catch {
    $errors.Add('卸载失败：' + $_.Exception.Message)
}

if ($errors.Count -gt 0) { Write-Result $false ($errors -join ' '); exit 1 }
Write-Result $true $null
exit 0
