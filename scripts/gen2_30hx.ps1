param(
    [switch]$Apply,
    [string]$Tag = (Get-Date -Format 'yyyyMMdd-HHmmss')
)
# 30HX PCIe Gen2 runtime unlock, adapted from ngthaihoc/CMP30HXmodtoGEN2
# (TU116ShadowSequence + setTLS + retrain). Read-only unless -Apply is passed.
# Uses verified inpoutx64 (BAR0 MMIO) and WinRing0 (PCI config) drivers transiently.
$ErrorActionPreference = 'Stop'
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Administrator required' }
$root = Split-Path -Parent $PSScriptRoot
$outdir = Join-Path $root 'evidence\mmio'
New-Item -ItemType Directory -Force -Path $outdir | Out-Null
$prePath = Join-Path $outdir "gen2-$Tag-pre.json"
$postPath = Join-Path $outdir "gen2-$Tag-post.json"
$tracePath = Join-Path $outdir "gen2-$Tag-trace.txt"
$trace = New-Object System.Collections.Generic.List[string]
function Log([string]$s) { $line = (Get-Date -Format 'HH:mm:ss.fff') + ' ' + $s; $trace.Add($line); Write-Host $line }

$inpSys = Join-Path $root 'tools\inpoutx64\inpoutx64.sys'
$inpDll = Join-Path $root 'tools\inpoutx64\inpoutx64.dll'
$wrSys = Join-Path $root 'tools\ngthaihoc-v3.3.0\windows-v3.0\release\gen2\drivers\WinRing0x64.sys'
$sysDir = Join-Path $env:WINDIR 'System32\drivers'
$inpDst = Join-Path $sysDir 'inpoutx64.sys'
$wrDst = Join-Path $sysDir 'WinRing0x64.sys'
$inpSvc = 'inpoutx64Probe30hx'
$wrSvc = 'WinRing0_1_2_0'
$copiedInp = $false; $copiedWr = $false; $createdInp = $false; $createdWr = $false
$wh = [IntPtr](-1); $bar = [uint64]0
$typeName = 'Gen2Native30_' + ($Tag -replace '[^0-9A-Za-z]','')

foreach ($pair in @(@($inpSys,'f8965fdce668692c3785afa3559159f9a18287bc0d53abb21902895a8ecf221b'), @($inpDll,'5f27ed4d5cd58a1ee23deeb802e09e73f3a1d884ce2135f6e827f67b171269e7'), @($wrSys,'11bd2c9f9e2397c9a16e0990e4ed2cf0679498fe0fd418a3dfdac60b5c160ee5'))) {
    if ((Get-FileHash $pair[0] -Algorithm SHA256).Hash.ToLower() -ne $pair[1]) { throw "hash mismatch: $($pair[0])" }
}
foreach ($f in @($inpDst,$wrDst)) { if (Test-Path $f) { throw "refuse: pre-existing $f" } }
foreach ($s in @($inpSvc,$wrSvc)) { if (Get-Service $s -ErrorAction SilentlyContinue) { throw "refuse: pre-existing service $s" } }

