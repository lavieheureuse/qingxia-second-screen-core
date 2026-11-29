# 青匣副屏：驱动 / 计划任务 / 防火墙安装脚本（替代上游 Inno Setup 安装器）。
# 必须以管理员运行（轻匣插件用 Start-Process -Verb RunAs 启动）。
# 目录布局：<CoreDir>\qx-host.exe、<CoreDir>\driver\vdd-setup-x64.exe、<CoreDir>\scripts\*.ps1
# 步骤与顺序对应 installer/EternalMonitor.iss 的 [Run] 段与 [Code] 过程。
# 结果写入 -ResultFile（UTF-8 JSON）：{ok, driverInstalled, tasksRegistered, firewall, error}
# 退出码：0 成功，1 失败。
#
# 安全：计划任务以 SYSTEM 运行 vdd-toggle.ps1，而 CoreDir 位于用户可写目录。因此把辅助脚本复制到
# %ProgramData%\Qingxia\SecondScreen\scripts（ACL 受保护：仅 SYSTEM/管理员可写，用户只读执行），
# 计划任务只执行这份副本。驱动归属标记也存放在该目录，不随内核更新丢失。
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
$OwnScripts    = @('install-driver.ps1', 'uninstall-driver.ps1')

$ProgramDataRoot = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'Qingxia'
$DataDir         = Join-Path $ProgramDataRoot 'SecondScreen'
$DataScripts     = Join-Path $DataDir 'scripts'
$Marker          = Join-Path $DataDir 'driver\installed-by-eternalmonitor.txt'
$ScriptsDir      = $PSScriptRoot   # 复制成功后改为 $DataScripts

$state = [ordered]@{
    ok = $false; driverInstalled = $false; tasksRegistered = $false; firewall = $false; error = $null
}
$script:firstError = $null
$script:driverFailed = $false

function Write-Result {
    $dir = Split-Path -Parent $ResultFile
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $json = $state | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($ResultFile, $json, (New-Object Text.UTF8Encoding($false)))
}

# 记录第一个致命错误并继续后续步骤（上游在驱动失败后仍会注册任务、关闭设备、检查显示布局）。
function Invoke-Step([scriptblock]$Body) {
    try { & $Body } catch {
        if (-not $script:firstError) { $script:firstError = $_.Exception.Message }
        Write-Output ('步骤失败：' + $_.Exception.Message)
    }
}

# 对应 [Code] IsWindows11：Windows 10 上驱动校验/修复失败不致命（宿主会退回镜像模式）。
function Test-Windows11 {
    try { return ([int](Get-CimInstance Win32_OperatingSystem).BuildNumber -ge 22000) } catch { return $true }
}

# 对应 FailVddStep：Win11 失败即记录，Win10 仅提示后继续。
function Fail-VddStep([string]$Message) {
    if (-not (Test-Windows11)) {
        Write-Output "Windows 10：虚拟显示驱动步骤失败，继续安装：$Message"
        return
    }
    $script:driverFailed = $true
    throw $Message
}

# 对应 ReadVddRegistration：64 位视图优先，其次 32 位视图。
function Get-VddRegistration {
    Get-ItemProperty $VddRegKeys -ErrorAction SilentlyContinue |
        Where-Object { $_.InstallLocation -and $_.DisplayVersion } | Select-Object -First 1
}

function Invoke-Script([string]$Name, [string[]]$ScriptArgs) {
    $path = Join-Path $ScriptsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { throw "缺少脚本文件：$Name" }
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

# 受保护目录：关闭继承；SYSTEM、Administrators 完全控制；Users 只读+执行；所有者为 Administrators。
function Set-ProtectedAcl([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "拒绝使用重解析点目录：$Path" }
    $system = New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
    $admins = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
    $users  = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')
    $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
    $none = [Security.AccessControl.PropagationFlags]::None
    $allow = [Security.AccessControl.AccessControlType]::Allow
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetOwner($admins)
    $acl.SetAccessRuleProtection($true, $false)
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($system, 'FullControl', $inherit, $none, $allow)))
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($admins, 'FullControl', $inherit, $none, $allow)))
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($users, 'ReadAndExecute', $inherit, $none, $allow)))
    Set-Acl -LiteralPath $Path -AclObject $acl
}

