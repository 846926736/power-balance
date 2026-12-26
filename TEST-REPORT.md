# PowerBalance v2.8.5 测试报告

版本：`v2.8.5`（`versionCode=28`）
测试日期：2026-12-26
对比基线：`v2.8.4`（`versionCode=27`）

## 1. 自动化回归

| 测试集 | 结果 | 覆盖重点 |
|---|---|---|
| 服务端 shell 沙箱回归（dash） | **88 / 88 通过** | 原有 T1–T62 全量回归 + v2.8.5 新增 T63–T73（多时段优先级、跨午夜、息屏门控与亮屏恢复、再息屏再切入、`mWakefulness`/`dpms` 屏幕读取优先级、切档原值不退化、`max=min` 不误报漂移、切档并发与守护退出清理、日志合并去重、配置迁移幂等、深睡/轮询策略、时段 2 独立守卫）+ T74（外部调度器改为单次 `grep` 探测、命中 uperf 跳过限频、无 uperf 正常压频、源码不得回归为逐个 `cat` 循环） |
| WebUI jsdom 回归 | **230 / 230 通过** | 原有交互 + 多时段开关与字段显隐、`sched_off_only` 开关与状态文案、时段重叠/当前命中状态计算、`mWakefulness`（含 `Dozing` AOD）解析与屏幕状态卡显示 |

最终包内 `service.sh`：95169 字节，SHA-256 `54da4f9e661b2edd5f7bdc450df539a2e39f87034825c4db60a0573ae0a1cf3e`，MD5 `e136298da5d15e19aa5854b4e0af2e25`——两台真机在跑的正是这一份文件（MD5 完全一致）。

## 2. 本轮专项：定时门控延迟定位与修复

### 2.1 现象

首轮真机闭环在功能方向上全部正确（息屏切入激进、亮屏恢复原档、再息屏再切入），但实测响应明显偏慢：

| 动作 | 实测耗时 |
|---|---|
| 息屏 → 切入激进档 | 22 ~ 31 秒 |
| 亮屏 → 恢复原档 | 35 ~ 52 秒（约一个 `poll` 边界） |

### 2.2 根因

`detect_external_cpu()` 在 `pidof uperf` 未命中后会逐个读取 `/proc/<pid>/comm` 判断是否存在 uperf 进程。Ace 3 Pro 常驻进程约 899 个，等于每轮决策近 900 次 fork：

| 探测方式 | 真机实测耗时 |
|---|---|
| 逐个 `cat /proc/<pid>/comm` | 1423 ms |
| 单次 `grep -qx uperf /proc/[0-9]*/comm` | 63 ms |

激进档把 CPU 上限压到 `policy0=672000`、`policy7=480000` 后，这段开销被进一步放大到 30 秒级，正好吃掉了守卫唤醒带来的收益。顺带核实 `dumpsys power` 本身只需 58~112 ms，不是瓶颈。

### 2.3 修复

- `detect_external_cpu()` 改为单次 `grep -q -x 'uperf'`，一次调用扫完全部进程。
- 结果按 `/proc/uptime` 做 60 秒缓存（`EXT_SCAN_TS` / `EXT_SCAN_VAL`），60 秒内不重复扫描；`PHONESAVER_EXT_CPU=1` 钩子与 `/data/adb/modules/uperf` 目录判定保持原逻辑。
- 新增回归 T74 锁死该实现，防止回退成逐个 `cat`。

### 2.4 修复后实测（同一形态，时间戳取自设备日志）

一加 Ace 3 Pro：

| 动作 | 设备时间线 | 耗时 |
|---|---|---|
| 息屏 → 激进档 | `11:42:01` 息屏 → 已处于 `extreme` | 13 秒 |
| 亮屏 → 恢复均衡 | `11:43:04` 亮屏 → `11:43:14` 判定 `paused:screen-on` → `11:43:18` `applied level=balanced` | 约 10~14 秒 |
| 再息屏 → 再切入激进 | `11:43:44` `Dozing` → `11:43:53` 判定 `active(screen-off)` → `11:43:58` `applied level=extreme` | 约 9~14 秒 |

一加 7 Pro：

| 动作 | 耗时 |
|---|---|
| 息屏 → 激进档 | **6 秒** |
| 亮屏 → 恢复均衡 | **12 秒** |
| 再息屏 → 再切入激进 | **18 秒** |

两条方向均不再受 `poll=50/55` 约束，稳定落在 10 秒量级。

## 3. 一加 Ace 3 Pro（PJX110，Android 17，ColorOS）

