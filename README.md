# 续航天平 PowerBalance

一个面向 Android 的 Magisk 模块：电量低、息屏或在设定时间段内自动给 CPU / GPU 降频省电，条件结束后按原值还原。

**当前版本：v2.8.6 / versionCode 29**（本轮未改版本号）

作者：酷安@一颗初心 · QQ 反馈群：**517697821**

## v2.8.6 本轮升级重点

- **定时按星期运行**：三个时段各自可选运行日（周一至周日按钮 + 每天/工作日/周末预设），跨午夜时段按开始日判断。
- **定时跳过节假日**：新增开关与节假日列表，支持 `YYYY-MM-DD`、`MM-DD`（每年）和完整日期区间；内置 2027 年法定节假日（依据国办发明电〔2026〕10 号），可按需增删。
- **省电统计「本次充电后」**：单独记录本次拔电后的累计省电时长与进入次数，充电 / 已充满 / 接电源自动清零并暂停，「重置省电统计」同步清空。
- **排除名单显示应用名**：内置 `applabel.dex` 在 root 下读取系统应用名，选择器双行显示「应用名 + 包名」，搜索同时匹配两者；不可用时自动回退纯包名列表。
- **首屏性能优化**：移除动态光斑、模糊光晕、网格遮罩、滚动渐显/透明入场等重特效，改为静态渐变背景，打开 WebUI 不再先黑屏卡顿再出画面，保留暗色科技风与交互动画。
- **沿用上一轮 v2.8.6 改动**：节点写入读回确认 + 退避重试一次、ROM 夹频日志按轮去重、日志 5 种筛选 + 200 行尾部、`log_lines` 可调、累计超 24 小时按天显示、时段徽标高亮等。

## 功能

- 三种模式：`battery`（低电量且未充电时省电）/ `always`（常驻省电）/ `off`（关闭）。
- 三档力度：轻度 / 均衡 / 激进；CPU 按 `cpufreq/policy*` 自动发现，不绑定核心数或集群布局。
- 息屏省电：`screen_off_save=1` 时息屏即按档位省电（与定时时段独立）。
- 多时段定时：最多 3 组独立时间窗；`sched_off_only=1`（默认）时仅息屏生效，亮屏恢复原模式/档位，再息屏自动再切入；排除名单 App 在前台时仍跳过（高温保护除外）。每个时段可单独限定星期，开启跳节假日后按列表跳过节假日。
- GPU 支持 kgsl / Mali / g3d / gpufreq 等主流平台自动识别，总线/内存类节点自动排除；高通 KGSL 平台同步维护 `max_gpuclk`。
- 改动前备份原值，退出、卸载、关闭模块时按原值还原；切档使用 `restore_keep` 保留原备份。`0444` 节点临时 `chmod` 写回后恢复原权限。
- 写入健壮性：写入失败先读回确认，退避重试一次；仍失败才 `chmod 644` 回退与整轮回滚。
- 漂移修复与 ROM 自适应：ROM 抬高 `max_freq` 时按节流补写（只补高不补低）；ROM 压得更低时保持不抬高；`max=min` 归为 ROM 下限信息提示不刷日志。
- 外部调度与 ROM 自管识别：Uperf 等外部 CPU 调度器工作时跳过 CPU 限频；ROM 自带 `uag` / `walt` / `scx` 时进入纯降频模式，不抢 governor。
- 冲突模块检测：扫描已装模块分「高风险 / 需留意」两级（爱玩机工具箱需存在真实调度脚本才提示），WebUI 可禁用 / 删除 / 撤销，绝不自动处理。
- WebUI：设备与频率视图、运行健康（含定时实时状态）、冲突模块、多时段定时（星期/节假日）、运行日志（筛选 + 导出 + 保留行数）、恢复默认配置、重置省电统计、QQ 群、更新入口；前台排除名单支持应用名显示与搜索；页头页脚保留酷安昵称。

## 安装

1. 设备已安装 Magisk 20.4+（或兼容的 KernelSU / APatch）。
2. 下载 `power-balance-magisk-v2.8.6.zip`。
3. 在 Magisk「模块 → 从本地安装」选择 zip。刷入过程有三道音量键选择（每题 8 秒，不按 = 默认保留）：
   1. 冲突模块：音量上 = 标记删除全部高风险模块；音量下 / 不按 = 全部保留；
   2. 配置：音量上 = 改用默认配置（原配置备份为 `config.bak`）；音量下 / 不按 = 保留原配置并补齐新键（全新安装直接用默认配置）；
   3. 快捷入口：音量下 = 打开酷安作者主页；音量上 = 加入 QQ 群 517697821。
