# 青匣副屏：驱动 / 计划任务 / 防火墙安装脚本（替代上游 Inno Setup 安装器）。
# 必须以管理员运行（轻匣插件用 Start-Process -Verb RunAs 启动）。
# 目录布局：<CoreDir>\qx-host.exe、<CoreDir>\driver\vdd-setup-x64.exe、<CoreDir>\scripts\*.ps1
# 步骤与顺序对应 installer/EternalMonitor.iss 的 [Run] 段与 [Code] 过程。
# 结果写入 -ResultFile（UTF-8 JSON）：{ok, driverInstalled, tasksRegistered, firewall, error}
# 退出码：0 成功，1 失败。
param(
    [Parameter(Mandatory = $true)][string]$CoreDir,
    [Parameter(Mandatory = $true)][string]$ResultFile
)

$ErrorActionPreference = 'Stop'

$TaskPrefix   = 'Qingxia SecondScreen VDD'
$FirewallRule = 'Qingxia SecondScreen Host UDP'
$VddRegKeys   = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\VirtualDisplayDriver_is1',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\VirtualDisplayDriver_is1'
)
$PowerShellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$NetshExe      = Join-Path $env:SystemRoot 'System32\netsh.exe'
$ScriptsDir    = $PSScriptRoot

$state = [ordered]@{
    ok = $false; driverInstalled = $false; tasksRegistered = $false; firewall = $false; error = $null
}

function Write-Result {
    $dir = Split-Path -Parent $ResultFile
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $json = $state | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($ResultFile, $json, (New-Object Text.UTF8Encoding($false)))
}

function Stop-Install([string]$Message) {
    $state.ok = $false
    $state.error = $Message
    Write-Result
    exit 1
}

# 对应 [Code] IsWindows11：Windows 10 上驱动校验/修复失败不致命（宿主会退回镜像模式）。
function Test-Windows11 {
    try { return ([int](Get-CimInstance Win32_OperatingSystem).BuildNumber -ge 22000) } catch { return $true }
}

# 对应 FailVddStep：Win11 失败即终止，Win10 仅记录后继续。
function Fail-VddStep([string]$Message) {
    if (-not (Test-Windows11)) {
        Write-Output "Windows 10：虚拟显示驱动步骤失败，继续安装：$Message"
        return
    }
    Stop-Install $Message
}

# 对应 ReadVddRegistration：64 位视图优先，其次 32 位视图。
function Get-VddRegistration {
    Get-ItemProperty $VddRegKeys -ErrorAction SilentlyContinue |
        Where-Object { $_.InstallLocation -and $_.DisplayVersion } | Select-Object -First 1
}

function Invoke-Script([string]$Name, [string[]]$ScriptArgs) {
    $path = Join-Path $ScriptsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { Stop-Install "缺少脚本文件：$Name" }
    & $PowerShellExe -NoProfile -ExecutionPolicy Bypass -File $path @ScriptArgs | Out-Host
    return $LASTEXITCODE
}

# 对应 VerifyVddDriver。
function Test-VddDriver {
    $code = Invoke-Script 'vdd-driver-verify.ps1' @()
    if ($code -ne 0) {
        Fail-VddStep 'Windows 未能完成虚拟显示驱动的安装。请在已登录的 Windows 桌面会话中重试，并在弹出的驱动发布者提示中点击“安装”。如果驱动已存在，请先修复后再试。'
    }
}