- 安装方式：Magisk 覆盖安装并重启加载；本轮最终微调版热替换为同一份 `service.sh`（MD5 `e136298d...`）并重启守护进程。
- 版本与文件：`module.prop` 为 `version=v2.8.5`、`versionCode=28`；设备上 `service.sh` 与发布 zip 内文件 MD5 一致。
- ROM 共存：识别到 `scx walt uag` 厂商调度器，自动走纯降频模式（`GOVFALLBACK 1`），日志单行记录 `vendor governor(s) scx walt uag present; frequency-only mode (no switch attempt)`，无抢 governor 循环。
- 屏幕状态读取（`mWakefulness`）：实测电源键息屏后为 `Dozing`（含 AOD），模块正确识别为息屏；唤醒后为 `Awake` 正确识别为亮屏。
- 多时段 + 仅息屏生效实测（临时把时段 3 设为覆盖当前时间、档位 `extreme`）：
  1. 亮屏在窗口内：保持 `balanced`，`SCHED slot3 ... paused:screen-on`，日志 `mode=always -> save (slot3 paused: screen-on)`。
  2. 息屏进入 `Dozing`：切入 `extreme`，`SCHED slot3 ... active(screen-off)`，`policy0` 目标 `364800` 被 ROM 下限夹到 `672000`、`policy7=480000`，只记 `LIMIT_DETAIL` 不报漂移。
  3. 亮屏：恢复原 `balanced` 档位（`policy0=1459200`）。
  4. 再息屏：再次切入 `extreme`，验证「再进息屏再恢复睡眠模式」。
  5. 恢复原配置后：`SCHED` 回到 `idle (off-only=1)`，档位 `balanced`。
- ROM 动态上限夹紧保护：ROM 将 `policy7` 可用上限压到 `2169600` / `2246400`（低于 balanced 目标 `2438400`）时，模块记录目标与实际上限，不报 `drift` 刷屏。
- 原值备份核对：整轮测试前后 `backup/` 始终为最初硬件原值（`policy0=2265600`、`policy2=3148800`、`policy5=2956800`、`policy7=3244800`、GPU `max_gpuclk=903000000`），未出现退化为 `1824000`。
- 配置保护：测试结束后用 `/data/local/tmp/pb_cfg_orig.conf` 还原用户原始配置（时段 3 回到 `18:00-19:00`、`balanced`、关闭），探针脚本与临时文件已清理。

## 4. 一加 7 Pro（GM1911，Android 17）

- 安装方式：无线 ADB（mDNS `adb-431c23cf-tZ0yHo._adb-tls-connect._tcp`）安装 + 热替换最终 `service.sh`（MD5 `e136298d...`）。
- 版本与迁移：`version=v2.8.5`、`versionCode=28`；原配置完整保留（`mode=always`、`level=balanced`、`poll=55`、`sched_enable=1`、`22:00-08:30`、`extreme`、`sched_off_only=1`），时段 3 关闭。
- 实测闭环（临时把时段 3 窗口设为覆盖当前时间）：
  1. 息屏 `Asleep`：切入 `extreme`，实测 `policy0=300000`、`policy4=710400`、`policy7=825600`，用时 6 秒。
  2. 亮屏 `Awake`：12 秒完成 `extreme -> balanced` 恢复（`policy0` 回到 `1113600`）。
  3. 再息屏 `Asleep`：18 秒后再次切入 `extreme`。
  4. 恢复原配置：5 秒内重载生效，日志 `level changed extreme -> balanced; re-applying from originals`，`SCHED` 回到 `idle (off-only=1)`。
- 日志健康：`service.log` 全部为单次状态变化记录，无 `mode=` 与 `schedule` 乒乓刷屏；临时测试文件已清理。

## 5. 已知与说明

- 深睡期间不持有 wakelock：为保证夜间省电收益，模块不通过持锁唤醒 CPU 去追求秒级熄屏切入；CPU 因亮屏或系统事件自然醒来时，按 `/proc/uptime` 墙钟差（>=8 秒）立即复检，实测切换稳定在 10 秒量级。
- `health` 中 `SCHED` 摘要按决策时刻写入，切换瞬间可能比 `state` 行晚一个刷新周期。
- GitHub 发布：本版双机验证通过后上传代码、模块包与源码包，并发布 Release `v2.8.5`。

## 6. 附件哈希

- `power-balance-magisk-v2.8.5.zip`：104024 B，SHA-256 `cc62897e74dba409e2960dce67e1562bb74a29eb23ec741d60b42bf5beda0240`
- `power-balance-src-v2.8.5.tar.gz`：137593 B，SHA-256 `0b47bb9e29c06fdd61c79e6c305e5fb9b1afaa6db86300ff95d4a1a99900d466`