4. 重启后生效，打开模块 WebUI 调整参数。

## 配置键说明（新增与定时）

| 配置键 | 说明 | 默认值 |
|---|---|---|
| `log_lines` | 运行日志保留行数（10–5000） | `500` |
| `sched_off_only` | 1 = 时段内仅息屏生效；0 = 到点直接生效 | `1` |
| `sched_enable` / `sched_start` / `sched_end` / `sched_level` | 时段 1 开关 / 开始 / 结束 / 档位 | `0` / `23:00` / `07:00` / `extreme` |
| `sched2_enable` / `sched2_start` / `sched2_end` / `sched2_level` | 时段 2 开关 / 开始 / 结束 / 档位 | `0` / `12:30` / `14:00` / `extreme` |
| `sched3_enable` / `sched3_start` / `sched3_end` / `sched3_level` | 时段 3 开关 / 开始 / 结束 / 档位 | `0` / `18:00` / `19:00` / `balanced` |
| `sched_days` / `sched2_days` / `sched3_days` | 运行日掩码 0–127（bit0=周一…bit6=周日，127=每天，31=工作日，96=周末） | `127` |
| `sched_skip_holidays` | 1 = 命中节假日列表的日期跳过定时；0 = 不跳过 | `0` |
| `sched_holidays` | 节假日列表，逗号分隔，支持 `YYYY-MM-DD`、`MM-DD`（每年）、`YYYY-MM-DD~YYYY-MM-DD` | 2027 年法定节假日 |

- 时间段支持跨午夜（如 `23:00`–`07:00`），起点等于终点视为关闭该时段；跨午夜时段按窗口开始日判断星期与节假日。
- `health` 文件中 `SCHED` 行可查看当前定时状态：`off`、`idle (off-only=1)`、`idle (off-only=1, skip:holiday:1)`、`slotN ... active(screen-off)`、`slotN ... paused:screen-on`。

## 配置与日志路径

- 配置：`/data/adb/modules/power-balance/config`
- 运行日志：`/data/adb/modules/power-balance/service.log`（自动按 `log_lines` 截断）
- 健康摘要：`/data/adb/modules/power-balance/health`
- 总省电统计：`/data/adb/modules/power-balance/stats`；本次充电后统计：`/data/adb/modules/power-balance/stats_charge`
- 应用名读取：`/data/adb/modules/power-balance/applabel.dex`
- 节点备份：`/data/adb/modules/power-balance/backup/`
- WebUI「运行日志 → 导出」会写入 `Download/PowerBalance-log-时间.txt`。

## 下载

- GitHub 发布页（v2.8.6）：https://github.com/846926736/power-balance/releases/tag/v2.8.6
- GitHub 仓库：https://github.com/846926736/power-balance
- 夸克网盘：https://pan.quark.cn/s/d0f39f0fba86

## 验证

- 模块沙箱回归：**100/100** 通过；WebUI 回归：**322/322** 通过。
- `applabel.dex` 静默版双机真机实测通过（7 Pro 46 项、Ace 3 Pro 125 项，与 `pm list packages -3` 一致，中文应用名正常）。
- 新包已在一加 7 Pro 与一加 Ace 3 Pro 双机覆盖安装并重启验证通过：版本与文件 MD5 一致，原定时时段保留并补齐新键，启动日志 0 报错，`health` 显示 `SCHED` 状态，`stats_charge` 正常生成并累计；7 Pro 实测息屏进入午间时段切 `extreme`、亮屏恢复 `balanced`。

## 校验

- `power-balance-magisk-v2.8.6.zip`（119859 字节）
  SHA-256：`6e80c7132131c0c9bf18fade2c05caab418f0ea623c430442c227d5b6c4dc269`
- `power-balance-src-v2.8.6.tar.gz`（163195 字节）
  SHA-256：`c6599e668957100336fe8b4ee5e2cd14026c3a112af7dfe330d16b38edd44fa4`