try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $isAdmin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { Stop-Install '需要管理员权限运行此脚本。' }

    $CoreDir    = (Resolve-Path -LiteralPath $CoreDir).ProviderPath.TrimEnd('\')
    $hostExe    = Join-Path $CoreDir 'qx-host.exe'
    $vddSetup   = Join-Path $CoreDir 'driver\vdd-setup-x64.exe'
    $marker     = Join-Path $CoreDir 'driver\installed-by-eternalmonitor.txt'
    $layoutFile = Join-Path ([IO.Path]::GetTempPath()) ('qx-display-layout-' + [guid]::NewGuid().ToString('N') + '.json')
    $taskMarker = Join-Path ([IO.Path]::GetTempPath()) ('qx-vdd-tasks-' + [guid]::NewGuid().ToString('N'))

    # 1. 保存当前显示布局（上游忽略其退出码）。
    [void](Invoke-Script 'display-guard.ps1' @('-Action', 'save', '-Path', $layoutFile))

    # 2. 仅当驱动不存在时安装（NeedsVddInstall），并登记“由我们安装”（RecordVddOwnership）。
    $registration = Get-VddRegistration
    if ($registration) {
        Write-Output "保留已有的 Virtual Display Driver：$($registration.DisplayVersion)"
    } else {
        if (-not (Test-Path -LiteralPath $vddSetup)) { Stop-Install "缺少驱动安装程序：$vddSetup" }
        $p = Start-Process -FilePath $vddSetup -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -Wait -PassThru
        Write-Output "vdd-setup-x64.exe 退出码 $($p.ExitCode)"
        Test-VddDriver
        $registration = Get-VddRegistration
        if (-not $registration) { Stop-Install 'Virtual Display Driver 安装后未在系统中登记。' }
        $uninstaller = Join-Path $registration.InstallLocation 'unins000.exe'
        if (-not (Test-Path -LiteralPath $uninstaller)) { Stop-Install 'Virtual Display Driver 安装后缺少其卸载程序。' }
        # 格式必须与 vdd-driver-remove.ps1 / vdd-driver-repair.ps1 比对的完全一致：卸载程序路径、CRLF、版本号。
        try {
            [IO.File]::WriteAllText($marker, $uninstaller + "`r`n" + $registration.DisplayVersion)
        } catch {
            Stop-Install '无法记录虚拟显示驱动由本程序安装的标记。'
        }
    }

    # 3. 修复已保留但损坏的驱动（PrepareVddTasks / RepairVddDriver）。
    #    仅当驱动是我们安装的才会改动；他人安装的驱动保持不动。
    $code = Invoke-Script 'vdd-driver-repair.ps1' @()
    if ($code -ne 0) {
        switch ($code) {
            10 { $msg = '虚拟显示驱动由其他程序安装，且其所有显示器都无法工作。本程序不会改动他人的驱动。请在对应程序中修复，或在 Windows 设置 > 应用 > 已安装的应用 中卸载“Virtual Display Driver”后重试。' }
            11 { $msg = '虚拟显示驱动文件缺失。请在 Windows 设置 > 应用 > 已安装的应用 中卸载“Virtual Display Driver”后重试。' }
            default { $msg = '无法修复虚拟显示驱动。请重启电脑后重试；若仍失败，请在 Windows 设置 > 应用 > 已安装的应用 中卸载“Virtual Display Driver”后重试。' }
        }
        Fail-VddStep $msg
    }
    $state.driverInstalled = [bool](Get-VddRegistration)

    # 4. 注册计划任务（FinishVddTasks：先试一次，未读回验证则重试一次）。
    $taskArgs = @('-TaskNamePrefix', $TaskPrefix, '-ResultMarker', $taskMarker)
    [void](Invoke-Script 'vdd-tasks-setup.ps1' $taskArgs)
    if (-not (Test-Path -LiteralPath $taskMarker)) {
        Write-Output '计划任务注册未通过验证，重试一次。'
        [void](Invoke-Script 'vdd-tasks-setup.ps1' $taskArgs)
    }
    $state.tasksRegistered = Test-Path -LiteralPath $taskMarker
    Remove-Item -LiteralPath $taskMarker -Force -ErrorAction SilentlyContinue
    # 停止旧的切换可能让设备保持启用：注册尝试之后无论成败都关闭一次。
    [void](Invoke-Script 'vdd-toggle.ps1' @('-Action', 'disable'))
    if (-not $state.tasksRegistered) { Stop-Install '虚拟显示计划任务注册失败，未能通过读回验证。' }

    # 再次校验驱动绑定（FinishVddTasks 末尾的 VerifyVddDriver）。
    Test-VddDriver

    # 5. 防火墙：先删旧规则，再添加入站 UDP 允许规则。
    [void](& $NetshExe advfirewall firewall delete rule "name=$FirewallRule")
    [void](& $NetshExe advfirewall firewall delete rule name=all dir=in "program=$hostExe")
    $out = & $NetshExe advfirewall firewall add rule "name=$FirewallRule" dir=in action=allow "program=$hostExe" protocol=UDP profile=domain,private,public enable=yes
    if ($LASTEXITCODE -ne 0) { Stop-Install "添加防火墙规则失败（netsh 退出码 $LASTEXITCODE）：$out" }
    $state.firewall = $true

    # 6. 检查显示布局是否被驱动安装改变（上游忽略其退出码）。
    [void](Invoke-Script 'display-guard.ps1' @('-Action', 'check', '-Path', $layoutFile))

    $state.ok = $true
    Write-Result
    exit 0
} catch {
    Stop-Install ('安装失败：' + $_.Exception.Message)
}
