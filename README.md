# 续航天平 PowerBalance

一个面向 Android 的 Magisk 模块：电量低或息屏时自动给 CPU / GPU 降频省电，条件结束后按原值还原。

**当前版本：v2.8.0 / versionCode 23**

## 2.8.0 修复版重点

- **KGSL 双节点同写同锁**：GPU 限频时同时写 `devfreq/*/max_freq` 和 `kgsl/kgsl-3d0/max_gpuclk`，一起备份、一起还原，并设为 `0444` 只读，避免 ColorOS 从 KGSL 侧把 `max_freq` 带回 903MHz。
- **5 秒 GPU 快速护栏**：复用主循环已有的 5 秒分段唤醒，轮询间隙发现 GPU 被抬高就立即补回并重新上锁；不增加额外唤醒。
- **权限可逆**：备份里记录 GPU 节点原权限，还原时先写值再恢复权限；兼容 2.8.0 初版的两行旧备份。
- **还原链路补齐**：`restore_all` 增加 `max_gpuclk` 阶段，GPU 原子回滚同时还原 `max_freq`、`min_freq`、`max_gpuclk`。
- **安装向导快捷入口**：刷入等待的 10 秒里，音量下键打开酷安作者主页，音量上键跳转 QQ 反馈群 517697821；不按直接继续，不阻塞安装。
- **保留 v2.8.0 全部能力**：漂移日志聚合、运行健康卡片、节点护栏退避、厂商 governor 预检、原始目标不被 min 棘轮顶高、配置热重套用。

## 功能

- 电量低于阈值时自动限制 CPU 最大频率，回充后自动恢复。
- 息屏后按配置降频，亮屏后恢复。
- CPU 按 `cpufreq/policy*` 自动发现，不绑定核心数或集群布局。
- GPU 支持 kgsl / Mali / g3d / gpufreq 等主流平台，自动识别；`*bus*` 节点自动排除。
- 高通 KGSL 平台额外维护 `max_gpuclk`，与 devfreq `max_freq` 保持同一目标。
- WALT 机型只在 `walt/hispeed_freq` 存在时处理，且只降不升。
- 温度保护优先，高温时优先降频。
- 改动前备份原值，退出、卸载或关闭模块时还原；`0444` 节点会临时 `chmod` 再写回，并恢复原权限。
- 还原后立即回读，日志能区分“写入成功”和“被 ROM 立刻夹回”。
- 运行中修改 `gov_switch`、`core_off`、`gpu_devices` 后，下一轮自动重套用，不需要重启服务。
- 漂移修复：ROM 把 `max_freq` 改回更高时自动补写目标，只补高不补低；CPU 和 GPU 都覆盖。
- GPU 快速护栏：服务激活时每 5 秒检查一次，只补高不补低，目标低于 min 时跳过。
- 目标稳定：state 保存原始目标，ROM 动态抬高 `scaling_min_freq` 时不会被“棘轮”改高；当前 max 更低时保持低频，不反向抬高。
- 厂商 governor 回退：`uag/walt/scx` 存在时本服务周期只降频，不再反复切换、不再重复刷日志。
- WebUI：设备信息、15 节状态、运行日志、日志导出、运行健康、GitHub / 夸克更新入口。
- WebUI：service 存活探测，state 残留时提示“服务未运行”。
- WebUI：页头/页脚保留酷安昵称；打赏二维码卡片式展示，二维码本身不含姓名、头像等信息。

## 安装

1. 设备已安装 Magisk 20.4+。
2. 下载 `power-balance-magisk-v2.8.0-fix2.zip`。
3. 在 Magisk「模块 → 从本地安装」选择 zip，刷入后重启。刷入过程中可按音量键：下键看作者主页，上键进 QQ 群。
4. 打开模块 WebUI 调整阈值、轮询间隔和降频策略。

## 配置与日志

- 配置：`/data/adb/modules/power-balance/config`
- 运行日志：`/data/adb/modules/power-balance/service.log`
- 健康摘要：`/data/adb/modules/power-balance/health`（只读展示，不参与还原）
- 节点护栏：`/data/adb/modules/power-balance/guard/`（15 分钟窗口过期自动失效；卸载随模块目录删除）
- WebUI「运行日志 → 导出」会写入 `Download/PowerBalance-log-时间.txt`。

## 下载

- 本地成品：`power-balance-magisk-v2.8.0-fix2.zip`
- GitHub 仓库：https://github.com/846926736/power-balance
- 夸克网盘：https://pan.quark.cn/s/d0f39f0fba86

## 验证

- 模块回归：60/60 通过。
- WebUI 回归：153/153 通过。
- 安装向导：音量下 / 音量上 / 未装酷安 / 未装 QQ / 不按键 五个分支模拟通过。
- 真机：OnePlus Ace 3 Pro / Android 17 / Magisk 31.1，KGSL 双节点 `629MHz` / `444`，模拟 ColorOS 抬回 `903MHz` 后 12 秒内被快速护栏补回；停服务后回到 `903MHz` / `644`。
- 真机：OnePlus 7 Pro / Android 17 / Magisk 31.1，KGSL 双节点 `345MHz` / `444`，`max_gpuclk` 被抬到 `585MHz` 后 25 秒内补回；停服务后回到 `585MHz` / `644`。
- 重启复核：两台设备重启后自动拉起 v2.8.0；Ace 10:55:08、7 Pro 10:55:20 复核均为 `444`，持续锁定。
- 运行中注入：10:55:55 把两机 GPU 节点改回高频，Ace 约 1 秒、7 Pro 12 秒内被快速护栏补回并重新上锁。

## 说明

模块只写入 CPU 频率、调度器、部分大核在线状态、标准 devfreq GPU 频率节点和 KGSL `max_gpuclk`；所有写入都经过白名单校验并可还原。不同 ROM 的节点命名可能有差异，识别不到时会跳过对应设备。通用性来自节点探测和缺失即跳过，不代表所有机型都已逐一实测。
