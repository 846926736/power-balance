# 续航天平 PowerBalance

一个面向 Android 的 Magisk 模块：电量低或息屏时自动给 CPU / GPU 降频省电，条件结束后按原值还原。

**当前版本：v2.7.8 / versionCode 20**

## 功能

- 电量低于阈值时自动限制 CPU 最大频率，回充后自动恢复。
- 息屏后按配置降频，亮屏后恢复。
- CPU 按 `cpufreq/policy*` 自动发现，不绑定核心数或集群布局。
- GPU 支持 kgsl / Mali / g3d / gpufreq 等主流平台，自动识别；`*bus*` 节点自动排除。
- WALT 机型只在 `walt/hispeed_freq` 存在时处理，且只降不升，不会把原厂较低的 hispeed 抬高。
- 温度保护优先，高温时优先降频。
- 改动前备份原值，退出、卸载或关闭模块时还原。
- 运行中修改 `gov_switch`、`core_off`、`gpu_devices` 后，下一轮自动重套用，不需要重启服务。
- governor 被 ROM 改回时记录 `drift:` 日志，只诊断、不回写。
- 写节点前读回当前值，相同值直接跳过，减少无效 sysfs 写入。
- 配置非法/越界时回退安全默认值，并在 `service.log` 记录告警。
- WebUI：设备信息、15 节状态、运行日志、日志导出。
- WebUI：GitHub / 夸克更新入口，直达最新 Release 或夸克网盘。
- WebUI：service 存活探测，state 残留时提示“服务未运行”。
- WebUI：页头/页脚保留酷安昵称；打赏二维码卡片式展示，二维码本身不含姓名、头像等个人信息。
- WebUI：微信打赏点按后自动保存 PNG 到相册，并尝试打开微信扫一扫；scheme 不可用时退回微信首页。

## 安装

1. 设备已安装 Magisk 20.4+。
2. 下载 `power-balance-magisk-v2.7.8.zip`。
3. 在 Magisk「模块 → 从本地安装」选择 zip，刷入后重启。
4. 打开模块 WebUI 调整阈值、轮询间隔和降频策略。

## 配置与日志

- 配置：`/data/adb/modules/power-balance/config`
- 运行日志：`/data/adb/modules/power-balance/service.log`
- WebUI「运行日志 → 导出」会写入 `Download/PowerBalance-log-时间.txt`。

## 下载

- 本地成品：`power-balance-magisk-v2.7.8.zip`
- GitHub 仓库：https://github.com/846926736/power-balance
- 夸克网盘：https://pan.quark.cn/s/d0f39f0fba86

## 验证

- v2.7.8 模块回归：40/40 通过。
- WebUI 回归：139/139 通过。
- v2.7.7 实机：OnePlus Ace 3 Pro / Android 17 / Magisk 31.1；v2.7.8 尚未重新真机刷入。
- 本轮新增 T29 非法配置告警、T30 相同目标值跳过写入。

## 说明

模块只写入 CPU 频率、调度器、部分大核在线状态和标准 devfreq GPU 频率节点；所有写入都经过白名单校验并可还原。不同 ROM 的节点命名可能有差异，识别不到时会跳过对应设备。通用性来自节点探测和缺失即跳过，不代表所有机型都已逐一实测。
