# CMP 30HX full-boot autostart (SYSTEM, AtStartup).
# With the v8 EFI first in BootOrder: EFI does the volatile fuse unlock, Windows
# boots with Code 43, then this task performs runtime FLR + PnP restart and
# re-applies the Gen2 runtime policy. Also works if nvidia-smi is already OK
# (e.g. a normal-boot fallback): it simply skips FLR and re-applies Gen2.
$ErrorActionPreference = 'Stop'
$base = Split-Path -Parent $PSScriptRoot
$logDir = Join-Path $base 'logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logFile = Join-Path $logDir 'unlock-autostart.log'
$instance = 'PCI\VEN_10DE&DEV_2189&SUBSYS_88051043&REV_A1\4&1610F4F8&0&0008'
$smi = Join-Path $env:WINDIR 'System32\nvidia-smi.exe'

function Write-Log([string]$m) {
    $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m
    try { Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8 } catch {}
}
function Remove-StaleProbe([string]$svc, [string]$file) {
    $null = & sc.exe query $svc 2>$null
    if ($LASTEXITCODE -eq 0) {
        & sc.exe stop $svc 2>$null | Out-Null
        & sc.exe delete $svc 2>$null | Out-Null
    }
    if (Test-Path -LiteralPath $file) {
        for ($i=0; $i -lt 15; $i++) {
            try { Remove-Item -LiteralPath $file -Force -ErrorAction Stop; break }
            catch { Start-Sleep -Milliseconds 300 }
        }
    }
}
function Test-NvidiaReady {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $name = & $smi --query-gpu=name --format=csv,noheader 2>$null
        $ok = ($LASTEXITCODE -eq 0 -and (($name -join ' ') -match 'CMP 30HX'))
    } catch { $ok = $false }
    $ErrorActionPreference = $old
    return $ok
}
function Find-Python {
    # As SYSTEM, Get-Command may only see the WindowsApps stub. Prefer the real
    # per-user Python install used by uefi_boot_helper.py on this machine.
    $cands = @(Get-ChildItem 'C:\Users\*\AppData\Local\Programs\Python\Python*\python.exe' -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending)
    if ($cands.Count -gt 0) { return $cands[0].FullName }
    $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}
function Restart-WallpaperEngineIfLoaded {
    # Wallpaper Engine Service auto-starts at logon, before our late FLR. Its
    # renderer then stays attached to the Intel iGPU even though the user set
    # GpuPreference=2. Once the dGPU is ready, restart its renderer/service so
    # it attaches to NVIDIA instead of continuing to load Intel.
    $wp = @(Get-Process -Name 'wallpaper64','wallpaper32' -ErrorAction SilentlyContinue)
    if ($wp.Count -eq 0) { return }
    Write-Log ('restarting Wallpaper Engine renderer(s) after GPU recovery: pids={0}' -f (($wp | ForEach-Object { $_.Id }) -join ','))
    foreach ($p in $wp) {
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch { Write-Log ('WARN: stop wallpaper pid {0} failed: {1}' -f $p.Id, $_.Exception.Message) }
    }
    Start-Sleep -Seconds 2
    $svc = Get-Service -Name 'Wallpaper Engine Service' -ErrorAction SilentlyContinue
    if ($svc) {
        try { Restart-Service -Name 'Wallpaper Engine Service' -Force -ErrorAction Stop; Write-Log 'Wallpaper Engine Service restarted' }
        catch { Write-Log ('WARN: wallpaper service restart failed: ' + $_.Exception.Message) }
    }
    Start-Sleep -Seconds 7
    $new = Get-Process -Name 'wallpaper64' -ErrorAction SilentlyContinue | Sort-Object StartTime -Descending | Select-Object -First 1
    if ($new) { Write-Log ('Wallpaper Engine renderer relaunched: pid={0} start={1:HH:mm:ss}' -f $new.Id, $new.StartTime) }
    else { Write-Log 'Wallpaper Engine renderer did not respawn after service restart' }
}

