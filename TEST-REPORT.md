# 续航天平 PowerBalance v2.8.4 测试报告

- 测试时间：2026-12-24
- 版本：v2.8.4 / versionCode 27（对比 v2.8.3）
- 回归：`pb_review/run_tests.sh` **PASS=76 FAIL=0**
- UI：`pb_review/ui_test/test_ui.js` **PASS=206 FAIL=0**
- 真机：一加 7 Pro（GM1911）+ 一加 Ace 3 Pro（PJX110），均为 ColorOS + Magisk

## 1. 沙箱回归（76 项）

新增/调整的用例：

| 编号 | 内容 | 结果 |
|---|---|---|
| T55 | 爱玩机工具箱：只有 `lastUseYcMode` 时不提示冲突 | PASS |
| T56 | `config.example` 键列表包含 `sched_*` 四键；启动日志末尾 `sched=[off]` | PASS |
| T57 | 02:00 落在 `23:00-07:00` 跨午夜窗口 → 切 extreme，policy0=300000，日志命中，flags 含 `sched` | PASS |
| T58 | 10:00 窗口外 → 保持 balanced，policy0=900000，无 `schedule` 日志 | PASS |
| T59 | 窗口边界：23:00 在内、07:00 在外 | PASS |
| T60 | `sched_start=25:99` 非法 → 回退默认值并留诊断日志 | PASS |
| T61 | 起点等于终点 → 视为关闭，不切档 | PASS |
| T62 | `sched_level=light` → policy0=1500000 | PASS |

## 2. UI 测试（206 项）

新增「定时档位」一节：

- 读取配置后正确回显开关状态、`23:00` / `07:00` 两个时间和档位三段选择。
- 点击开关写入 `sched_enable=0`；选择时间写入合法值。
- 输入非法时间（如 `25:99`）弹出「时间格式应为 HH:MM」并回退显示，不写入配置。
- 点击轻度/均衡/激进分别写入 `sched_level`。
- 只读模式下断言定时默认关闭且时间为 23:00-07:00。

## 3. 真机验证

### 3.1 覆盖安装

- 模块包经 Windows adb 推送到两台手机，`magisk --install-module` 安装成功。
- 安装器输出确认：保留原配置 + 补齐 `sched_*` 四键；统计迁移（一加 7 Pro 1962948 秒 / 56 次，基准清零）；自检 76 项 / UI 206 项通过。
- 重启后两机 `module.prop` 均为 v2.8.4 / versionCode 27。

### 3.2 一加 7 Pro（GM1911）

```
config: mode=always level=balanced ... sched=[off]
mode=always -> save
applied level=balanced ...
conflict: none detected          ← 仅一条，WorkSettingPro 误报已消失
```

夜间档实测（临时把窗口设为 `23:00-23:59`）：

```
schedule 23:00-23:59 -> extreme
applied level=extreme core_off=0 gpu_save=1 ...
state: extreme / policy0 scaling_max_freq=300000
```

关闭窗口（`sched_enable=0`，`sched_end` 复原 07:00）后：

```
level changed extreme -> balanced; re-applying from originals
restored .../policy0/scaling_max_freq=1785600
restored .../policy0/scaling_min_freq=576000
applied level=balanced ...
state: balanced / policy0 scaling_max_freq=1113600 / scaling_min_freq=576000
health: 存在（23:46 重写，136 B）
```

→ 档位进出、min_freq 还原、health 重写（本次修复项）均正常。

### 3.3 一加 Ace 3 Pro（PJX110）

```
config: ... sched=[00:00-07:00:extreme]（测试遗留，已改回关闭 23:00-07:00）
mode=always -> save
gov: vendor governor(s) scx walt uag present; frequency-only mode (no switch attempt)
applied level=balanced ...
conflict: none detected
state: balanced / policy0 1459200
health: 存在（260 B）
```

→ vendor governor 场景保持只降频不抢 governor；测试遗留的定时配置已恢复为 `sched_enable=0 / 23:00 / 07:00 / extreme`。

## 4. 已知限制

- 定时档位依赖轮询（默认 55 秒一档），到点切换最多有约一个轮询周期的延迟。
- 定时档位不覆盖排除名单与 `mode=off`，这两者优先级更高。
- 一加 Ace 3 Pro 的 ROM 自管（scx/walt/uag）目前只做纯降频适配，未做强制接管；相关 A/B/C/D 方案仍待确认。
## 5. 过夜稳定性复测（2026-12-24 23:41 → 2026-12-25 07:00，约 7 小时 19 分）

- 两台手机进程未重启：7 Pro 仍为 pid 1910，Ace 3 Pro 仍为 pid 3478。
- 7 Pro：`service.log` 累计 32 行，`conflict:` 仅 1 条，`error` / `fail` / `restore incomplete` / `clamped` 均为 0；仅开机后 1 次 ROM 抬 max 的 `drift: repaired`（随后正常 cleared）。当前 policy0/4/7 max = 1113600 / 1497600 / 2131200，governor `schedutil`，`health` 文件正常。
- Ace 3 Pro：`service.log` 累计 7 行，`conflict: none detected` 只出现 1 次；启动时窗口为 `00:00-07:00` 而开机时刻为 23:41，正确判定不在窗口内（`schedule` 日志 0 条），窗口边界在真机再次验证。当前 governor `uag`，max = 1459200 / 2035200 / 1920000 / 2438400（均衡目标），min 正常，`health` 时间戳持续刷新，`STRICT 0`。
