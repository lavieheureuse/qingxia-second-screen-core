# Removes the EternalMonitor virtual-display scheduled tasks and DISABLES the device before the
# driver is uninstalled. Run elevated on uninstall.
#
# We disable (not enable) the device here so that if the subsequent driver uninstall step fails
# partway, the VDD can't be left behind as a phantom monitor. If the driver uninstall succeeds the
# device disappears anyway.
#
# -TaskNamePrefix must match the one given to vdd-tasks-setup.ps1 (default: upstream's).

param(
    [ValidatePattern('^[A-Za-z0-9 -]+$')]
    [string]$TaskNamePrefix = 'EternalMonitor VDD'
)
$ErrorActionPreference = 'SilentlyContinue'

foreach ($task in "$TaskNamePrefix Enable", "$TaskNamePrefix Disable") {
    Unregister-ScheduledTask -TaskName $task -Confirm:$false
}

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'vdd-toggle.ps1') -Action disable
if ($LASTEXITCODE -ne 0) { throw 'The virtual display could not be disabled before uninstall.' }
