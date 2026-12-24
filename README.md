# 续航天平 PowerBalance

一个面向 Android 的 Magisk 模块：电量低、息屏或到设定时间段时自动给 CPU / GPU 降频省电，条件结束后按原值还原。

**当前版本：v2.8.4 / versionCode 27**

作者：酷安@一颗初心 · 反馈群：QQ 517697821

## v2.8.4 重点

- **新增定时档位（夜间模式）**：设定时间段内自动切到指定档位（轻度 / 均衡 / 激进，默认激进），结束后自动回到原模式与原档位；支持跨午夜（如 `23:00`–`07:00`），WebUI 新增「定时档位」卡片。
- **冲突日志去重**：冲突结果只在变化时写日志，不再每次巡检重复打印 `conflict: none detected`。
- **爱玩机工具箱判定收紧**：只在存在开机自动套用脚本（`preferredPowercfg.sh`）或已导入调度脚本（`YcPattern/powercfg.sh`）时提示冲突，仅有 `lastUseYcMode` 历史记录不再误报。
- **修复还原后「运行健康」短暂空白**：还原删除 `health` 时同步清零健康签名，紧接着重新套用会立即重写 `health`。
- **切档日志更直观**：档位变化记录为 `level changed balanced -> extreme; re-applying from originals`。
- **默认配置**：沿用一加 7 Pro 当前在用设置（`mode=always`、`level=balanced`、`threshold=80`、`screen_off_save=1`、`gov_switch=1`、`poll=55`），定时档位默认关闭。

## 功能

- 三种模式：`battery`（电量低于阈值且未充电时省电）/ `always`（常驻省电）/ `off`（关闭）。
- 三档力度：轻度 / 均衡 / 激进；CPU 按 `cpufreq/policy*` 自动发现，不绑定核心数或集群布局。
- 息屏省电：息屏后降频，亮屏恢复。
- 定时档位：时间段内强制省电并切指定档位，不受充电状态限制；排除名单 App 在前台时仍跳过（高温保护除外），`mode=off` 时不生效。
- GPU 支持 kgsl / Mali / g3d / gpufreq 等主流平台自动识别，`*bus*` 节点自动排除；高通 KGSL 平台同步维护 `max_gpuclk`。
- 改动前备份原值，退出、卸载、关闭模块或切档重套用时按原值还原；`0444` 节点临时 `chmod` 写回后恢复原权限。
- 漂移修复：ROM 抬高 `max_freq` 时补写目标（只补高不补低）；ROM 压得更低时保持不抬高。
- GPU 快速护栏：服务激活时每 5 秒检查一次，只补高不补低。
- 外部调度与 ROM 自管识别：Uperf 等外部 CPU 调度器在前台时跳过 CPU 限频只留 GPU 限频；ROM 自带 `uag` / `walt` / `scx` 时进入纯降频模式，不抢 governor。
- 冲突模块检测：`conflict_scan.sh` 扫描已装模块并分「高风险 / 需留意」两级，只提示不自动处理；WebUI 可禁用 / 删除 / 撤销。
- WebUI：设备信息、状态读取、频率视图、运行健康、冲突模块、定时档位、运行日志与导出、恢复默认配置、QQ 反馈群、GitHub / 夸克更新入口；页头页脚保留酷安昵称。

## 安装

1. 设备已安装 Magisk 20.4+（或 KernelSU）。
2. 下载 `power-balance-magisk-v2.8.4.zip`。
3. 在 Magisk「模块 → 从本地安装」选择 zip。刷入过程中有三道音量键选择（每题 8 秒，不按 = 默认）：
   1. 冲突模块：音量上 = 标记删除全部高风险模块；音量下 / 不按 = 全部保留；
   2. 配置：音量上 = 改用默认配置（原配置备份为 `config.bak`）；音量下 / 不按 = 保留原配置并补齐新键（全新安装直接用默认配置）；
   3. 快捷入口：音量下 = 酷安作者主页；音量上 = QQ 群 517697821。
4. 重启后生效，打开模块 WebUI 调整参数；需要夜间自动激进时，在「定时档位」里打开开关并设好起止时间。

## 配置与日志

- 配置：`/data/adb/modules/power-balance/config`
- 定时档位配置键：`sched_enable`（0/1）、`sched_start`（HH:MM）、`sched_end`（HH:MM）、`sched_level`（light/balanced/extreme）
- 运行日志：`/data/adb/modules/power-balance/service.log`（冲突巡检以 `conflict:` 开头）
- 健康摘要：`/data/adb/modules/power-balance/health`
- 节点护栏：`/data/adb/modules/power-balance/guard/`
- WebUI「运行日志 → 导出」会写入 `Download/PowerBalance-log-时间.txt`。

## 下载

- GitHub 仓库：https://github.com/846926736/power-balance
- 夸克网盘：https://pan.quark.cn/s/d0f39f0fba86

## 验证

- 模块回归：**76/76** 通过。
- WebUI 回归：**206/206** 通过。
- 真机 OnePlus 7 Pro：覆盖安装后运行 7 小时以上，`service.log` 共 32 行、无报错；夜间档实测进入 `extreme`（policy0 300000）并在关闭后还原 `balanced`（policy0 1113600，`min_freq` 还原 576000），`health` 正常重写。
- 真机 OnePlus Ace 3 Pro：运行 7 小时以上，`service.log` 仅 7 行（`conflict: none detected` 只记录一次），`STATE gov`（vendor scx walt uag 下纯降频），各集群上限稳定保持在均衡目标。

## 说明

模块只写入 CPU 频率、调度器、部分大核在线状态、标准 devfreq GPU 频率节点和 KGSL `max_gpuclk`；所有写入都经过白名单校验并可还原。冲突判定基于已知模块名单、关键词与（对爱玩机工具箱）调度脚本痕迹，属于启发式规则，可能存在漏判；“需留意”级别只提示、默认不改动。不同 ROM 的节点命名可能有差异，识别不到时会跳过对应设备。
