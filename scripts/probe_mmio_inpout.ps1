param(
    [Parameter(Mandatory=$true)][uint64]$Bar0,
    [string]$OutFile = "evidence\mmio\30hx-bar0-readonly.json"
)
$ErrorActionPreference = 'Stop'
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Administrator required' }

$root = Split-Path -Parent $PSScriptRoot
$srcSys = Join-Path $root 'tools\inpoutx64\inpoutx64.sys'
$srcDll = Join-Path $root 'tools\inpoutx64\inpoutx64.dll'
$sysDst = Join-Path $env:WINDIR 'System32\drivers\inpoutx64.sys'
$svc = 'inpoutx64Probe30hx'
$createdSvc = $false
$copiedSys = $false
$oldSysExisted = Test-Path $sysDst
$results = [ordered]@{}

$wantSys = 'f8965fdce668692c3785afa3559159f9a18287bc0d53abb21902895a8ecf221b'
$wantDll = '5f27ed4d5cd58a1ee23deeb802e09e73f3a1d884ce2135f6e827f67b171269e7'
if ((Get-FileHash $srcSys -Algorithm SHA256).Hash.ToLower() -ne $wantSys) { throw 'inpoutx64.sys hash mismatch' }
if ((Get-FileHash $srcDll -Algorithm SHA256).Hash.ToLower() -ne $wantDll) { throw 'inpoutx64.dll hash mismatch' }
if (-not $oldSysExisted) {
    Copy-Item $srcSys $sysDst -Force
    $copiedSys = $true
}

