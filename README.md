# CMP 30HX (TU116) 易失性解锁实验

**ASUS CMP 30HX / TU116-100 的 pre-OS fuse-shadow 解锁实验。**

GitHub: <https://github.com/pw066750-dotcom/cmp30hx-tu116-unlock>

已在一张 CMP 30HX 上实测得到：**22→24 SM、NVDEC 硬解（H.264/HEVC/VP9）、
NVENC 硬编（H.264/HEVC）以及 PCIe Gen2 x16**。全部为易失性修改，**不刷
VBIOS、不写 OTP/永久熔丝**；每次重启后自动恢复原厂状态，需要重新执行解锁流程。

> 状态：**单卡、单次启动路径的实验性成果**。显示输出（DP/DVI）尚未解锁；
> PCIe Gen3 因本机 H81 主板最高只支持 Gen2 而无法验证。不是 NVIDIA/ASUS
> 官方支持的操作，也不是生产级工具。请先读完 [安全与限制](#安全与限制)。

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
- [v8 EFI 的 FUSE 成功日志](evidence/pre-efi/L0000008.LOG)：`FUSE_SHADOWS ...
  sms=24 ...`、`CMPUNLOCKER-FUSE: RESULT Ok(())`
- [FLR 后 fuse 读回](evidence/mmio/post-v8-afterflr-fuses.json)
- [验证脚本运行结果](evidence/post-unlock/verify-script-run.txt)（9/9 通过）
- [CUDA 设备属性](evidence/post-unlock/cuda-device.json)
- [FLR 恢复日志](evidence/flr/flr-20261227-103912.log)
- 逐项 FFmpeg 日志：[verify-20261227-105638](evidence/post-unlock/verify-20261227-105638)

**没做到的：**

- **显示输出未解锁。** `OPT_DISPLAY_DISABLE` 仍为 1，PDISP/显示相关一直没改；
  当前系统仍由 Intel 核显输出。DP 和 DVI 的显示引擎解锁是后续独立课题。
- **Gen3 未实现/无法验证。** 本机 root port 的 `LnkCap/LnkCap2` 最高只支持
  Gen2（`nvidia-smi Host Max=2`）。即使 GPU 侧清掉 Gen3 禁用位，主机也只能
  训练到 Gen2。
- **还没有自动化成每次开机无感生效。** 当前解锁后 Windows 会先报 Code 43，
  需要运行 `scripts/flr_30hx.ps1 -Apply -RestartPnp` 才恢复驱动；之后
  `scripts/gen2_30hx.ps1 -Apply` 恢复 Gen2。每一步可回退。

## 工作原理

1. UEFI 启动一次自定义 `cmp40-unlock-full.efi`（TU116 适配版，基于
   Cyridd/cmpunlocker v3.2.0 源码）。
2. EFI 执行 FWSEC → 加载 TU116 Booter → 通过 falcgen 的四门 payload 打开
   `DEBUGCTRL_PLM / FLOORSWEEP_PLM / XVE_B_PLM / XP3G_PLM`。
3. 运行 Cyridd 的 fuse-shadow 阶段：Row0/1 re-sense、`EN_SW_OVERRIDE=1`、
   恢复影子、清 Gen3 禁用位、`OPT_SM_TTU_EN`、速度选择、TPC0，以及
   `OPT_NVDEC_DISABLE / OPT_NVENC_DISABLE / 0x21274`。
4. Windows 首次启动时设备因残留状态返回 Code 43。用 PCIe FLR（`DevCap
   bit28=1`, `FLR Capable`）→ `pnputil /restart-device`，驱动重新初始化后
   发现 fuse-shadow 仍然生效。
5. 再运行 Gen2 运行时脚本把链路重训到 Gen2 x16。

EFI 构建说明见 [efi/README.md](efi/README.md)；完整的排错历程见
[docs/EXPERIMENT-LOG.md](docs/EXPERIMENT-LOG.md)。

## 使用步骤（与原实验一致）

0. **先备份**：`nvflash --save` 保存原始 VBIOS，创建系统还原点。不要在唯一
   主力工作机上直接试。
1. 构建（或准备）TU116 版 `cmp40-unlock-full.efi`（见 [efi/README.md](efi/README.md)）。
2. 把 EFI 放到 ESP 的 `\EFI\30HX\BOOTX64.EFI`。用 `tools/uefi_boot_helper.py`
   设一次性 `BootNext`（不修改 `BootOrder`）：
   ```powershell
   python tools\uefi_boot_helper.py --arm-oneshot '\EFI\30HX\BOOTX64.EFI' '30HX TU116 FullFuse+Video'
   ```
3. 重启，让 EFI 执行 FWSEC/Booter/fuse 阶段并交棒 Windows。此时驱动可能报
   Code 43，这是预期中间状态。
4. 用管理员 PowerShell 跑 FLR 并重启设备：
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

**重启以后解锁消失。** 如果要在每次开机自动重放，目前还缺“fuse 完成后自动
FLR”这一层；这一步尚在整理（见 TODO）。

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
scripts/   FLR 修复、Gen2 运行时解锁、验证、MMIO 探测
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
Gen2; nothing is permanently written. Windows boots with Code 43 until a PCIe
FLR is applied; the unlock disappears on reboot. Display output (DP/DVI) is
not unlocked and Gen3 is blocked by the H81 test host. Do not use on a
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
