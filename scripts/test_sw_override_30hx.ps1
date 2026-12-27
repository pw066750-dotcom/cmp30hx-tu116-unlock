param([switch]$Apply)
# Read-only by default. With -Apply, test whether host-visible EN_SW_OVERRIDE
# can bypass the fuse shadow lock on this TU116 (40HX docs say it cannot on TU106).
# Only touches 0x21040 and 0x21250 for the test; always restores both.
$ErrorActionPreference = 'Stop'
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Administrator required' }
$root = Split-Path -Parent $PSScriptRoot
$dll = Join-Path $root 'tools\inpoutx64\inpoutx64.dll'
$sys = Join-Path $root 'tools\inpoutx64\inpoutx64.sys'
$dst = Join-Path $env:WINDIR 'System32\drivers\inpoutx64.sys'
$svc = 'inpoutx64Probe30hx'
$created = $false; $copied = $false
if (-not (Test-Path $dst)) { Copy-Item $sys $dst -Force; $copied = $true }
if (Get-Service $svc -ErrorAction SilentlyContinue) { throw 'probe service already exists' }
try {
    & sc.exe create $svc type= kernel start= demand binPath= $dst | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'sc create failed' }
    $created = $true
    & sc.exe start $svc | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'sc start failed' }
    $dllCs = $dll.Replace('\','\\')
    Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class SwOverrideProbe30 {
  [DllImport("$dllCs", EntryPoint="MapPhysToLin", CallingConvention=CallingConvention.StdCall, SetLastError=true)]
  public static extern IntPtr MapPhysToLin(IntPtr phys, uint size, out IntPtr h);
  [DllImport("$dllCs", EntryPoint="UnmapPhysicalMemory", CallingConvention=CallingConvention.StdCall, SetLastError=true)]
  public static extern bool UnmapPhysicalMemory(IntPtr h, IntPtr va);
  public static uint Read32(IntPtr va, int off) { return (uint)Marshal.ReadInt32(va, off); }
  public static void Write32(IntPtr va, int off, uint v) { Marshal.WriteInt32(va, off, unchecked((int)v)); }
}
"@
    $bar=[Convert]::ToUInt64('F6000000',16)
    function ReadMmio([uint64]$off) {
        $page=($bar+$off) - (($bar+$off) % 4096); $o=[int](($bar+$off) % 4096); $hh=[IntPtr]::Zero
        $va=[SwOverrideProbe30]::MapPhysToLin([IntPtr][int64]$page,4096,[ref]$hh)
        if($va -eq [IntPtr]::Zero -or $va -eq [IntPtr](-1)){ throw 'map failed' }
        try{ return [SwOverrideProbe30]::Read32($va,$o) } finally { [void][SwOverrideProbe30]::UnmapPhysicalMemory($hh,$va) }
    }
    function WriteMmio([uint64]$off,[uint32]$v) {
        $page=($bar+$off) - (($bar+$off) % 4096); $o=[int](($bar+$off) % 4096); $hh=[IntPtr]::Zero
        $va=[SwOverrideProbe30]::MapPhysToLin([IntPtr][int64]$page,4096,[ref]$hh)
        if($va -eq [IntPtr]::Zero -or $va -eq [IntPtr](-1)){ throw 'map failed' }
        try{ [SwOverrideProbe30]::Write32($va,$o,$v) } finally { [void][SwOverrideProbe30]::UnmapPhysicalMemory($hh,$va) }
    }
    $boot=ReadMmio 0
    Write-Output ("boot0=0x{0:X8}" -f $boot)
    if($boot -ne 0x168000A1){ throw 'unexpected GPU' }
    $origEn=[uint32](ReadMmio 0x21040); $origGen3=[uint32](ReadMmio 0x21250); $origDbg=[uint32](ReadMmio 0x21060)
    Write-Output ("before: EN_SW_OVERRIDE=0x{0:X8} DEBUGCTRL=0x{1:X8} OPT_DISABLE_GEN3_SPEED=0x{2:X8} FUSECTRL=0x{3:X8}" -f $origEn,$origDbg,$origGen3,(ReadMmio 0x21000))
    if(-not $Apply){
        Write-Output 'read-only: no writes'
        return
    }
    try{
        WriteMmio 0x21040 1
        $enAfter=[uint32](ReadMmio 0x21040)
        Write-Output ("write EN_SW_OVERRIDE=1 -> readback=0x{0:X8}" -f $enAfter)
        WriteMmio 0x21250 0
        $gAfter=[uint32](ReadMmio 0x21250)
        Write-Output ("write OPT_DISABLE_GEN3_SPEED=0 -> readback=0x{0:X8}" -f $gAfter)
        if($gAfter -eq 0){
            Write-Output 'UNEXPECTED: shadow write took effect at runtime!'
        } else {
            Write-Output 'LOCKED: host shadow write ignored (expected from 40HX research)'
        }
        # Also test gate write only if the shadow write worked unexpectedly (higher care).
        if($gAfter -eq 0){
            $gateBefore=[uint32](ReadMmio 0x210E0)
            WriteMmio 0x210E0 0xFFFFFFFF
            $gateAfter=[uint32](ReadMmio 0x210E0)
            Write-Output ("gate DEBUGCTRL_PLM before=0x{0:X8} after=0x{1:X8}" -f $gateBefore,$gateAfter)
            WriteMmio 0x210E0 $gateBefore
            Write-Output ("gate restored -> 0x{0:X8}" -f (ReadMmio 0x210E0))
        }
    } finally {
        WriteMmio 0x21250 $origGen3
        Write-Output ("restore OPT_DISABLE_GEN3_SPEED -> 0x{0:X8}" -f (ReadMmio 0x21250))
        WriteMmio 0x21040 $origEn
        Write-Output ("restore EN_SW_OVERRIDE -> 0x{0:X8}" -f (ReadMmio 0x21040))
    }
} finally {
    if($created){ & sc.exe stop $svc | Out-Null; & sc.exe delete $svc | Out-Null }
}
