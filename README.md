# 续航天平 PowerBalance

一个面向 Android 的 Magisk 模块：电量低或息屏时自动给 CPU / GPU 降频省电，条件结束后按原值还原。

**当前版本：v2.7.10 / versionCode 22**

## 功能

- 电量低于阈值时自动限制 CPU 最大频率，回充后自动恢复。
- 息屏后按配置降频，亮屏后恢复。
- CPU 按 `cpufreq/policy*` 自动发现，不绑定核心数或集群布局。
- GPU 支持 kgsl / Mali / g3d / gpufreq 等主流平台，自动识别；`*bus*` 节点自动排除。
- WALT 机型只在 `walt/hispeed_freq` 存在时处理，且只降不升，不会把原厂较低的 hispeed 抬高。
- 温度保护优先，高温时优先降频。
- 改动前备份原值，退出、卸载或关闭模块时还原；`0444` 节点会临时 `chmod` 再写回，并恢复原权限。
- 还原后立即回读，日志能区分“写入成功”和“被 ROM 立刻夹回”。
- 运行中修改 `gov_switch`、`core_off`、`gpu_devices` 后，下一轮自动重套用，不需要重启服务。
- 漂移修复：ROM 把 `max_freq` 改回更高时自动补写目标，只补高不补低；CPU 和 GPU 都覆盖。
- 目标稳定：state 保存原始目标，ROM 动态抬高 `scaling_min_freq` 时不会被“棘轮”改高；当前 max 更低时保持低频，不反向抬高。
- governor 回退：ROM 覆盖 governor 时本服务周期只降频，不再反复切换、不再重复刷日志。
- 运行中配置非法/未知键会立即告警并去重，不再只有启动时检查。
- WebUI：设备信息、15 节状态、运行日志、日志导出。
- WebUI：GitHub / 夸克更新入口，直达最新 Release 或夸克网盘。
- WebUI：service 存活探测，state 残留时提示“服务未运行”。
- WebUI：目标显示 `→ 目标`，目标低于当前 cap 时标记 `· 受限`。
- WebUI：页头/页脚保留酷安昵称；打赏二维码卡片式展示，二维码本身不含姓名、头像等个人信息。
- WebUI：微信打赏点按后自动保存 PNG 到相册，并尝试打开微信扫一扫；scheme 不可用时退回微信首页。
- WebUI：新增「漂移修复」开关，默认开启。

## 安装

1. 设备已安装 Magisk 20.4+。
2. 下载 `power-balance-magisk-v2.7.10.zip`。
3. 在 Magisk「模块 → 从本地安装」选择 zip，刷入后重启。
4. 打开模块 WebUI 调整阈值、轮询间隔和降频策略。

## 配置与日志

- 配置：`/data/adb/modules/power-balance/config`
- 运行日志：`/data/adb/modules/power-balance/service.log`
- WebUI「运行日志 → 导出」会写入 `Download/PowerBalance-log-时间.txt`。

## 下载

- 本地成品：`power-balance-magisk-v2.7.10.zip`
- GitHub 仓库：https://github.com/846926736/power-balance
- 夸克网盘：https://pan.quark.cn/s/d0f39f0fba86

## 验证

- v2.7.10 模块回归：51/51 通过。
- WebUI 回归：143/143 通过。
- 真机：OnePlus 7 Pro / Android 17 / Magisk 31.1，v2.7.10 服务已运行；GPU 目标修正为 345MHz，CPU 原始目标保持，ROM 锁频时只记录受限。
- 真机：OnePlus Ace 3 Pro / Android 16 / Magisk 31.1，确认安装最终 v2.7.10（关键文件哈希与 Release 包一致）；用户重启后服务自启、停用还原、重新启用均通过，ColorOS governor 回退路径正常。

## 说明

模块只写入 CPU 频率、调度器、部分大核在线状态和标准 devfreq GPU 频率节点；所有写入都经过白名单校验并可还原。不同 ROM 的节点命名可能有差异，识别不到时会跳过对应设备。通用性来自节点探测和缺失即跳过，不代表所有机型都已逐一实测。