$mutex = New-Object System.Threading.Mutex($false, 'Global\CMP30HX-PCIeGen2-AutoStart')
$haveMutex = $false
try {
    try { $haveMutex = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $haveMutex = $true }
    if (-not $haveMutex) { Write-Log 'another instance is running; exit'; exit 0 }

    $sysDir = Join-Path $env:WINDIR 'System32\drivers'
    Remove-StaleProbe 'inpoutx64Probe30hx' (Join-Path $sysDir 'inpoutx64.sys')
    Remove-StaleProbe 'WinRing0_1_2_0' (Join-Path $sysDir 'WinRing0x64.sys')
    Write-Log '==== full unlock autostart begin ===='

    # Wait for one of: driver already healthy (normal-boot fallback), or the
    # expected post-EFI Code 43 (CM_PROB_FAILED_POST_START).
    $mode = $null
    $lastState = ''
    $deadline = (Get-Date).AddSeconds(150)
    while ((Get-Date) -lt $deadline) {
        if (Test-NvidiaReady) { $mode = 'ready'; break }
        $dev = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
            Where-Object InstanceId -eq $instance | Select-Object -First 1
        $state = if ($dev) { '{0}/{1}' -f $dev.Status, $dev.Problem } else { 'no-device' }
        if ($state -ne $lastState) { Write-Log ("device state=$state"); $lastState = $state }
        if ($dev -and ("$($dev.Problem)" -eq 'CM_PROB_FAILED_POST_START')) { $mode = 'code43'; break }
        Start-Sleep -Seconds 2
    }
    if (-not $mode) {
        Write-Log 'GPU neither ready nor Code43 within 150s; exit without GPU writes'
        exit 0
    }

    if ($mode -eq 'code43') {
        Write-Log 'Code 43 detected after EFI; invoking runtime FLR + PnP restart'
        Start-Sleep -Seconds 2
        $child = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $oldEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $out = & $child -NoProfile -NonInteractive -ExecutionPolicy Bypass `
            -File (Join-Path $PSScriptRoot 'flr_30hx.ps1') -Apply -RestartPnp 2>&1
        $flrExit = $LASTEXITCODE
        $ErrorActionPreference = $oldEap
        if ($out) { Add-Content -LiteralPath $logFile -Value ($out | Out-String) -Encoding UTF8 }
        Write-Log ("flr_30hx.ps1 exit code = {0}" -f $flrExit)
        Remove-StaleProbe 'WinRing0_1_2_0' (Join-Path $sysDir 'WinRing0x64.sys')

        $deadline = (Get-Date).AddSeconds(150)
        $ready = $false
        while ((Get-Date) -lt $deadline) {
            if (Test-NvidiaReady) { $ready = $true; break }
            Start-Sleep -Seconds 2
        }
        if (-not $ready) {
            Write-Log 'ERROR: nvidia-smi not ready within 150s after FLR; exit'
            exit 1
        }
        Write-Log 'driver recovered after FLR'
    } else {
        Write-Log 'nvidia-smi already ready at startup (no FLR needed)'
    }

    Start-Sleep -Seconds 2
    Write-Log 'invoking gen2_30hx.ps1 -Apply'
    $tag = 'autostart-full-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    $child = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $params = @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'gen2_30hx.ps1'),'-Apply','-Tag',$tag)
    $oldEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = & $child @params 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = $oldEap
    if ($out) { Add-Content -LiteralPath $logFile -Value ($out | Out-String) -Encoding UTF8 }
    Write-Log ("gen2_30hx.ps1 exit code = {0}, tag = {1}" -f $exitCode, $tag)

    # Child DLL handles can keep these services/files in STOP_PENDING until it exits.
    Remove-StaleProbe 'inpoutx64Probe30hx' (Join-Path $sysDir 'inpoutx64.sys')
    Remove-StaleProbe 'WinRing0_1_2_0' (Join-Path $sysDir 'WinRing0x64.sys')
    $trace = Join-Path $base ("evidence\mmio\gen2-{0}-trace.txt" -f $tag)
    $ok = $false
    if (Test-Path -LiteralPath $trace) {
        $tail = Get-Content -LiteralPath $trace -Raw -Encoding UTF8
        if ($tail -match 'SUCCESS: PCIe Gen2') { $ok = $true }
    }
    if ($exitCode -eq 0 -and $ok) {
        if ($mode -eq 'code43') {
            # Only the fallback path has apps that were launched while the
            # NVIDIA driver was still Code43. With the EFI-side FLR the driver
            # is already up before logon and Wallpaper Engine picks its
            # configured high-performance GPU itself; restarting it then just
            # causes an unnecessary visible reload.
            Restart-WallpaperEngineIfLoaded
        } else {
            Write-Log 'EFI-side FLR path: driver was ready early; skipping Wallpaper Engine restart'
        }
        # Firmware rewrote BootOrder after BootNext, so arm the next reboot
        # explicitly each time. The EFI slot is removed from normal BootOrder
        # and used only through one-shot BootNext.
        $py = Find-Python
        $armScript = Join-Path $PSScriptRoot 'bootnext_arm.py'
        if ($py -and (Test-Path -LiteralPath $armScript)) {
            $oldEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            $armOut = & $py $armScript 2>&1
            $armExit = $LASTEXITCODE
            $ErrorActionPreference = $oldEap
            if ($armOut) { Add-Content -LiteralPath $logFile -Value ($armOut | Out-String) -Encoding UTF8 }
            Write-Log ("BootNext re-arm exit code = {0}" -f $armExit)
            if ($armExit -ne 0) { Write-Log 'WARN: next-boot EFI re-arm failed; next reboot may boot Windows normally' }
        } else {
            Write-Log 'WARN: Python or bootnext_arm.py missing; next-boot EFI not armed'
        }
        Write-Log 'RESULT: SUCCESS (FLR/recovery + PCIe Gen2 x16 reapplied)'
        exit 0
    }
    Write-Log ("RESULT: FAILED (exit={0}, successMarker={1})" -f $exitCode, $ok)
    exit 1
} catch {
    Write-Log ('ERROR: ' + $_.Exception.Message)
    exit 1
} finally {
    if ($haveMutex) { try { $mutex.ReleaseMutex() } catch {} }
    try { $mutex.Dispose() } catch {}
}
