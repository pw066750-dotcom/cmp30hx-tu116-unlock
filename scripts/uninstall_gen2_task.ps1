# Remove only the scheduled task created by install_gen2_task.ps1. Does not undo current volatile Gen2 state (reboot resets it).
$ErrorActionPreference = 'Stop'
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Administrator required' }
$taskPath = '\CMP30HX\'
$taskName = 'CMP30HX-PCIeGen2-AutoStart'
if (Get-ScheduledTask -TaskName $taskName -TaskPath $taskPath -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask -TaskName $taskName -TaskPath $taskPath -Confirm:$false
    "Removed scheduled task $taskPath$taskName"
} else { 'Task not present' }
