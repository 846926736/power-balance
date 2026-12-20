# 续航天平 PowerBalance

一个面向 Android 的 Magisk 模块：电量低或息屏时自动给 CPU / GPU 降频省电，条件结束后按原值还原。

**当前版本：v2.8.3 / versionCode 26**

作者：酷安@一颗初心 · 反馈群：QQ 517697821

## v2.8.3 重点

- **修复爱玩机工具箱冲突误报**：`WorkSettingPro` 只在 App 内真的开启调度后才提示，并注明依据（上次执行的调度模式 / 已导入调度脚本 / 开机自动套用调度配置）；未开启调度时不提示冲突。
- **自动感知开关变化**：在 App 内开启或关闭调度后，下一轮冲突巡检自动重扫，无需重启。
- **保留 v2.8.2 全部能力**：冲突模块检测（高风险 / 需留意两级，音量上键标记删除高风险模块）、默认配置可选、音量键快捷入口（音量下 = 酷安作者主页，音量上 = QQ 群 517697821）、WebUI 冲突模块卡片、恢复默认配置。
- **保留 v2.8.1 能力**：外部 CPU 调度器（Uperf）识别、ROM 更严限频静默累计、还原统一回读、KGSL 双节点同写同锁、5 秒 GPU 快速护栏、QQ 反馈群入口。

## 功能

- 电量低于阈值时自动限制 CPU 最大频率，回充后自动恢复。
- 息屏后按配置降频，亮屏后恢复。
- CPU 按 `cpufreq/policy*` 自动发现，不绑定核心数或集群布局。
- GPU 支持 kgsl / Mali / g3d / gpufreq 等主流平台，自动识别；`*bus*` 节点自动排除。
- 高通 KGSL 平台额外维护 `max_gpuclk`，与 devfreq `max_freq` 保持同一目标。
- 改动前备份原值，退出、卸载或关闭模块时还原；`0444` 节点会临时 `chmod` 再写回，并恢复原权限。
- 漂移修复：ROM 把 `max_freq` 改回更高时自动补写目标；ROM 压得更低时保持不抬高，只记健康摘要。
- GPU 快速护栏：服务激活时每 5 秒检查一次，只补高不补低。
- 外部 CPU 调度器（Uperf）：自动跳过 CPU 限频，只保留 GPU 限频；退出后自动恢复。
- 冲突模块检测：`conflict_scan.sh` 扫描已装模块并分级，结果写入日志与 WebUI；爱玩机工具箱仅在其 App 内开启调度时提示；只允许对冲突模块做禁用 / 删除 / 撤销。
- WebUI：设备信息、状态读取、运行日志、日志导出、运行健康、冲突模块、恢复默认配置、QQ 反馈群、GitHub / 夸克更新入口。
- WebUI：页头/页脚保留酷安昵称；打赏二维码卡片式展示。

## 安装

1. 设备已安装 Magisk 20.4+。
2. 下载 `power-balance-magisk-v2.8.3.zip`。
3. 在 Magisk「模块 → 从本地安装」选择 zip。刷入过程中有三道音量键选择（每题 8 秒，不按 = 默认）：
   1. 冲突模块：音量上 = 标记删除全部高风险模块；音量下 / 不按 = 全部保留；
   2. 配置：音量上 = 改用默认配置（原配置备份为 `config.bak`）；音量下 / 不按 = 保留原配置；
   3. 快捷入口：音量下 = 酷安作者主页；音量上 = QQ 群 517697821。
4. 重启后生效，打开模块 WebUI 调整阈值、轮询间隔和降频策略。

## 配置与日志

- 配置：`/data/adb/modules/power-balance/config`
- 运行日志：`/data/adb/modules/power-balance/service.log`（冲突巡检以 `conflict:` 开头）
- 健康摘要：`/data/adb/modules/power-balance/health`（只读展示，包含 `STRICT` / `STRICT_DETAIL` / `EXTCPU`）
- 节点护栏：`/data/adb/modules/power-balance/guard/`（15 分钟窗口过期自动失效）
- WebUI「运行日志 → 导出」会写入 `Download/PowerBalance-log-时间.txt`。

## 下载

- GitHub 仓库：https://github.com/846926736/power-balance
- 夸克网盘：https://pan.quark.cn/s/d0f39f0fba86

## 验证

- 模块回归：**69/69** 通过。
- WebUI 回归：**194/194** 通过。
- 真机 OnePlus 7 Pro / Android 17：安装向导提示 WorkSettingPro「爱玩机工具箱已开启调度（上次执行：均衡模式）」；重启后服务 pid 1950，原配置保留，限频生效，`conflict: detected high=0 medium=1`。
- 真机 OnePlus Ace 3 Pro / Android 17：安装向导与运行中均不再提示 WorkSettingPro；重启后服务 pid 3376，`STATE gov`（vendor scx walt uag 下仅限频），CPU/GPU 限频生效，`conflict: none detected`。

## 说明

模块只写入 CPU 频率、调度器、部分大核在线状态、标准 devfreq GPU 频率节点和 KGSL `max_gpuclk`；所有写入都经过白名单校验并可还原。冲突判定基于已知模块名单、关键词与（对爱玩机工具箱）App 内调度痕迹，属于启发式规则，可能存在漏判或误判；“需留意”级别只提示、默认不改动。不同 ROM 的节点命名可能有差异，识别不到时会跳过对应设备。