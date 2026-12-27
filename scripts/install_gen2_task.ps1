# Install a SYSTEM startup task: after the v8 EFI unlock, auto-FLR a Code 43
# device, wait for nvidia-smi, then re-apply the volatile 30HX Gen2 state.
$ErrorActionPreference = 'Stop'
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Administrator required' }
$root = Split-Path -Parent $PSScriptRoot
$taskPath = '\CMP30HX\'
$taskName = 'CMP30HX-PCIeGen2-AutoStart'
$autoscript = Join-Path $root 'scripts\gen2_autostart.ps1'
$childscript = Join-Path $root 'scripts\gen2_30hx.ps1'
if (-not (Test-Path $autoscript) -or -not (Test-Path $childscript)) { throw 'required scripts missing' }
New-Item -ItemType Directory -Force -Path (Join-Path $root 'logs'),(Join-Path $root 'backups\scheduled-tasks') | Out-Null

# Back up any existing task with the same name before replacing it.
$existing = Get-ScheduledTask -TaskName $taskName -TaskPath $taskPath -ErrorAction SilentlyContinue
if ($existing) {
    $bak = Join-Path $root 'backups\scheduled-tasks\CMP30HX-PCIeGen2-AutoStart.previous.xml'
    Export-ScheduledTask -TaskName $taskName -TaskPath $taskPath | Set-Content -LiteralPath $bak -Encoding UTF8
}

$action = New-ScheduledTaskAction -Execute (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe') `
    -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $autoscript)
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 10) -MultipleInstances IgnoreNew
$desc = 'CMP 30HX full-boot autostart: after v8 EFI fuse unlock, detect Code 43 -> runtime PCIe FLR + PnP restart -> wait nvidia-smi -> re-apply volatile Gen2 x16. Uses temporary inpoutx64+WinRing0; no VBIOS/fuse writes. Uninstall with scripts\uninstall_gen2_task.ps1.'
Register-ScheduledTask -TaskName $taskName -TaskPath $taskPath -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description $desc -Force | Out-Null
Export-ScheduledTask -TaskName $taskName -TaskPath $taskPath | Set-Content -LiteralPath (Join-Path $root 'backups\scheduled-tasks\CMP30HX-PCIeGen2-AutoStart.installed.xml') -Encoding UTF8
Get-ScheduledTask -TaskName $taskName -TaskPath $taskPath | Select-Object TaskPath,TaskName,State,@{n='User';e={$_.Principal.UserId}},@{n='RunLevel';e={$_.Principal.RunLevel}} | Format-List