# 联接点安全的删除：rd /s /q 不会跟随联接点；Remove-Item -Recurse 在 PS 5.1 中会。
function Remove-TreeSafe([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return }
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        # 只删链接本身
        if ($item.PSIsContainer) { [IO.Directory]::Delete($Path) } else { [IO.File]::Delete($Path) }
    } elseif ($item.PSIsContainer) {
        $cmd = Join-Path $env:SystemRoot 'System32\cmd.exe'
        & $cmd /c rd /s /q "`"$Path`"" | Out-Null
    } else {
        [IO.File]::Delete($Path)
    }
    if (Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue) { throw "无法删除：$Path" }
}

# 目录是“我们的”：不是重解析点，所有者为 Administrators/SYSTEM，且 DACL 已受保护（不继承）。
function Test-OwnedProtected([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item -or -not $item.PSIsContainer) { return $false }
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    $acl = Get-Acl -LiteralPath $Path
    $owner = $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    return (($owner -eq 'S-1-5-32-544' -or $owner -eq 'S-1-5-18') -and $acl.AreAccessRulesProtected)
}

# 创建受保护目录：不用 -Force（已存在则失败，不会沿用别人抢先创建的目录），建好立即施加 ACL。
function New-ProtectedDir([string]$Path) {
    New-Item -ItemType Directory -Path $Path | Out-Null
    Set-ProtectedAcl $Path
    if (-not (Test-OwnedProtected $Path)) { throw "受保护目录创建后校验失败：$Path" }
}

# 创建/重置 ProgramData 目录并复制辅助脚本。
# 已存在但不是“我们的”（所有者非管理员/SYSTEM 或 DACL 未受保护）：整个删除后重建，不沿用其中的归属标记。
# 已存在且是我们的：保留归属标记，旧脚本用联接点安全的方式清空。
function Initialize-DataDir {
    $savedMarker = $null
    if ((Test-Path -LiteralPath $ProgramDataRoot) -and -not (Test-OwnedProtected $ProgramDataRoot)) {
        Remove-TreeSafe $ProgramDataRoot
    }
    if (-not (Test-Path -LiteralPath $ProgramDataRoot)) { New-ProtectedDir $ProgramDataRoot }
    if ((Test-Path -LiteralPath $DataDir) -and -not (Test-OwnedProtected $DataDir)) {
        Remove-TreeSafe $DataDir
    }
    if (Test-Path -LiteralPath $DataDir) {
        $markerItem = Get-Item -LiteralPath $Marker -Force -ErrorAction SilentlyContinue
        if ($markerItem -and -not $markerItem.PSIsContainer -and -not ($markerItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $savedMarker = [IO.File]::ReadAllText($Marker)
        }
        foreach ($child in Get-ChildItem -LiteralPath $DataDir -Force) { Remove-TreeSafe $child.FullName }
    } else {
        New-ProtectedDir $DataDir
    }
    New-Item -ItemType Directory -Path $DataScripts | Out-Null
    New-Item -ItemType Directory -Path (Split-Path -Parent $Marker) | Out-Null
    if ($null -ne $savedMarker) { [IO.File]::WriteAllText($Marker, $savedMarker) }
    foreach ($file in Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' -File) {
        if ($OwnScripts -contains $file.Name) { continue }
        Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $DataScripts $file.Name) -Force
    }
}

# 注册计划任务前的复核：SecondScreen、scripts、vdd-toggle.ps1 都不是重解析点，且 SecondScreen 由管理员/SYSTEM 拥有。
function Assert-DataDirIntact {
    foreach ($path in @($DataDir, $DataScripts, (Join-Path $DataScripts 'vdd-toggle.ps1'))) {
        $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if (-not $item) { throw "受保护的脚本目录不完整：$path" }
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "受保护的脚本目录被替换为重解析点：$path" }
    }
    if (-not (Test-OwnedProtected $DataDir)) { throw '受保护的脚本目录所有者或权限异常。' }
}

$dataReady = $false
$layoutFile = $null
$taskMarker = $null
try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $isAdmin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { throw '需要管理员权限运行此脚本。' }

    $CoreDir  = (Resolve-Path -LiteralPath $CoreDir).ProviderPath.TrimEnd('\')
    $hostExe    = Join-Path $CoreDir 'qx-host.exe'
    $vddSetup = Join-Path $CoreDir 'driver\vdd-setup-x64.exe'

    # 0. 受保护的 ProgramData 目录与脚本副本；之后所有辅助脚本都从副本运行。
    Invoke-Step {
        Initialize-DataDir
        $script:ScriptsDir = $DataScripts
        $script:dataReady = $true
    }
    $layoutFile = Join-Path $DataDir 'display-layout.json'
    $taskMarker = Join-Path $DataDir 'vdd-tasks-verified'

    # 1. 保存当前显示布局（上游忽略其退出码）。
    Invoke-Step { [void](Invoke-Script 'display-guard.ps1' @('-Action', 'save', '-Path', $layoutFile)) }

    # 2. 仅当驱动不存在时安装（NeedsVddInstall），并登记“由我们安装”（RecordVddOwnership）。
    Invoke-Step {
        $registration = Get-VddRegistration
        if ($registration) {
            Write-Output "保留已有的 Virtual Display Driver：$($registration.DisplayVersion)"
            return
        }
        if (-not (Test-Path -LiteralPath $vddSetup)) { $script:driverFailed = $true; throw "缺少驱动安装程序：$vddSetup" }
        # 不用 -Wait：PS 5.1 的 -Wait 会等整个进程树，安装程序若留下子进程会一直挂起。
        $p = Start-Process -FilePath $vddSetup -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -PassThru
        if (-not $p.WaitForExit(600000)) { $script:driverFailed = $true; throw 'Virtual Display Driver 安装程序超过 10 分钟仍未结束。' }
        Write-Output "vdd-setup-x64.exe 退出码 $($p.ExitCode)"
        $registration = Get-VddRegistration
        if (-not $registration) { $script:driverFailed = $true; throw 'Virtual Display Driver 安装后未在系统中登记。' }
        $uninstaller = Join-Path $registration.InstallLocation 'unins000.exe'
        if (-not (Test-Path -LiteralPath $uninstaller)) { $script:driverFailed = $true; throw 'Virtual Display Driver 安装后缺少其卸载程序。' }
        # 登记一出现就写归属标记（先于校验），校验失败也不会让我们装的驱动失去标记。
        # 格式必须与 vdd-driver-remove.ps1 / vdd-driver-repair.ps1 比对的完全一致：卸载程序路径、CRLF、版本号。
        try {
            [IO.File]::WriteAllText($Marker, $uninstaller + "`r`n" + $registration.DisplayVersion)
        } catch {
            $script:driverFailed = $true
            throw '无法记录虚拟显示驱动由本程序安装的标记。'
        }
        Test-VddDriver
    }

    # 3. 修复已保留但损坏的驱动（PrepareVddTasks / RepairVddDriver）。
    #    仅当驱动是我们安装的才会改动；他人安装的驱动保持不动。驱动安装已失败则跳过（同上游）。
    $failedBeforeTasks = [bool]$script:driverFailed
    if (-not $failedBeforeTasks) {
        Invoke-Step {
            $code = Invoke-Script 'vdd-driver-repair.ps1' @('-Marker', $Marker)
            if ($code -ne 0) {
                switch ($code) {
                    10 { $msg = '虚拟显示驱动由其他程序安装，且其所有显示器都无法工作。本程序不会改动他人的驱动。请在对应程序中修复，或在 Windows 设置 > 应用 > 已安装的应用 中卸载“Virtual Display Driver”后重试。' }
                    11 { $msg = '虚拟显示驱动文件缺失。请在 Windows 设置 > 应用 > 已安装的应用 中卸载“Virtual Display Driver”后重试。' }
                    default { $msg = '无法修复虚拟显示驱动。请重启电脑后重试；若仍失败，请在 Windows 设置 > 应用 > 已安装的应用 中卸载“Virtual Display Driver”后重试。' }
                }
                Fail-VddStep $msg
            }
        }
    }
    $failedBeforeTasks = [bool]$script:driverFailed

    # 4. 注册计划任务（FinishVddTasks：先试一次，未读回验证则重试一次）。任务执行的是 ProgramData 中的副本。
    Invoke-Step {
        if (-not $dataReady) { throw '受保护的脚本目录未就绪，无法注册计划任务。' }
        Assert-DataDirIntact
        $taskArgs = @('-TaskNamePrefix', $TaskPrefix, '-ResultMarker', $taskMarker)
        [void](Invoke-Script 'vdd-tasks-setup.ps1' $taskArgs)
        if (-not (Test-Path -LiteralPath $taskMarker)) {
            Write-Output '计划任务注册未通过验证，重试一次。'
            [void](Invoke-Script 'vdd-tasks-setup.ps1' $taskArgs)
        }
        $state.tasksRegistered = Test-Path -LiteralPath $taskMarker
        Remove-Item -LiteralPath $taskMarker -Force -ErrorAction SilentlyContinue
        if (-not $state.tasksRegistered) { throw '虚拟显示计划任务注册失败，未能通过读回验证。' }
    }

    # 5. 再次校验驱动绑定（FinishVddTasks 末尾的 VerifyVddDriver；驱动此前已失败则跳过）。
    if (-not $failedBeforeTasks) { Invoke-Step { Test-VddDriver } }

    # 6. 防火墙：先删旧规则，再添加入站 UDP 允许规则。
    Invoke-Step {
        [void](& $NetshExe advfirewall firewall delete rule "name=$FirewallRule")
        [void](& $NetshExe advfirewall firewall delete rule name=all dir=in "program=$hostExe")
        $out = & $NetshExe advfirewall firewall add rule "name=$FirewallRule" dir=in action=allow "program=$hostExe" protocol=UDP profile=domain,private,public enable=yes
        if ($LASTEXITCODE -ne 0) { throw "添加防火墙规则失败（netsh 退出码 $LASTEXITCODE）：$out" }
        $state.firewall = $true
    }
} catch {
    if (-not $script:firstError) { $script:firstError = '安装失败：' + $_.Exception.Message }
} finally {
    # 无论成败都执行：关闭虚拟显示设备（停止旧切换可能让它保持启用）、检查显示布局，然后写结果。
    try { [void](Invoke-Script 'vdd-toggle.ps1' @('-Action', 'disable')) } catch {}
    if ($layoutFile) { try { [void](Invoke-Script 'display-guard.ps1' @('-Action', 'check', '-Path', $layoutFile)) } catch {} }
    try { $state.driverInstalled = [bool](Get-VddRegistration) } catch {}
    $state.error = $script:firstError
    $state.ok = (-not $script:firstError)
    try { Write-Result } catch {}
    if ($state.ok) { exit 0 } else { exit 1 }
}
