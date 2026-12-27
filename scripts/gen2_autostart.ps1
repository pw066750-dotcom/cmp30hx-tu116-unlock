# CMP 30HX PCIe Gen2 runtime unlock, executed by a SYSTEM startup scheduled task.
# Re-applies volatile BAR0/PCIe state after each Windows boot.
$ErrorActionPreference = 'Stop'
$base = Split-Path -Parent $PSScriptRoot
$logDir = Join-Path $base 'logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logFile = Join-Path $logDir 'gen2-autostart.log'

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
        for ($i=0; $i -lt 10; $i++) {
            try { Remove-Item -LiteralPath $file -Force -ErrorAction Stop; break }
            catch { Start-Sleep -Milliseconds 300 }
        }
    }
}

$mutex = New-Object System.Threading.Mutex($false, 'Global\CMP30HX-PCIeGen2-AutoStart')
$haveMutex = $false
try {
    try { $haveMutex = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $haveMutex = $true }
    if (-not $haveMutex) { Write-Log 'another instance is running; exit'; exit 0 }

    $sysDir = Join-Path $env:WINDIR 'System32\drivers'
    Remove-StaleProbe 'inpoutx64Probe30hx' (Join-Path $sysDir 'inpoutx64.sys')
    Remove-StaleProbe 'WinRing0_1_2_0' (Join-Path $sysDir 'WinRing0x64.sys')
    Write-Log '==== autostart begin ===='

    # Wait (up to ~4 min) until Windows has loaded the WDDM NVIDIA driver for the 30HX.
    $smi = Join-Path $env:WINDIR 'System32\nvidia-smi.exe'
    $ready = $false
    for ($i = 0; $i -lt 120; $i++) {
        try {
            $name = & $smi --query-gpu=name --format=csv,noheader 2>$null
            if ($LASTEXITCODE -eq 0 -and (($name -join ' ') -match 'CMP 30HX')) { $ready = $true; break }
        } catch { }
        Start-Sleep -Seconds 2
    }
    if (-not $ready) { Write-Log 'GPU / nvidia-smi not ready after wait; exit'; exit 0 }
    Start-Sleep -Seconds 2
    Write-Log 'GPU is ready; invoking gen2_30hx.ps1 -Apply'

    $tag = 'autostart-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    $child = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $params = @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'gen2_30hx.ps1'),'-Apply','-Tag',$tag)
    $oldEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = & $child @params 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = $oldEap
    if ($out) { Add-Content -LiteralPath $logFile -Value ($out | Out-String) -Encoding UTF8 }
    Write-Log ("gen2_30hx.ps1 exit code = {0}, tag = {1}" -f $exitCode, $tag)

    # The child's DLL handle may keep the temporary service STOP_PENDING until it exits.
    Remove-StaleProbe 'inpoutx64Probe30hx' (Join-Path $sysDir 'inpoutx64.sys')
    Remove-StaleProbe 'WinRing0_1_2_0' (Join-Path $sysDir 'WinRing0x64.sys')
    $trace = Join-Path $base ("evidence\mmio\gen2-{0}-trace.txt" -f $tag)
    $ok = $false
    if (Test-Path -LiteralPath $trace) {
        $tail = Get-Content -LiteralPath $trace -Raw -Encoding UTF8
        if ($tail -match 'SUCCESS: PCIe Gen2') { $ok = $true }
    }
    if ($exitCode -eq 0 -and $ok) { Write-Log 'RESULT: SUCCESS (PCIe Gen2 x16 reapplied)'; exit 0 }
    Write-Log ("RESULT: FAILED (exit={0}, successMarker={1})" -f $exitCode, $ok)
    exit 1
} catch {
    Write-Log ('ERROR: ' + $_.Exception.Message)
    exit 1
} finally {
    if ($haveMutex) { try { $mutex.ReleaseMutex() } catch {} }
    try { $mutex.Dispose() } catch {}
}
