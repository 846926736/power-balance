# PowerBalance v2.8.2 测试报告

测试日期：2026-12-19
版本：v2.8.2 / versionCode 25
对比基线：v2.8.1 / versionCode 24

## 1. 测试范围

1. 冲突模块扫描的分级（高风险 / 需留意）、自身排除、已禁用与待删除状态识别；
2. 冲突模块的删除 / 禁用 / 撤销操作，以及“只能操作冲突模块”的误删保护；
3. 服务运行中的冲突巡检：有冲突逐条写日志、无冲突只记一条、模块清单不变时不重复扫描；
4. 刷入向导的三道音量键题：冲突处理、默认配置可选、快捷入口；
5. WebUI 冲突模块卡片、两次点击确认、命令白名单、只读隐藏与「恢复默认配置」；
6. 双机真机验证（一加 7 Pro、一加 Ace 3 Pro）。

## 2. 日志分析（升级依据）

| 设备 | 采集时间（v2.8.1） | 结论 |
|---|---|---|
| OnePlus 7 Pro | 2026-12-19 22:14 | 服务正常，识别 Uperf 外部调度器后只做 GPU 限频，日志无刷屏、无 CPU 拉锯；已装模块中 `uperf` 属高风险冲突，`asoul_affinity_opt`、`WorkSettingPro` 需留意 |
| OnePlus Ace 3 Pro | 2026-12-19 22:14（上次采集 12-18） | 服务正常，`STATE gov`，ROM 更严格限频只累计到 `STRICT`；已装模块中仅 `WorkSettingPro` 需留意，无高风险冲突 |

两台设备的日志都没有新的缺陷，因此 v2.8.2 以新增功能为主，没有改动降频、还原与 GPU 护栏逻辑。

## 3. 自动化回归

### 3.1 模块回归

命令：`sh pb_review/run_tests.sh`

结果：**PASS=68 FAIL=0**

新增用例：

| 用例 | 内容 | 结果 |
|---|---|---|
| T50 | 扫描分级：uperf / scene / yc 判为高风险，3 个判为需留意，1 个已禁用单独计数，自身不参与 | PASS |
| T51 | 删除 / 禁用 / 撤销删除 / 取消禁用状态正确；删除自身、删除非冲突模块、非法 id 均被拒绝且不留标记 | PASS |
| T52 | service 巡检：有冲突时逐条写 `conflict:` 日志且不改频率，无冲突时只记一条 `conflict: none detected` | PASS |
| T53 | 刷入向导默认配置：音量下 / 不按保留原配置（阈值 80），音量上改用默认配置（阈值 30）并生成 `config.bak`，全新安装直接使用默认配置 | PASS |
| T54 | 刷入向导冲突处理：音量上标记删除高风险模块，音量下 / 不按全部保留 | PASS |

保留的原有 63 项全部通过（T47 严格限频降噪、T48 外部 Uperf 接管、T49 还原顺序与统一回读等）。

### 3.2 WebUI 回归

命令：`node pb_review/ui_test/test_ui.js`

结果：**PASS=194 FAIL=0**

新增第 18 节覆盖：状态脚本包含 `@MODS@` 与 `conflict_scan.sh`；有冲突时卡片显示、级别徽标统计（已禁用的高风险不计入）、条目名称 / 版本 / id / 状态；非法 id 的条目被忽略；禁用 / 删除 / 撤销命令只允许 `disable` / `remove` / `unremove` / `enable` 四种动作且只指向冲突模块；删除需两次点击确认；无冲突与只读预览时卡片隐藏；「恢复默认配置」需两次点击、命令包含模板路径与备份、总开关保持不变、成功与失败提示；全过程无脚本错误。

### 3.3 静态检查

- `dash -n`：`service.sh`、`customize.sh`、`action.sh`、`uninstall.sh`、`conflict_scan.sh` 全部通过
- `bash -n pb_review/run_tests.sh`：通过
- `unzip -t power-balance-magisk-v2.8.2.zip`：通过（20 个文件）
- 包内 `service.sh` / `customize.sh` / `conflict_scan.sh` / `action.sh` / `uninstall.sh` / `module.prop` / `config.example` / `webroot/index.html` 的 SHA256 与构建目录一致

