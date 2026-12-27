"""Read-only CUDA driver probe for the local CMP 30HX (no context, no GPU writes)."""
import ctypes, json, platform, sys
from ctypes import c_int, c_uint, c_int64, c_size_t, byref, create_string_buffer

CUDA = ctypes.WinDLL("nvcuda.dll")
CUDA.cuInit.argtypes = [c_uint]; CUDA.cuInit.restype = c_int
CUDA.cuDriverGetVersion.argtypes = [ctypes.POINTER(c_int)]; CUDA.cuDriverGetVersion.restype = c_int
CUDA.cuDeviceGetCount.argtypes = [ctypes.POINTER(c_int)]; CUDA.cuDeviceGetCount.restype = c_int
CUDA.cuDeviceGet.argtypes = [ctypes.POINTER(c_int), c_int]; CUDA.cuDeviceGet.restype = c_int
CUDA.cuDeviceGetName.argtypes = [ctypes.c_char_p, c_int, c_int]; CUDA.cuDeviceGetName.restype = c_int
CUDA.cuDeviceGetAttribute.argtypes = [ctypes.POINTER(c_int), c_int, c_int]; CUDA.cuDeviceGetAttribute.restype = c_int
CUDA.cuDeviceTotalMem_v2.argtypes = [ctypes.POINTER(c_size_t), c_int]; CUDA.cuDeviceTotalMem_v2.restype = c_int
CUDA.cuDeviceGetUuid_v2.argtypes = [ctypes.c_char_p, c_int]; CUDA.cuDeviceGetUuid_v2.restype = c_int


def check(rc, what):
    if rc != 0:
        raise RuntimeError(f"{what}: CUDA error {rc}")

attrs = {
    "MAX_THREADS_PER_BLOCK": 1, "WARP_SIZE": 10, "CLOCK_RATE_KHZ": 13,
    "MULTIPROCESSOR_COUNT": 16, "MEMORY_CLOCK_RATE_KHZ": 36,
    "GLOBAL_MEMORY_BUS_WIDTH_BITS": 37, "L2_CACHE_SIZE_BYTES": 38,
    "MAX_THREADS_PER_MULTIPROCESSOR": 39, "COMPUTE_CAPABILITY_MAJOR": 75,
    "COMPUTE_CAPABILITY_MINOR": 76, "MAX_REGISTERS_PER_BLOCK": 12,
    "MAX_BLOCKS_PER_MULTIPROCESSOR": 106,
    "ASYNC_ENGINE_COUNT": 40, "UNIFIED_ADDRESSING": 41,
}
out = {"python": sys.version.split()[0], "platform": platform.platform()}
check(CUDA.cuInit(0), "cuInit")
drv = c_int(); check(CUDA.cuDriverGetVersion(byref(drv)), "cuDriverGetVersion")
out["cuda_driver_version"] = drv.value
count = c_int(); check(CUDA.cuDeviceGetCount(byref(count)), "cuDeviceGetCount")
out["device_count"] = count.value
out["devices"] = []
for i in range(count.value):
    dev = c_int(); check(CUDA.cuDeviceGet(byref(dev), i), "cuDeviceGet")
    name = create_string_buffer(256); check(CUDA.cuDeviceGetName(name, 256, dev), "cuDeviceGetName")
    d = {"index": i, "name": name.value.decode(errors="replace")}
    for k, aid in attrs.items():
        v = c_int(); rc = CUDA.cuDeviceGetAttribute(byref(v), aid, dev)
        if rc == 0: d[k] = v.value
        else: d[k] = f"<CUDA error {rc}>"
    total = c_size_t(); check(CUDA.cuDeviceTotalMem_v2(byref(total), dev), "cuDeviceTotalMem_v2")
    d["TOTAL_MEMORY_BYTES"] = total.value
    # PCI geometry is only reported; no context is created and no device memory is allocated.
    out["devices"].append(d)
print(json.dumps(out, indent=2, ensure_ascii=False))
