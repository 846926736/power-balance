# 续航天平 PowerBalance

一个面向 Android 的 Magisk 模块：电量低或息屏时自动给 CPU / GPU 降频省电，条件结束后按原值还原。

**当前版本：v2.8.1 / versionCode 24**

## v2.8.1 重点

- **ROM 更严限频日志降噪**：ROM/温控把上限压得比目标更低时不再进/出写 `drift` 日志，只累计到 `health` 的 `STRICT` / `STRICT_DETAIL`，WebUI 直接显示“ROM 更严 N 项”。
- **还原回读更准确**：先完成全部阶段写回（`max_freq` 先于 KGSL `max_gpuclk`）再统一回读，避免联动节点导致误报 `ROM clamped`。
- **外部 CPU 调度器接管**：识别运行中的 Uperf 或已启用的 `/data/adb/modules/uperf`，自动跳过 CPU 限频、只保留 GPU，并在 WebUI 标记“外部接管 / uperf · 跳过 CPU”；外部调度器退出后自动恢复 CPU 限频。
- **WebUI QQ 反馈群**：新增 QQ 群卡片与页脚入口，群号 **517697821**；点击拉起 QQ 群名片，未装 QQ 时提示搜索群号。
- **保留 v2.8.0 全部能力**：KGSL 双节点同写同锁、5 秒 GPU 快速护栏、权限备份还原、漂移日志聚合、运行健康卡片、节点护栏退避、厂商 governor 预检、配置热重套用。

## 功能

- 电量低于阈值时自动限制 CPU 最大频率，回充后自动恢复。
- 息屏后按配置降频，亮屏后恢复。
- CPU 按 `cpufreq/policy*` 自动发现，不绑定核心数或集群布局。
- GPU 支持 kgsl / Mali / g3d / gpufreq 等主流平台，自动识别；`*bus*` 节点自动排除。
- 高通 KGSL 平台额外维护 `max_gpuclk`，与 devfreq `max_freq` 保持同一目标。
- WALT 机型只在 `walt/hispeed_freq` 存在时处理，且只降不升。
- 温度保护优先，高温时优先降频。
- 改动前备份原值，退出、卸载或关闭模块时还原；`0444` 节点会临时 `chmod` 再写回，并恢复原权限。
- 还原全部写回后统一回读，日志能区分“写入成功”和“最终仍被 ROM 夹回”。
- 运行中修改 `gov_switch`、`core_off`、`gpu_devices` 后，下一轮自动重套用，不需要重启服务。
- 漂移修复：ROM 把 `max_freq` 改回更高时自动补写目标，只补高不补低；ROM 压得更低时保持不抬高并只记健康摘要。
- GPU 快速护栏：服务激活时每 5 秒检查一次，只补高不补低，目标低于 min 时跳过。
- 外部 CPU 调度器（Uperf）：自动跳过 CPU 限频，只保留 GPU 限频，避免与外部调度器拉锯；退出后自动恢复。
- 目标稳定：state 保存原始目标，ROM 动态抬高 `scaling_min_freq` 时不会被“棘轮”改高；当前 max 更低时保持低频，不反向抬高。
- 厂商 governor 回退：`uag/walt/scx` 存在时本服务周期只降频，不再反复切换、不再重复刷日志。
- WebUI：设备信息、状态读取、运行日志、日志导出、运行健康（含 ROM 更严与外部接管）、QQ 反馈群、GitHub / 夸克更新入口。
- WebUI：service 存活探测，state 残留时提示“服务未运行”。
- WebUI：页头/页脚保留酷安昵称；打赏二维码卡片式展示，二维码本身不含姓名、头像等信息。

## 安装

1. 设备已安装 Magisk 20.4+。
2. 下载 `power-balance-magisk-v2.8.1.zip`。
3. 在 Magisk「模块 → 从本地安装」选择 zip，刷入后重启。刷入过程中可按音量键：下键看作者主页，上键进 QQ 群。
4. 打开模块 WebUI 调整阈值、轮询间隔和降频策略。

## 配置与日志

- 配置：`/data/adb/modules/power-balance/config`
- 运行日志：`/data/adb/modules/power-balance/service.log`
- 健康摘要：`/data/adb/modules/power-balance/health`（只读展示，不参与还原；包含 `STRICT` / `STRICT_DETAIL` / `EXTCPU`）
- 节点护栏：`/data/adb/modules/power-balance/guard/`（15 分钟窗口过期自动失效；卸载随模块目录删除）
- WebUI「运行日志 → 导出」会写入 `Download/PowerBalance-log-时间.txt`。

## 下载

- 本地成品：`power-balance-magisk-v2.8.1.zip`
- GitHub 仓库：https://github.com/846926736/power-balance
- 夸克网盘：https://pan.quark.cn/s/d0f39f0fba86

## 验证

- 模块回归：**63/63** 通过。
- WebUI 回归：**169/169** 通过。
- 真机 OnePlus Ace 3 Pro / Android 17 / Magisk 31.1：v2.8.1 服务 pid 3368，`STATE gov`，`GOV vendor:scx walt uag`；`STRICT` 在 75 秒内 1→2 递增且 `service.log` 仅 6 行无新增 drift；policy7 当前 2169600 < 目标 2438400，GPU `max_freq` / `max_gpuclk` 均 629000000、权限 444。
- 真机 OnePlus 7 Pro / Android 17 / Magisk 31.1：v2.8.1 服务 pid 2015，启动即识别 Uperf，`STATE external`、`EXTCPU uperf`、`service.log` 7 行无 CPU clamped；`state` 只含 GPU 目标，`max_freq` / `max_gpuclk` 均 345000000、权限 444。
- QQ 深链：Ace 3 Pro 上 `cmd package resolve-activity` 解析到 `com.tencent.mobileqq/.activity.JumpActivity`；7 Pro 未安装 QQ 时 WebUI 回退提示搜索群号 517697821。

## 说明

模块只写入 CPU 频率、调度器、部分大核在线状态、标准 devfreq GPU 频率节点和 KGSL `max_gpuclk`；所有写入都经过白名单校验并可还原。不同 ROM 的节点命名可能有差异，识别不到时会跳过对应设备。通用性来自节点探测和缺失即跳过，不代表所有机型都已逐一实测。