## 4. 真机验证

两台设备均通过 `adb push` + `magisk --install-module` 安装，随后重启。

### 4.1 安装向导（两台设备一致）

- 刷入页显示 v2.8.2、“本次更新 · 对比 v2.8.1”、自检行“模块 68 项 / UI 194 项通过”。
- 冲突检测：7 Pro 列出高风险 `uperf` 与需留意的 `WorkSettingPro`、`asoul_affinity_opt`；Ace 3 Pro 显示“无高风险模块”并列出需留意的 `WorkSettingPro`。
- adb 安装无法按键，三道题均按默认处理：全部保留模块、保留原配置并补齐新键、快捷入口跳过。
- 安装结果：`v2.8.2 / versionCode 25`，“重启后生效”；脚本权限 0755。

### 4.2 OnePlus 7 Pro（GM1911 / Android 17）

- 22:16:20 服务启动（pid 2000），原配置完整保留：`mode=always level=balanced threshold=80 thermal=1 batt_boost=1 screen_off_save=1 gov_switch=1 drift_repair=1 gpu_save=1`。
- `cpu: external controller uperf active; skip CPU limiting (GPU only)`；`state` 只含 GPU 目标 `345000000` 与 `EXTCPU uperf`；`health` 为 `STATE external`、`STRICT 0`。
- 冲突巡检：`conflict: detected high=1 medium=2`，并逐条记录 `WorkSettingPro [中]`、`asoul_affinity_opt [中]`、`uperf [高]`；运行约 8 分钟（多个轮询周期）后该段日志只出现一次，没有重复刷写。
- GPU 快速护栏：启动 20 秒后 `max_gpuclk` 被外部改回 585000000，护栏补回 345000000（`fixes=1`）。
- 运行约 8.5 分钟日志共 12 行，无 drift 刷屏、无 CPU clamped。

### 4.3 OnePlus Ace 3 Pro（PJX110 / Android 17）

- 22:16:32 服务启动（pid 3270），原配置完整保留（同上）。
- 限频生效：policy0 `1459200`、policy2 `2035200`、policy5 `1920000`、policy7 `2438400`，GPU `629000000`；`health` 为 `STATE gov`、`GOV vendor:scx walt uag`、`LIMITS` 空、`GUARD` 空。
- 冲突巡检：`conflict: detected high=0 medium=1`，并记录 `WorkSettingPro [中]`，只出现一次。
- 运行约 8.5 分钟日志共 8 行，无 drift、无 clamped。

### 4.4 冲突管理器保护逻辑（两台设备实测）

| 操作 | 7 Pro | Ace 3 Pro |
|---|---|---|
| `--disable power-balance`（自身） | `ERR self`，rc=1 | `ERR self`，rc=1 |
| `--disable zn_magisk_compat`（非冲突模块） | `ERR not conflict`，rc=3 | `ERR not conflict`，rc=3 |
| `--remove ../x`（非法 id） | `ERR bad id`，rc=1 | `ERR bad id`，rc=1 |
| 操作后检查标记文件 | 本模块与 `WorkSettingPro`、`uperf` 目录下均无 `disable` / `remove` | 同左 |

说明：为不改动两台手机上用户自行安装的模块，真机只验证了“拒绝非法操作”的分支；禁用 / 删除 / 撤销的正常流程在沙箱用例 T51、T54 与 WebUI 第 18 节中验证。

## 5. 已知说明

- 冲突判定基于已知模块名单与关键词的启发式规则，可能存在漏判或误判；“需留意”级别只提示、默认不改动。
- “删除”是写入 Magisk 的移除标记，需重启后由管理器完成移除；在此之前可在 WebUI 撤销。
- 刷入页快捷入口沿用 v2.8.1 的方向：音量下 = 酷安主页，音量上 = QQ 群 517697821。

## 6. 交付物校验

- `power-balance-magisk-v2.8.2.zip`：91987 B，SHA256 `654d7e55f04a4385dd5c6033084575d1b4df3a3bf3bb471533ab9a57e1207d1d`
- `power-balance-src-v2.8.2.tar.gz`：116304 B，SHA256 `2d182a338cfaf6edb2b9c09d9df10b1d6a6a753a9a7d67cabd350c381d9e5163`