try {
    Copy-Item $inpSys $inpDst -Force; $copiedInp = $true
    Copy-Item $wrSys $wrDst -Force; $copiedWr = $true
    & sc.exe create $inpSvc type= kernel start= demand binPath= $inpDst | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'sc create inpout failed' }
    $createdInp = $true
    & sc.exe create $wrSvc type= kernel start= demand binPath= $wrDst | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'sc create winring0 failed' }
    $createdWr = $true
    & sc.exe start $inpSvc | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'sc start inpout failed' }
    & sc.exe start $wrSvc | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'sc start winring0 failed' }
    Start-Sleep -Milliseconds 300

    $dllCs = $inpDll.Replace('\','\\')
    Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class $typeName {
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
  public static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool DeviceIoControl(IntPtr h, uint code, byte[] inb, uint inlen, byte[] outb, uint outlen, out uint returned, IntPtr ov);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool CloseHandle(IntPtr h);
  [DllImport("$dllCs", EntryPoint="MapPhysToLin", CallingConvention=CallingConvention.StdCall, SetLastError=true)]
  public static extern IntPtr MapPhysToLin(IntPtr phys, uint size, out IntPtr h);
  [DllImport("$dllCs", EntryPoint="UnmapPhysicalMemory", CallingConvention=CallingConvention.StdCall, SetLastError=true)]
  public static extern bool UnmapPhysicalMemory(IntPtr h, IntPtr va);
  public static uint Read32(IntPtr va, int off) { return (uint)Marshal.ReadInt32(va, off); }
  public static void Write32(IntPtr va, int off, uint v) { Marshal.WriteInt32(va, off, unchecked((int)v)); }
  public static uint Rmw(uint oldv, uint mask, uint value) { return (oldv & ~mask) | (value & mask); }
}
"@
    $T = [Type]$typeName
    $wh = $T::CreateFileW('\\.\WinRing0_1_2_0', [Convert]::ToUInt32('C0000000',16), 3, [IntPtr]::Zero, 3, 0, [IntPtr]::Zero)
    if ($wh -eq [IntPtr](-1) -or $wh -eq [IntPtr]::Zero) { throw "WinRing0 CreateFile failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }

    function Invoke-Ioctl([uint32]$code, [byte[]]$inb, [int]$outLen) {
        $outb = New-Object byte[] $outLen
        [uint32]$n = 0
        $ok = $T::DeviceIoControl($wh, $code, $inb, [uint32]$inb.Length, $outb, [uint32]$outLen, [ref]$n, [IntPtr]::Zero)
        if (-not $ok) { throw ("DeviceIoControl 0x{0:X} failed: {1}" -f $code,[Runtime.InteropServices.Marshal]::GetLastWin32Error()) }
        return ,$outb
    }
    $IOCTL_RPCI = [Convert]::ToUInt32('9C406144',16)
    $IOCTL_WPCI = [Convert]::ToUInt32('9C40A148',16)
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
    function MmioRead32([uint64]$addr) {
        $page = $addr - ($addr % 4096)
        $off = [int]($addr -band 0xFFF)
        $hh = [IntPtr]::Zero
        $va = $T::MapPhysToLin([IntPtr][int64]$page, 4096, [ref]$hh)
        if ($va -eq [IntPtr]::Zero -or $va -eq [IntPtr](-1)) { throw "MapPhysToLin failed at 0x$($page.ToString('X')) err=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
        try { return $T::Read32($va, $off) } finally { [void]$T::UnmapPhysicalMemory($hh, $va) }
    }
    function MmioWrite32([uint64]$addr, [uint32]$value) {
        $page = $addr - ($addr % 4096)
        $off = [int]($addr -band 0xFFF)
        $hh = [IntPtr]::Zero
        $va = $T::MapPhysToLin([IntPtr][int64]$page, 4096, [ref]$hh)
        if ($va -eq [IntPtr]::Zero -or $va -eq [IntPtr](-1)) { throw "MapPhysToLin(write) failed at 0x$($page.ToString('X')) err=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
        try { $T::Write32($va, $off, $value) } finally { [void]$T::UnmapPhysicalMemory($hh, $va) }
    }
    $boot0 = PciRead32 0x100 0
    Log ("GPU 01:00.0 id=0x{0:X8}" -f $boot0)
    if ($boot0 -ne 0x218910DE) { throw 'GPU 01:00.0 is not 10DE:2189' }
    if ((PciRead32 0x0008 0) -ne 0x0C018086) { throw 'root port 00:01.0 is not 8086:0C01' }
    $gcap = FindPcieCap 0x0100
    $rcap = FindPcieCap 0x0008
    Log "GPU PCIe cap=0x$($gcap.ToString('X2')) root=0x$($rcap.ToString('X2'))"
    if ($gcap -eq 0 -or $rcap -eq 0) { throw 'missing PCIe capability' }

    # Check BAR0 via known Windows-aligned BAR for this boot; verify BOOT_0 expected TU116.
    foreach ($candidate in @([Convert]::ToUInt64('F6000000',16))) {
        try { $b0 = MmioRead32 ($candidate); if ($b0 -eq 0x168000A1) { $bar = $candidate; break } } catch { Log "BAR candidate 0x$($candidate.ToString('X')) failed: $($_.Exception.Message)" }
    }
    if ($bar -eq 0) { throw 'BAR0 not validated' }
    Log "BAR0=0x$($bar.ToString('X')) PMC_BOOT_0=0x168000A1"

    $regOffs = [ordered]@{
        'PRIV_MISC_1'=0x8841C; 'CYA_0'=0x8C2C0; 'LINK_CONFIG_0'=0x8C040; 'PL_LINK_RATE'=0x8C1C0; 'XVE_OVR'=0x8872C
        'XVE_VSEC_HIERARCHY'=0x88610; 'LNK_CAP'=0x88084; 'LNK_CAP2'=0x880A4; 'XVE_F0'=0x880F0; 'LNK_CTL2_MMIO'=0x880A8
        'XP3G_PLM'=0x8E1B0; 'XVE_B_PLM'=0x88AB4; 'FUSE_EN_SW_OVERRIDE'=0x21040; 'OPT_DISABLE_GEN3_SPEED'=0x21250
        'OPT_PCIE_BOOT_GEN23_DISABLE'=0x2157C; 'OPT_PCIE_BOOT_GEN3_DISABLE'=0x21580; 'PDISP_FE_CLASSES'=0x610000
    }
    $mpre = [ordered]@{}
    foreach ($n in $regOffs.Keys) { $mpre[$n] = ('0x{0:X8}' -f (MmioRead32 ($bar + [uint64]$regOffs[$n]))) }
    function Get-State {
        $g = PciRead32 0x0100 $gcap
        $r = PciRead32 0x0008 $rcap
        $curmm = [ordered]@{}
        foreach ($n in $regOffs.Keys) { $curmm[$n] = ('0x{0:X8}' -f (MmioRead32 ($bar + [uint64]$regOffs[$n]))) }
        return [ordered]@{
            timestamp=(Get-Date).ToString('o')
            gpu_link_cap=('0x{0:X8}' -f (PciRead32 0x0100 ($gcap+0x0C)))
            gpu_link_ctl=('0x{0:X4}' -f ($g -band 0xFFFF)); gpu_link_sta=('0x{0:X4}' -f (($g -shr 16) -band 0xFFFF))
            gpu_link_cap2=('0x{0:X8}' -f (PciRead32 0x0100 ($gcap+0x2C)))
            gpu_link_ctl2=('0x{0:X4}' -f ((PciRead32 0x0100 ($gcap+0x30)) -band 0xFFFF))
            gpu_dev_ctl=('0x{0:X4}' -f ((PciRead32 0x0100 ($gcap+0x08)) -band 0xFFFF))
            root_link_cap=('0x{0:X8}' -f (PciRead32 0x0008 ($rcap+0x0C)))
            root_link_ctl=('0x{0:X4}' -f ($r -band 0xFFFF)); root_link_sta=('0x{0:X4}' -f (($r -shr 16) -band 0xFFFF))
            root_link_cap2=('0x{0:X8}' -f (PciRead32 0x0008 ($rcap+0x2C)))
            root_link_ctl2=('0x{0:X4}' -f ((PciRead32 0x0008 ($rcap+0x30)) -band 0xFFFF))
            root_dev_ctl=('0x{0:X4}' -f ((PciRead32 0x0008 ($rcap+0x08)) -band 0xFFFF))
            mmio=$curmm
        }
    }
    # Need typed ints for calculations, keep hex display separately.
    $gcap0 = $gcap; $rcap0 = $rcap
    $gctl_raw = PciRead32 0x0100 ($gcap+0x10); $rctl_raw = PciRead32 0x0008 ($rcap+0x10)
    $gctl = [uint16]($gctl_raw -band 0xFFFF); $rctl = [uint16]($rctl_raw -band 0xFFFF)
    $gctl2 = [uint16]((PciRead32 0x0100 ($gcap+0x30)) -band 0xFFFF); $rctl2 = [uint16]((PciRead32 0x0008 ($rcap+0x30)) -band 0xFFFF)
    $gdev = [uint16]((PciRead32 0x0100 ($gcap+0x08)) -band 0xFFFF)
    $origMmio = @{}; foreach ($n in $regOffs.Keys) { $origMmio[$n] = [uint32](MmioRead32 ($bar + [uint64]$regOffs[$n])) }
    $orig = @{ gctl=$gctl; rctl=$rctl; gctl2=$gctl2; rctl2=$rctl2; gdev=$gdev; gsta0=($gctl_raw -shr 16); rsta0=($rctl_raw -shr 16) }
    $preObj = [ordered]@{ read_only=(-not $Apply); gpu_bdf='01:00.0'; root_bdf='00:01.0'; gcap=$gcap; rcap=$rcap; original=$orig; mmio=$origMmio; formatted=(Get-State) }
    $preObj | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 $prePath
    Log ("PRE: GPU LnkCap=0x{0:X8} LnkCap2=0x{1:X} LnkCtl2=0x{2:X} LnkSta=0x{3:X4}; root LnkCap2=0x{4:X}" -f (PciRead32 0x0100 ($gcap+0x0C)), (PciRead32 0x0100 ($gcap+0x2C)), $gctl2, $orig.gsta0, (PciRead32 0x0008 ($rcap+0x2C)))
    if (-not $Apply) { Log 'READ-ONLY: no writes performed'; $preObj | ConvertTo-Json -Depth 8; return }

    # ---------- WRITE STAGE ----------
    # 1) TU116 runtime XVE/fuse-shadow policy (from ngthaihoc TU116ShadowSequence)
    function Set-MmioChecked([string]$name,[uint32]$v) {
        $addr = $bar + [uint64]$regOffs[$name]
        MmioWrite32 $addr $v
        $rb = [uint32](MmioRead32 $addr)
        Log ("WR {0,-24} -> 0x{1:X8} readback=0x{2:X8}" -f $name,$v,$rb)
        if ($rb -ne $v) {
            # Upstream writes XVE_F0=6 / LNK_CTL2_MMIO without readback assertions.
            # XVE_F0 is partly hardware-masked (reads back 2 on this TU116).
            if ($name -eq 'XVE_F0' -or $name -eq 'LNK_CTL2_MMIO') {
                Log ("WARN: {0} write=0x{1:X8} readback=0x{2:X8} (masked/accepted as upstream does not assert this)" -f $name,$v,$rb)
            } else { throw "readback mismatch at $name" }
        }
    }
    # MSRR currently? Follow ngthaihoc: set 512B first.
    $mrrs = $T::Rmw([uint32]$gdev,0x7000,0x2000)
    PciWrite16 0x0100 ($gcap+0x08) ([uint16]$mrrs)
    Log ("DevCtl MRRS set: 0x{0:X4} -> 0x{1:X4}" -f $gdev,((PciRead32 0x0100 ($gcap+0x08)) -band 0xFFFF))
    Set-MmioChecked 'PRIV_MISC_1' ([uint32]$T::Rmw($origMmio['PRIV_MISC_1'],0x7800,0x2800))
    Set-MmioChecked 'CYA_0' ([uint32]$T::Rmw($origMmio['CYA_0'],0x4,0))
    Set-MmioChecked 'LINK_CONFIG_0' ([uint32]$T::Rmw($origMmio['LINK_CONFIG_0'],0xC0000,0x80000))
    Set-MmioChecked 'PL_LINK_RATE' ([uint32]$T::Rmw($origMmio['PL_LINK_RATE'],0x60000,0x40000))
    Set-MmioChecked 'XVE_OVR' ([uint32]6)
    Start-Sleep -Milliseconds 50
    Set-MmioChecked 'LNK_CAP' ([uint32]$T::Rmw($origMmio['LNK_CAP'],0xF,2))
    Set-MmioChecked 'LNK_CAP2' ([uint32]6)
    Set-MmioChecked 'XVE_F0' ([uint32]6)
    Set-MmioChecked 'LNK_CTL2_MMIO' ([uint32]$T::Rmw($origMmio['LNK_CTL2_MMIO'],0xF,2))

    # 2) endpoint/root TLS=2, ASPM off, common clock + extended sync
    $wantGctl = [uint16](([uint32]$gctl -band 0xFFFC) -bor 0x0140)
    $wantRctl = [uint16](([uint32]$rctl -band 0xFFFC) -bor 0x0140)
    PciWrite16 0x0100 ($gcap+0x30) ([uint16](($gctl2 -band 0xFFF0) -bor 2)); Log ("GPU TLS -> 2: 0x{0:X4}" -f ((PciRead32 0x0100 ($gcap+0x30)) -band 0xFFFF))
    PciWrite16 0x0008 ($rcap+0x30) ([uint16](($rctl2 -band 0xFFF0) -bor 2)); Log ("ROOT TLS -> 2: 0x{0:X4}" -f ((PciRead32 0x0008 ($rcap+0x30)) -band 0xFFFF))
    PciWrite16 0x0100 ($gcap+0x10) $wantGctl; Log ("GPU LnkCtl: 0x{0:X4} -> 0x{1:X4}" -f $gctl,$wantGctl)
    PciWrite16 0x0008 ($rcap+0x10) $wantRctl; Log ("ROOT LnkCtl: 0x{0:X4} -> 0x{1:X4}" -f $rctl,$wantRctl)

    # 3) retrain pulses on root port; poll GPU LnkSta
    $success = $false; $curSpeed=0; $curWidth=0
    for ($attempt=1; $attempt -le 6 -and -not $success; $attempt++) {
        for ($i=0; $i -lt 25; $i++) {
            $dd = PciRead32 0x0008 ($rcap+0x10)
            if (($dd -band 0x08000000) -eq 0) { break }
            Start-Sleep -Milliseconds 75
        }
        $rc = [uint16]((PciRead32 0x0008 ($rcap+0x10)) -band 0xFFFF)
        PciWrite16 0x0008 ($rcap+0x10) ([uint16]($rc -band 0xFFDF))
        Start-Sleep -Milliseconds 50
        $rc2 = [uint16]((PciRead32 0x0008 ($rcap+0x10)) -band 0xFFFF)
        PciWrite16 0x0008 ($rcap+0x10) ([uint16]($rc2 -bor 0x20))
        for ($i=0; $i -lt 25; $i++) {
            Start-Sleep -Milliseconds 75
            $gst = PciRead32 0x0100 ($gcap+0x10)
            $curSpeed = ($gst -shr 16) -band 0xF
            $curWidth = (($gst -shr 20) -band 0x3F)
            if ($curSpeed -ge 2) { $success = $true; break }
        }
        Log ("Retrain attempt {0}: speed={1} width={2}" -f $attempt,$curSpeed,$curWidth)
    }
    if ($success) {
        Log "SUCCESS: PCIe Gen$curSpeed x$curWidth negotiated"
    } else {
        Log "FAILED to reach Gen2 after 6 pulses; restoring pre-state"
        try {
            foreach ($n in @('PRIV_MISC_1','CYA_0','LINK_CONFIG_0','PL_LINK_RATE','XVE_OVR','LNK_CAP','LNK_CAP2','XVE_F0','LNK_CTL2_MMIO')) {
                MmioWrite32 ($bar + [uint64]$regOffs[$n]) ([uint32]$origMmio[$n]); Log ("Rollback {0} -> 0x{1:X8}" -f $n,$origMmio[$n])
            }
            PciWrite16 0x0100 ($gcap+0x10) $gctl; PciWrite16 0x0008 ($rcap+0x10) $rctl
            PciWrite16 0x0100 ($gcap+0x30) $gctl2; PciWrite16 0x0008 ($rcap+0x30) $rctl2
            PciWrite16 0x0100 ($gcap+0x08) $gdev
            Log 'Rollback writes complete'
        } catch { Log "ROLLBACK ERROR: $($_.Exception.Message)" }
    }
    $postObj = [ordered]@{ success=$success; speed=$curSpeed; width=$curWidth; timestamp=(Get-Date).ToString('o'); state=(Get-State); original=$orig; original_mmio=$origMmio; apply=$Apply }
    $postObj | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 $postPath
    Log "post saved: $postPath"
    if ($Apply -and -not $success) { throw 'Gen2 retrain did not succeed; rollback attempted' }
} catch {
    Log ("ERROR: " + $_.Exception.Message)
    throw
} finally {
    if ($wh -ne [IntPtr](-1) -and $wh -ne [IntPtr]::Zero) { try { [void]$T::CloseHandle($wh) } catch {} }
    if ($createdWr) { & sc.exe stop $wrSvc | Out-Null; & sc.exe delete $wrSvc | Out-Null }
    if ($createdInp) { & sc.exe stop $inpSvc | Out-Null; & sc.exe delete $inpSvc | Out-Null }
    Start-Sleep -Milliseconds 300
    if ($copiedWr -and (Test-Path $wrDst)) { try { Remove-Item $wrDst -Force -ErrorAction SilentlyContinue } catch {} }
    if ($copiedInp -and (Test-Path $inpDst)) { try { Remove-Item $inpDst -Force -ErrorAction SilentlyContinue } catch {} }
    $trace | Set-Content -Encoding UTF8 $tracePath
}
