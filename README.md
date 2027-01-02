# 续航天平 PowerBalance

一个面向 Android 的 Magisk 模块：电量低、息屏或在设定时间段内自动给 CPU / GPU 降频省电，条件结束后按原值还原。

**当前版本：v2.8.7 / versionCode 30**

作者：酷安@一颗初心 · QQ 反馈群：**517697821**

## v2.8.7 升级重点

- **后台自身耗电优化**：定时窗口外不再全天每 5 秒空醒一次；定时窗口内分段休眠改为 10 秒复检，空闲 / 仅 GPU 护栏改为 15 秒，窗口外按轮询间隔休眠。
- **息屏检测快路径**：优先读取已连接 DRM 接口的 `dpms`，`dpms=Off` 直接判定息屏，省掉每 10 秒一次 `dumpsys power`（Ace 3 Pro 实测单次约 83ms）；亮屏 / AOD 仍用 `mWakefulness` 精确区分。
- **定时守卫按需开启**：只有当前确实处于定时窗口内（生效或亮屏暂停）才开启 10 秒守卫，进入下一时段由轮询触发，最多延后一个轮询周期。
- **功能保持不变**：CPU / GPU 降频、按原值还原、多时段定时、星期与节假日、省电统计、应用名显示、WebUI 等均沿用 v2.8.6，无新增配置键，v2.8.6 配置可直接覆盖升级。
- 本版为纯后台优化，不调整 UI 布局，仅版本徽标更新为 `v2.8.7`。

## 功能

- 三种模式：`battery`（低电量且未充电时省电）/ `always`（常驻省电）/ `off`（关闭）。
- 三档力度：轻度 / 均衡 / 激进；CPU 按 `cpufreq/policy*` 自动发现，不绑定核心数或集群布局。
- 息屏省电：`screen_off_save=1` 时息屏即按档位省电（与定时时段独立）。
- 多时段定时：最多 3 组独立时间窗；`sched_off_only=1`（默认）时仅息屏生效，亮屏恢复原模式 / 档位，再息屏自动再切入；排除名单 App 在前台时仍跳过（高温保护除外）。每个时段可单独限定星期，开启跳节假日后按列表跳过节假日。
- GPU 支持 kgsl / Mali / g3d / gpufreq 等主流平台自动识别，总线 / 内存类节点自动排除；高通 KGSL 平台同步维护 `max_gpuclk`。
- 改动前备份原值，退出、卸载、关闭模块时按原值还原；切档使用 `restore_keep` 保留原备份。`0444` 节点临时 `chmod` 写回后恢复原权限。
- 写入健壮性：写入失败先读回确认，退避重试一次；仍失败才 `chmod 644` 回退与整轮回滚。
- 漂移修复与 ROM 自适应：ROM 抬高 `max_freq` 时按节流补写（只补高不补低）；ROM 压得更低时保持不抬高；`max=min` 归为 ROM 下限信息提示不刷日志。
- 外部调度与 ROM 自管识别：Uperf 等外部 CPU 调度器工作时跳过 CPU 限频；ROM 自带 `uag` / `walt` / `scx` 时进入纯降频模式，不抢 governor。
- 冲突模块检测：扫描已装模块分「高风险 / 需留意」两级（爱玩机工具箱需存在真实调度脚本才提示），WebUI 可禁用 / 删除 / 撤销，绝不自动处理。
- WebUI：设备与频率视图、运行健康（含定时实时状态）、冲突模块、多时段定时（星期 / 节假日）、运行日志（筛选 + 导出 + 保留行数）、恢复默认配置、重置省电统计、QQ 群、更新入口；前台排除名单支持应用名显示与搜索；页头页脚保留酷安昵称。

## 安装

1. 设备已安装 Magisk 20.4+（或兼容的 KernelSU / APatch）。
2. 下载 `power-balance-magisk-v2.8.7.zip`。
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
- 本版无新增配置键；休眠片长可用环境变量 `PHONESAVER_SLICE_MAX` 覆盖（1–30 秒，默认按 10 / 15 秒自动选择），一般无需设置。

## 配置与日志路径

- 配置：`/data/adb/modules/power-balance/config`
- 运行日志：`/data/adb/modules/power-balance/service.log`（自动按 `log_lines` 截断）
- 健康摘要：`/data/adb/modules/power-balance/health`
- 总省电统计：`/data/adb/modules/power-balance/stats`；本次充电后统计：`/data/adb/modules/power-balance/stats_charge`
- 应用名读取：`/data/adb/modules/power-balance/applabel.dex`
- 节点备份：`/data/adb/modules/power-balance/backup/`
- WebUI「运行日志 → 导出」会写入 `Download/PowerBalance-log-时间.txt`。

## 下载

- GitHub 发布页（v2.8.7）：https://github.com/846926736/power-balance/releases/tag/v2.8.7
- GitHub 仓库：https://github.com/846926736/power-balance
- 夸克网盘：https://pan.quark.cn/s/d0f39f0fba86

## 验证

- 模块沙箱回归：**102/102** 通过（新增 T87 / T88）；WebUI 回归：**322/322** 通过。
- 新包已在一加 7 Pro 与一加 Ace 3 Pro 双机覆盖安装并重启验证通过：版本与文件 MD5 一致，原定时时段与配置保留，启动日志 0 报错；`health` 状态正常，息屏快路径在 Ace AOD（`DPMS=Off / Dozing`）与 7 Pro 息屏（`DPMS=Off / Asleep`）上均生效。
- 诊断窗口内模块自身单核折算约 Ace 0.29% / 7 Pro 0.32%，不再每 5 秒空醒；两台当前 `balanced`，限频正常。

## 校验

- `power-balance-magisk-v2.8.7.zip`（120541 字节）
  SHA-256：`cf2acc47f322a1fafb1700c41a3ada483c67e4a9089f1393caf617335192b2ed`
- `power-balance-src-v2.8.7.tar.gz`（163388 字节）
  SHA-256：`5bd25bec3b06aea4d61a1993044cacec16514f3be1242f710a890efaba09c64f`
