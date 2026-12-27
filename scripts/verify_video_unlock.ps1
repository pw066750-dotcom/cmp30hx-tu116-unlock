# Verify the currently-live (volatile) TU116 video/24-SM unlock with functional tests.
# Needs no admin; does not write GPU state. Run after EFI unlock + FLR.
# Native ffmpeg writes progress/verbose lines to stderr; PS 5.1 turns redirected
# native stderr into a terminating NativeCommandError under 'Stop'. We judge
# the tool results explicitly via $LASTEXITCODE and the log text below.
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
$ff = (Get-Command ffmpeg -ErrorAction SilentlyContinue).Source
if (-not $ff) {
    $cand = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Directory -Filter 'Gyan.FFmpeg*' -ErrorAction SilentlyContinue |
        ForEach-Object { Get-ChildItem $_.FullName -Recurse -Filter ffmpeg.exe -ErrorAction SilentlyContinue } |
        Select-Object -First 1
    if ($cand) { $ff = $cand.FullName }
}
if (-not $ff -or -not (Test-Path $ff)) { throw 'ffmpeg.exe not found' }
$out = Join-Path $root ('evidence\post-unlock\verify-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $out | Out-Null
$pass = 0; $fail = 0
function Result([bool]$ok, [string]$name, [string]$detail) {
    if ($ok) { $script:pass++; "PASS $name - $detail" } else { $script:fail++; "FAIL $name - $detail" }
}

# 1) CUDA SM count
$sm = & python -c "import ctypes; c=ctypes.WinDLL('nvcuda.dll'); c.cuInit(0); d=ctypes.c_int(); c.cuDeviceGet(ctypes.byref(d),0); v=ctypes.c_int(); c.cuDeviceGetAttribute(ctypes.byref(v),16,d); print(v.value)" 2>$null
Result ($LASTEXITCODE -eq 0 -and [int]$sm -eq 24) 'CUDA-SM' ("SM count = {0} (expected 24)" -f ($sm -join ''))

# 2) D3D11VA decode (NVIDIA adapter index 1)
foreach ($case in @(@('h264.mp4','h264'), @('hevc.mp4','hevc'), @('vp9.webm','vp9'))) {
    $in = Join-Path $root ('evidence\decode-test\' + $case[0])
    $log = Join-Path $out ($case[1] + '-d3d11va.log')
    & $ff -hide_banner -loglevel verbose -hwaccel d3d11va -hwaccel_device 1 -i $in -f null - *> $log
    $txt = Get-Content $log -Raw
    $ok = ($LASTEXITCODE -eq 0 -and $txt -match 'Using device 10de:2189' -and $txt -notmatch 'No decoder device|Failed setup')
    Result $ok ($case[1] + '-d3d11va') 'NVIDIA device selected, decode completed, no decoder-missing error'
}

# 3) CUDA / NVDEC (all three codecs)
foreach ($case in @(@('h264.mp4','h264'), @('hevc.mp4','hevc'), @('vp9.webm','vp9'))) {
    $in = Join-Path $root ('evidence\decode-test\' + $case[0])
    $log = Join-Path $out ($case[1] + '-cuda.log')
    & $ff -hide_banner -loglevel verbose -hwaccel cuda -hwaccel_device 0 -i $in -f null - *> $log
    $txt = Get-Content $log -Raw
    $ok = ($LASTEXITCODE -eq 0 -and $txt -match 'format supported: yes')
    Result $ok ($case[1] + '-nvdec') 'format supported: yes'
}

# 4) NVENC (both encoders, generated test pattern, 30 frames)
foreach ($codec in @('h264_nvenc','hevc_nvenc')) {
    $log = Join-Path $out ($codec + '.log')
    & $ff -hide_banner -loglevel verbose -f lavfi -i 'testsrc2=size=1280x720:rate=30:duration=1' -c:v $codec -f null - *> $log
    $txt = Get-Content $log -Raw
    $ok = ($LASTEXITCODE -eq 0 -and $txt -match 'Nvenc initialized successfully' -and $txt -match '30 frames encoded')
    Result $ok $codec '30 frames encoded, exit 0'
}

""
"RESULT: pass=$pass fail=$fail (logs: $out)"
if ($fail -ne 0) { exit 1 }
