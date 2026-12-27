# CMP 30HX (TU116) 易失性解锁实验

**ASUS CMP 30HX / TU116-100 的 pre-OS fuse-shadow 解锁实验。**

GitHub: <https://github.com/pw066750-dotcom/cmp30hx-tu116-unlock>

已在一张 CMP 30HX 上实测得到：**22→24 SM、NVDEC 硬解（H.264/HEVC/VP9）、
NVENC 硬编（H.264/HEVC）以及 PCIe Gen2 x16**。全部为易失性修改，**不刷
VBIOS、不写 OTP/永久熔丝**；重启后由开机 EFI 自动重放，无需手动操作。

> 状态：**单卡实验性成果**。v9 EFI 在 fuse 阶段后直接做 PCIe FLR，Windows
> 启动时已无 Code 43；SYSTEM 开机任务每次成功开机后自动重新设置
> `BootNext` 供下一次启动。显示输出（DP/DVI）尚未解锁；PCIe Gen3 因本机
> H81 主板最高只支持 Gen2 而无法验证。不是 NVIDIA/ASUS 官方支持的操作，
> 也不是生产级工具。请先读完 [安全与限制](#安全与限制)。

## 实测结果

测试机：MSI H81M-E33（BIOS V6.8, i5-4590），Windows 11 26300，显示由 Intel
核显输出；NVIDIA 驱动为 RainCandy 621.51（`32.0.16.2151`, `oem9.inf`）。

| 项目 | 解锁前 | 解锁后 |
|---|---:|---:|
| `OPT_NVDEC_DISABLE` / `STATUS_OPT_NVDEC` | `7` / `7` | **`0` / `6`** |
| `OPT_NVENC_DISABLE` / `STATUS_OPT_NVENC` | `3` / `3` | **`0` / `2`** |
| `OPT_TPC_GPC0_DISABLE` / `STATUS_OPT_TPC_GPC0` | `1` / `0x31` | **`0` / `0x30`** |
| CUDA multiprocessor count | 22 | **24** |
| D3D11VA 硬解 H.264/HEVC/VP9 | 不可用 | **通过** |
| CUDA NVDEC H.264/HEVC/VP9 | `format supported: no` | **`format supported: yes`** |
| NVENC `h264_nvenc` / `hevc_nvenc` | `unsupported device` | **30 帧编码成功** |
| PCIe 链路 | Gen1 x16, ~2.4 GB/s | **Gen2 x16, ~5.7–5.9 GB/s** |

证据（仓库内）：

- [成功摘要](evidence/post-unlock/SUCCESS-SUMMARY.txt)
- [v9 EFI 的 FUSE + FLR 成功日志](evidence/pre-efi/L0000013.LOG)：
  `FUSE_SHADOWS ... sms=24 ...`、`CMPUNLOCKER-FLR: RESULT Ok ... mismatches=0`
- [v9 FLR 后 fuse 读回](evidence/mmio/post-v9-afterflr-fuses.json)
- [自动 BootNext 闭环后的验证](evidence/post-unlock/verify-autoarm-loop.txt)（9/9 通过）
- [早期 runtime-FLR 验证](evidence/post-unlock/verify-script-run.txt)（9/9 通过）
- [CUDA 设备属性](evidence/post-unlock/cuda-device.json)
- [PotPlayer / NVDEC 现场抓取](evidence/post-unlock/potplayer-gpu-check-113820.txt)
- [开机与 BootNext 自动重放日志](evidence/automation/unlock-autostart.log)
- 逐项 FFmpeg 日志：[verify-20261227-121952](evidence/post-unlock/verify-20261227-121952)

**没做到的：**

- **显示输出未解锁。** `OPT_DISPLAY_DISABLE` 仍为 1，PDISP/显示相关一直没改；
  当前系统仍由 Intel 核显输出。DP 和 DVI 的显示引擎解锁是后续独立课题。
- **Gen3 未实现/无法验证。** 本机 root port 的 `LnkCap/LnkCap2` 最高只支持
  Gen2（`nvidia-smi Host Max=2`）。即使 GPU 侧清掉 Gen3 禁用位，主机也只能
  训练到 Gen2。
- **睡眠/休眠、长时间稳定性、连续多日冷启动没有系统测试。** 当前已验证的是
  测试机上的多次重启路径（见 `evidence/automation/unlock-autostart.log`）。

## 工作原理

1. UEFI 启动一次自定义 `cmp40-unlock-full.efi`（TU116 适配版，基于
   Cyridd/cmpunlocker v3.2.0 源码）。
2. EFI 执行 FWSEC → 加载 TU116 Booter → 通过 falcgen 的四门 payload 打开
   `DEBUGCTRL_PLM / FLOORSWEEP_PLM / XVE_B_PLM / XP3G_PLM`。
3. 运行 Cyridd 的 fuse-shadow 阶段：Row0/1 re-sense、`EN_SW_OVERRIDE=1`、
   恢复影子、清 Gen3 禁用位、`OPT_SM_TTU_EN`、速度选择、TPC0，以及
   `OPT_NVDEC_DISABLE / OPT_NVENC_DISABLE / 0x21274`。
4. v9 在所有 BAR0/fuse 工作之后、Windows handoff 之前，按 PCIe capability
   链找到 PCIe cap，确认 `DevCap.FLR`，执行标准 FLR 并恢复 BAR/config。
   Windows 启动时驱动直接初始化，**不再出现 Code 43**。
5. SYSTEM 开机任务在本机每次启动时：等待 `nvidia-smi`；若为 Code 43 则用
   `scripts/flr_30hx.ps1` 做兜底 FLR；重放 Gen2；再清理 BootOrder 并把
   `BootNext` 设为 EFI 入口，供下一次启动使用。只有兜底 Code 43 路径才会
   重启 Wallpaper Engine（EFI-FLR 路径不重启，由 Wallpaper Engine 自己
   在 dGPU 就绪后选择 NVIDIA）。

EFI 构建说明见 [efi/README.md](efi/README.md)；完整的排错历程见
[docs/EXPERIMENT-LOG.md](docs/EXPERIMENT-LOG.md)。

## 使用步骤（首次安装 / 回退）

0. **先备份**：`nvflash --save` 保存原始 VBIOS，创建系统还原点。不要在唯一
   主力工作机上直接试。
1. 构建（或准备）TU116 版 `cmp40-unlock-full.efi`（见 [efi/README.md](efi/README.md)）。
2. 把 EFI 放到 ESP 的 `\EFI\30HX\BOOTX64.EFI`。用 `tools/uefi_boot_helper.py`
   设一次性 `BootNext`（不修改 `BootOrder`）：
   ```powershell
   python tools\uefi_boot_helper.py --arm-oneshot '\EFI\30HX\BOOTX64.EFI' '30HX TU116 FullFuse+Video'
   ```
3. 重启，让 EFI 执行 FWSEC/Booter/fuse/FLR 并交棒 Windows；v9 正常情况下
   进入桌面时驱动已是 `Status=OK`，无 Code 43。
4. 如果使用了旧 EFI 或 EFI FLR 失败，设备可能显示 Code 43；用管理员
   PowerShell 跑兜底 FLR 并重启设备：
   ```powershell
   .\scripts\flr_30hx.ps1 -Apply -RestartPnp
   ```
5. 恢复 Gen2：
   ```powershell
   .\scripts\gen2_30hx.ps1 -Apply
   ```
6. 验证当前活跃状态：
   ```powershell
   .\scripts\verify_video_unlock.ps1
   ```
   预期 `RESULT: pass=9 fail=0`。
7. 看效果：运行 `scripts\verify_video_unlock.ps1` 或任意 NVENC 任务时，Windows
   任务管理器的 GPU 页面/性能计数器会出现 `videoencode` 占用。空闲时显存和
   利用率回到 0 是正常的；本卡没有接显示器。

### 每次开机自动重放（本机已实测）

1. 管理员运行 `.\scripts\install_gen2_task.ps1`，注册 SYSTEM 启动任务
   `\CMP30HX\CMP30HX-PCIeGen2-AutoStart`。
2. 运行一次 `python .\scripts\bootnext_arm.py`（或让任务运行一次）。它把
   `\EFI\30HX\BOOTX64.EFI` 放在 `Boot0004`，从 BootOrder 移除，并设置
   `BootNext=Boot0004`。
3. 重启。之后每次成功开机，任务会重新设置下一次的 `BootNext`。

**本机固件（MSI H81M-E33 V6.8）会在 BootNext 启动后改写 BootOrder**，
所以不能依赖把 EFI 固定排在 BootOrder 第一位；上面“每次重新 arm BootNext”
的闭环已经连续两次实际重启验证（`BootCurrent=4`、EFI FLR Ok、无 Code 43、
任务重新 arming 成功）。BootOrder 保持 Windows 原始顺序。

如果 EFI 卡住：长按电源，开机按 F11 选择 **Windows Boot Manager**。或准备
另一系统运行 `python scripts\uefi_boot_helper.py --cancel-next`，/或直接
删除 EFI 目录。

## 安全与限制

- 只改 **易失性 fuse-shadow**（`0x21100..0x21FFF`）和运行时 PCIe 寄存器；
  日志里 `FUSE_WDATA=0`，没有发过 fuse 永久写命令。断电/重启会恢复原厂。
- 仍可能导致：EFI 卡住、黑屏、Windows 驱动 Code 43、需要强制断电；请保持
  核显/另一张显示卡可用。反复异常断电本身有系统/硬件风险。
- 只在本机 **ASUS CMP 30HX、VBIOS `90.16.58.00.21`** 上验证；其它 VBIOS、
  其它批次、其它 GPU 未验证。Booter/FWSEC/元数据都按这张卡的 6 GiB 与
  TU116 几何编写；换卡/换 VBIOS 可能需要重新提取和改常量。
- 脚本假设 GPU 为 `01:00.0`、BAR0 对应 `0xF6000000`、WinRing0/inpoutx64
  可临时加载；你的机器可能需要调整。使用前备份并确认可回滚。
- 显示输出未解锁；Gen3 在测试主机上被 H81 平台限制。
- 不提供任何明示/默示担保。本仓库以 **GPL-2.0** 发布（为与
  nv-uefi-unlocker 的 GPL-2.0 保持兼容）；来自 Cyridd/cat3399/chenxluo 的
  MIT 部分保留其许可证副本。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 仓库结构

```
efi/       TU116 EFI 源码补丁、构建说明、FWSEC/Booter 提取脚本
scripts/   EFI FLR 兜底、Gen2、开机自动重放（BootNext arm）、验证、MMIO 探测
tools/     uefi_boot_helper.py（来自 cat3399，MIT）
docs/      结果与实验记录
evidence/  脱敏后的关键日志/寄存器读回/验证输出
licenses/  上游许可证副本
```

`scripts/` 中的 MMIO 脚本需要临时内核驱动文件；它们不在仓库内，请按
[tools/README.md](tools/README.md) 放置并核对 SHA-256。

## English summary

This is a single-card experimental port of Cyridd/cmpunlocker's volatile
fuse-shadow unlock to the CMP 30HX (TU116-100). On the tested ASUS CMP 30HX it
unlocks 22→24 SMs, NVDEC (H.264/HEVC/VP9), and NVENC (h264/hevc), plus PCIe
  Gen2; nothing is permanently written. A v9 EFI-side PCIe FLR lets the
  Windows driver start without Code 43, and a SYSTEM startup task re-arms a
  one-shot BootNext entry every boot to replay the EFI. Display output (DP/DVI)
  is not unlocked and Gen3 is blocked by the H81 test host. Do not use on a
  machine you cannot recover.

## Credits / 致谢

基于 [Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker)（MIT）的
TU106 实现做 TU116 移植；使用/参考
[physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker)
的 falcgen 与 TU116 资产提取路线；
[chenxluo/tu102-22g-uefi-unlock](https://github.com/chenxluo/tu102-22g-uefi-unlock)
的 VBIOS FWSEC 提取器；
[cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock)
的 UEFI BootNext helper；以及
[ngthaihoc/CMP30HXmodtoGEN2](https://github.com/ngthaihoc/CMP30HXmodtoGEN2)
的 30HX Gen2 序列。详细许可证与版权见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