try {
    $existing = Get-Service $svc -ErrorAction SilentlyContinue
    if ($existing) { throw "Probe service already exists: $svc" }
    & sc.exe create $svc type= kernel start= demand binPath= $sysDst | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "sc create failed: $LASTEXITCODE" }
    $createdSvc = $true
    & sc.exe start $svc | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "sc start failed: $LASTEXITCODE" }

    $dllCs = $srcDll.Replace('\','\\')
    $cs = @"
using System; using System.Runtime.InteropServices;
public static class InpoutProbeNative30 {
  [DllImport("$dllCs", EntryPoint="MapPhysToLin", CallingConvention=CallingConvention.StdCall, SetLastError=true)]
  public static extern IntPtr MapPhysToLin(IntPtr pbPhysAddr, uint dwPhysSize, out IntPtr h);
  [DllImport("$dllCs", EntryPoint="UnmapPhysicalMemory", CallingConvention=CallingConvention.StdCall, SetLastError=true)]
  public static extern bool UnmapPhysicalMemory(IntPtr h, IntPtr va);
}
"@
    Add-Type -TypeDefinition $cs

    function Read-Mmio32([uint64]$addr) {
        $page = $addr -band 0xFFFFFFFFFFFFF000
        $off = [int]($addr -band 0xFFC)
        $h = [IntPtr]::Zero
        $va = [InpoutProbeNative30]::MapPhysToLin([IntPtr][int64]$page, 4096, [ref]$h)
        if ($va -eq [IntPtr]::Zero -or [int64]$va -eq -1) { throw ("MapPhysToLin failed at {0:X}; error {1}" -f $page, [Runtime.InteropServices.Marshal]::GetLastWin32Error()) }
        try {
            $signed = [int64][Runtime.InteropServices.Marshal]::ReadInt32($va, $off)
            if ($signed -lt 0) { $signed += 4294967296 }
            return [uint32]$signed
        }
        finally { [void][InpoutProbeNative30]::UnmapPhysicalMemory($h, $va) }
    }

    $regs = [ordered]@{
        'NV_PMC_BOOT_0' = 0x000000
        'FUSECTRL' = 0x021000
        'FUSE_EN_SW_OVERRIDE' = 0x021040
        'FUSE_DEBUGCTRL' = 0x021060
        'FUSE_PLM_0D4' = 0x0210d4
        'FUSE_PLM_0D8' = 0x0210d8
        'FUSE_PLM_0DC_FLOORSWEEP' = 0x0210dc
        'FUSE_PLM_0E0_DEBUGCTRL' = 0x0210e0
        'FUSE_PLM_0E4_FUSETIME' = 0x0210e4
        'FUSE_PLM_0F4_WDATA' = 0x0210f4
        'OPT_DISABLE_GEN3_SPEED' = 0x021250
        'OPT_PCIE_BOOT_GEN23_DISABLE' = 0x02157c
        'OPT_PCIE_BOOT_GEN3_DISABLE' = 0x021580
        'OPT_PCIE_DEVIDA' = 0x0214d8
        'OPT_PCIE_DEVIDB' = 0x02156c
        'OPT_DEVID_SW_OVERRIDE_DIS' = 0x021584
        'OPT_TPC_GPC0_DISABLE' = 0x021760
        'OPT_SM_TTU_EN' = 0x021168
        'OPT_SM_SPEED_SELECT_0' = 0x0217d4
        'OPT_SM_SPEED_SELECT_6' = 0x0217ec
        'OPT_TPC_GPC1_DISABLE' = 0x021764
        'OPT_TPC_GPC2_DISABLE' = 0x021768
        'OPT_TPC_GPC0_DEFECTIVE' = 0x0215c8
        'OPT_TPC_GPC1_DEFECTIVE' = 0x021508
        'OPT_TPC_GPC2_DEFECTIVE' = 0x02150c
        'OPT_TPC_GPC0_DISABLE_CP' = 0x021230
        'OPT_TPC_GPC1_DISABLE_CP' = 0x021504
        'OPT_TPC_GPC2_DISABLE_CP' = 0x0215f4
        'CTRL_OPT_TPC_GPC0' = 0x021838
        'CTRL_OPT_TPC_GPC1' = 0x02183c
        'CTRL_OPT_TPC_GPC2' = 0x021840
        'STATUS_OPT_TPC_GPC0' = 0x021c38
        'STATUS_OPT_TPC_GPC1' = 0x021c3c
        'STATUS_OPT_TPC_GPC2' = 0x021c40
        'OPT_NVDEC_DISABLE' = 0x021378
        'OPT_NVENC_DISABLE' = 0x021414
        'OPT_VIDEO_021274' = 0x021274
        'STATUS_OPT_NVDEC' = 0x021c24
        'STATUS_OPT_NVENC' = 0x021d68
        'FLOORSWEEP_PLM' = 0x0210dc
        'OPT_DISPLAY_DISABLE' = 0x02137c
        'OPT_DISPLAY_DISABLE_CP' = 0x02124c
        'OPT_DISPLAY_DEFECTIVE' = 0x0215d8
        'OPT_CTRL_OPT_DISPLAY' = 0x021804
        'XVE_ID' = 0x088000
        'PRIV_MISC_1' = 0x08841c
        'XVE_VSEC_HIERARCHY' = 0x088610
        'XVE_OVR' = 0x08872c
        'XVE_B_PLM' = 0x088ab4
        'LNK_CAP' = 0x088084
        'LNK_CAP2' = 0x0880a4
        'LINK_CONFIG_0' = 0x08c040
        'PL_LINK_RATE' = 0x08c1c0
        'CYA_0' = 0x08c2c0
        'XP3G_PLM' = 0x08e1b0
        'PDISP_FE_CLASSES' = 0x610000
        'PDISP_HW_SYS_CAP' = 0x610060
        'FECS_PLM' = 0x409650
        'SS0' = 0x409664
        'SS1' = 0x40966c
    }
    $diff = @{}
    foreach ($k in $regs.Keys) {
        $off = [uint64]$regs[$k]
        $v = Read-Mmio32 ($Bar0 + $off)
        $results[$k] = [ordered]@{ offset = ('0x{0:X}' -f $off); value = ('0x{0:X8}' -f $v); value_int = $v }
    }
    $meta = [ordered]@{
        timestamp = (Get-Date).ToString('o')
        bar0 = ('0x{0:X}' -f $Bar0)
        reads_only = $true
        note = 'First successful read-only BAR0 probe using inpoutx64 MapPhysToLin. No MMIO writes.'
        registers = $results
    }
    $outPath = if ([IO.Path]::IsPathRooted($OutFile)) { $OutFile } else { Join-Path $root $OutFile }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $outPath) | Out-Null
    $meta | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 $outPath
    $meta | ConvertTo-Json -Depth 8
} finally {
    if ($createdSvc) {
        & sc.exe stop $svc | Out-Null
        for ($i=0; $i -lt 30; $i++) {
            $q = & sc.exe query $svc 2>&1 | Out-String
            if ($q -match 'STOPPED|1060|不存在|does not exist') { break }
            Start-Sleep -Milliseconds 300
        }
        & sc.exe delete $svc | Out-Null
    }
    if ($copiedSys -and (Test-Path $sysDst)) {
        for ($i=0; $i -lt 120; $i++) {
            try { Remove-Item $sysDst -Force -ErrorAction Stop; break } catch { Start-Sleep -Milliseconds 300 }
        }
    }
}
