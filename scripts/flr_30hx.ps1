param([switch]$Apply, [switch]$RestartPnp)
# Runtime PCIe Function-Level Reset for the 30HX (01:00.0), following nv-uefi's
# flr_phase seq: save config, clear BME, wait Transactions Pending clear, set
# DevCtl.FLR, silent 100ms, restore config/BARs. Read-only unless -Apply.
# Intended to test whether a post-Booter FLR lets Windows DdiStartDevice succeed.
$ErrorActionPreference = 'Stop'
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Administrator required' }
$root = Split-Path -Parent $PSScriptRoot
$logDir = Join-Path $root 'evidence\flr'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$tag = Get-Date -Format 'yyyyMMdd-HHmmss'
$logPath = Join-Path $logDir "flr-$tag.log"
function Log([string]$s) { $line = (Get-Date -Format 'HH:mm:ss.fff') + ' ' + $s; Write-Output $line; Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8 }
$wrSys = Join-Path $root 'tools\ngthaihoc-v3.3.0\windows-v3.0\release\gen2\drivers\WinRing0x64.sys'
$wrDst = Join-Path $env:WINDIR 'System32\drivers\WinRing0x64.sys'
$wrSvc = 'WinRing0_1_2_0'
if ((Get-FileHash $wrSys -Algorithm SHA256).Hash.ToLower() -ne '11bd2c9f9e2397c9a16e0990e4ed2cf0679498fe0fd418a3dfdac60b5c160ee5') { throw 'WinRing0 hash mismatch' }
if (Test-Path $wrDst) { throw "refuse: pre-existing $wrDst" }
if (Get-Service $wrSvc -ErrorAction SilentlyContinue) { throw "refuse: pre-existing service $wrSvc" }
$copied = $false; $created = $false; $wh = [IntPtr](-1)
try {
    Copy-Item $wrSys $wrDst -Force; $copied = $true
    & sc.exe create $wrSvc type= kernel start= demand binPath= $wrDst | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'sc create failed' }
    $created = $true
    & sc.exe start $wrSvc | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'sc start failed' }
    Start-Sleep -Milliseconds 300
    Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class Flr30Native {
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool DeviceIoControl(IntPtr h, uint code, byte[] inb, uint inlen, byte[] outb, uint outlen, out uint returned, IntPtr ov);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool CloseHandle(IntPtr h);
}
"@
    $wh = [Flr30Native]::CreateFileW('\\.\WinRing0_1_2_0', [Convert]::ToUInt32('C0000000',16), 3, [IntPtr]::Zero, 3, 0, [IntPtr]::Zero)
    if ($wh -eq [IntPtr](-1) -or $wh -eq [IntPtr]::Zero) { throw 'WinRing0 CreateFile failed' }
    $IOCTL_RPCI = [Convert]::ToUInt32('9C406144',16)
    $IOCTL_WPCI = [Convert]::ToUInt32('9C40A148',16)
    function Invoke-Ioctl([uint32]$code, [byte[]]$inb, [int]$outLen) {
        $outb = New-Object byte[] $outLen
        [uint32]$n = 0
        if (-not [Flr30Native]::DeviceIoControl($wh, $code, $inb, [uint32]$inb.Length, $outb, [uint32]$outLen, [ref]$n, [IntPtr]::Zero)) { throw ("DeviceIoControl 0x{0:X} failed: {1}" -f $code,[Runtime.InteropServices.Marshal]::GetLastWin32Error()) }
        return ,$outb
    }
    function PciRead32([uint32]$bdf, [uint32]$off) {
        $inb = New-Object byte[] 8
        [Array]::Copy([BitConverter]::GetBytes([uint32]$bdf),0,$inb,0,4)
        [Array]::Copy([BitConverter]::GetBytes([uint32]$off),0,$inb,4,4)
        $outb = Invoke-Ioctl $IOCTL_RPCI $inb 4
        return [BitConverter]::ToUInt32($outb,0)
    }
    function PciWrite16([uint32]$bdf, [uint32]$off, [uint16]$value) {
        $inb = New-Object byte[] 10
        [Array]::Copy([BitConverter]::GetBytes([uint32]$bdf),0,$inb,0,4)
        [Array]::Copy([BitConverter]::GetBytes([uint32]$off),0,$inb,4,4)
        [Array]::Copy([BitConverter]::GetBytes([uint16]$value),0,$inb,8,2)
        $null = Invoke-Ioctl $IOCTL_WPCI $inb 1
    }
    function FindPcieCap([uint32]$bdf) {
        $cur = [int](PciRead32 $bdf 0x34) -band 0xFF
        for ($i=0; $i -lt 24; $i++) {
            if ($cur -lt 0x40 -or $cur -gt 0xFC) { return 0 }
            $d = PciRead32 $bdf $cur
            if (($d -band 0xFF) -eq 0x10) { return $cur }
            $cur = [int](($d -shr 8) -band 0xFF)
        }
        return 0
    }
    $bdf = 0x0100
    $id = PciRead32 $bdf 0
    Log ("GPU 01:00.0 id=0x{0:X8}" -f $id)
    if ($id -ne 0x218910DE) { throw 'GPU 01:00.0 is not 10DE:2189' }
    $cap = FindPcieCap $bdf
    if ($cap -eq 0) { throw 'no PCIe capability' }
    # PCIe Device Capabilities is at cap+0x04; bit28 is FLR Capable.
    # (The earlier refusal mistakenly read Device Capabilities 2 at cap+0x24.)
    $devcap = PciRead32 $bdf ($cap + 0x04)
    $devcap2 = PciRead32 $bdf ($cap + 0x24)
    $devctl0 = [uint16]((PciRead32 $bdf ($cap + 0x08)) -band 0xFFFF)
    $devsta0 = [uint16](((PciRead32 $bdf ($cap + 0x08)) -shr 16) -band 0xFFFF)
    $cmd0 = [uint16]((PciRead32 $bdf 0x04) -band 0xFFFF)
    Log ("PCIe cap=0x{0:X2} DevCap=0x{1:X8} FLRCap={2} DevCap2=0x{3:X8} DevCtl=0x{4:X4} DevSta=0x{5:X4} Cmd=0x{6:X4}" -f $cap,$devcap,(($devcap -shr 28) -band 1),$devcap2,$devctl0,$devsta0,$cmd0)
    $saved = @()
    for ($i=0; $i -lt 10; $i++) { $saved += [uint32](PciRead32 $bdf (0x04 + $i*4)) }
    if (-not $Apply) { Log 'inspect-only: no actions'; exit 0 }
    if ((($devcap -shr 28) -band 1) -ne 1) { throw 'device does not advertise PCIe FLR (DevCap bit28)' }

    # PCIe FLR is only defined in D0. Find PM capability (ID 0x01) and force D0.
    $pmcap = 0
    $cur = [int](PciRead32 $bdf 0x34) -band 0xFF
    for ($i=0; $i -lt 48; $i++) {
        if ($cur -lt 0x40 -or $cur -gt 0xFC) { break }
        $d = PciRead32 $bdf $cur
        if (($d -band 0xFF) -eq 0x01) { $pmcap = $cur; break }
        $cur = [int](($d -shr 8) -band 0xFF) -band 0xFC
    }
    $pmcsr = 0
    if ($pmcap -ne 0) {
        $pmcsr = [uint16]((PciRead32 $bdf ($pmcap + 4)) -band 0xFFFF)
        Log ("PM cap=0x{0:X2} PMCSR=0x{1:X4} state=D{2}" -f $pmcap,$pmcsr,($pmcsr -band 3))
        if (($pmcsr -band 3) -ne 0) {
            PciWrite16 $bdf ($pmcap + 4) ([uint16]($pmcsr -band 0xFFFC))
            Start-Sleep -Milliseconds 25
            $pmcsrAfter = [uint16]((PciRead32 $bdf ($pmcap + 4)) -band 0xFFFF)
            Log ("PMCSR after force-D0=0x{0:X4} state=D{1}" -f $pmcsrAfter,($pmcsrAfter -band 3))
            if (($pmcsrAfter -band 3) -ne 0) { throw 'failed to force PM D0 before FLR' }
        }
    } else { Log 'WARN: no PM capability found; continuing at current power state' }

    Log 'step 1: clear BME (PCI command bit 2)'
    $cmdNoBme = [uint16]($cmd0 -band 0xFFFB)
    PciWrite16 $bdf 0x04 $cmdNoBme
    $cmdNow = [uint16]((PciRead32 $bdf 0x04) -band 0xFFFF)
    Log ("command now=0x{0:X4}" -f $cmdNow)
    if (($cmdNow -band 0x4) -ne 0) { throw 'BME still set' }

    Log 'step 2: wait Transactions Pending (DevSta bit5) clear'
    $tpClear = $false
    for ($i=0; $i -lt 1000; $i++) {
        $sta = [uint16](((PciRead32 $bdf ($cap + 0x08)) -shr 16) -band 0xFFFF)
        if ($sta -ne 0xFFFF -and ($sta -band 0x20) -eq 0) { $tpClear = $true; break }
        Start-Sleep -Milliseconds 1
    }
    Log ("TransactionsPendingClear={0}" -f $tpClear)
    if (-not $tpClear) { throw 'Transactions Pending did not clear; FLR not issued' }

    Log 'step 3: write DevCtl.FLR bit15; then 100ms total silence from function'
    PciWrite16 $bdf ($cap + 0x08) ([uint16]($devctl0 -bor 0x8000))
    Start-Sleep -Milliseconds 100
    PciWrite16 $bdf ($cap + 0x08) $devctl0
    Log 'FLR write issued and 100ms elapsed; waiting for config-readable identity'

    $idAfter = 0
    for ($i=0; $i -lt 1000; $i++) {
        try { $idAfter = PciRead32 $bdf 0 } catch { $idAfter = 0 }
        if ($idAfter -eq $id) { break }
        Start-Sleep -Milliseconds 1
    }
    Log ("identity after FLR=0x{0:X8}" -f $idAfter)
    if ($idAfter -ne $id) { throw 'config identity did not return after FLR' }

    Log 'step 4: restore BARs and command (BME remains off, as in nv-uefi flr_phase)'
    PciWrite16 $bdf 0x04 0
    for ($i=9; $i -ge 2; $i--) { $off = 0x04 + $i*4; $v = $saved[$i] }
    # Write 32-bit dwords via two 16-bit writes at aligned offsets (WinRing0 IOCTL is 16-bit).
    function PciWrite32By16([uint32]$bdf, [uint32]$off, [uint32]$val) {
        PciWrite16 $bdf $off ([uint16]($val -band 0xFFFF))
        PciWrite16 $bdf ($off + 2) ([uint16](($val -shr 16) -band 0xFFFF))
    }
    for ($i=9; $i -ge 2; $i--) { PciWrite32By16 $bdf (0x04 + $i*4) $saved[$i] }
    PciWrite16 $bdf 0x04 ([uint16]($saved[0] -band 0xFFFB))
    $idFinal = PciRead32 $bdf 0
    $cmdFinal = [uint16]((PciRead32 $bdf 0x04) -band 0xFFFF)
    $devctlFinal = [uint16]((PciRead32 $bdf ($cap + 0x08)) -band 0xFFFF)
    Log ("restored id=0x{0:X8} cmd=0x{1:X4} devctl=0x{2:X4}" -f $idFinal,$cmdFinal,$devctlFinal)
    if ($idFinal -ne $id -or ($devctlFinal -band 0x8000) -ne 0) { throw 'post-FLR restore/readback mismatch' }
    for ($i=3; $i -le 9; $i++) {
        $off = 0x04 + $i*4; $got = [uint32](PciRead32 $bdf $off)
        if ($got -ne $saved[$i]) { Log ("WARN: restore mismatch at 0x{0:X2}: got=0x{1:X8} want=0x{2:X8}" -f $off,$got,$saved[$i]) }
    }
    Log 'step 5: FLR sequence complete'
    if ($pmcap -ne 0) {
        # Pin state to D0 after FLR, preserving other PMCSR bits (nv-uefi pm_flr_post).
        PciWrite16 $bdf ($pmcap + 4) ([uint16]($pmcsr -band 0xFFFC))
        Start-Sleep -Milliseconds 10
        Log ("PMCSR restored with D0: 0x{0:X4}" -f ((PciRead32 $bdf ($pmcap + 4)) -band 0xFFFF))
    }
    if ($RestartPnp) {
        Start-Sleep -Seconds 2
        $instance = 'PCI\VEN_10DE&DEV_2189&SUBSYS_88051043&REV_A1\4&1610F4F8&0&0008'
        Log 'step 6: pnputil /restart-device'
        & pnputil.exe /restart-device "$instance" 2>&1 | ForEach-Object { Log ("pnputil: " + $_) }
        Start-Sleep -Seconds 5
        $dev = Get-PnpDevice -PresentOnly | Where-Object InstanceId -eq $instance
        Log ("post-restart Status={0} Problem={1}" -f $dev.Status,$dev.Problem)
    }
} finally {
    if ($wh -ne [IntPtr](-1) -and $wh -ne [IntPtr]::Zero) { try { [void][Flr30Native]::CloseHandle($wh) } catch {} }
    if ($created) { & sc.exe stop $wrSvc 2>$null | Out-Null; & sc.exe delete $wrSvc 2>$null | Out-Null }
    Start-Sleep -Milliseconds 400
    if ($copied -and (Test-Path $wrDst)) { try { Remove-Item $wrDst -Force -ErrorAction SilentlyContinue } catch {} }
    Log ("log: " + $logPath)
}
