# PowerBalance v2.8.3 测试报告

测试日期：2026-12-20
版本：v2.8.3 / versionCode 26
对比基线：v2.8.2 / versionCode 25

## 1. 测试范围

1. 爱玩机工具箱（WorkSettingPro）调度开关识别：未开启调度时不提示且拒绝操作；三种开启痕迹（prefs `lastUseYcMode` / `files/YcPattern/powercfg.sh` / `service.d/preferredPowercfg.sh`）分别触发并给出正确原因；开启后禁用 / 取消禁用正常；
2. 冲突巡检签名包含爱玩机工具箱状态文件，开关调度后自动重扫；
3. 原有冲突分级、删除 / 禁用 / 撤销保护逻辑不回归；
4. 安装向导与 WebUI 的版本号、更新说明、冲突说明文案；
5. 双机真机验证（一加 7 Pro、一加 Ace 3 Pro）。

## 2. 问题依据（升级原因）

用户反馈：一加 Ace 3 Pro 的 WebUI 显示「冲突模块 1 个需留意：爱玩机工具箱（WorkSettingPro · 已启用）」，但该机并未在爱玩机工具箱内开启调度功能。

真机排查（root 读取）：

| 检查项 | OnePlus 7 Pro（已开调度） | OnePlus Ace 3 Pro（未开调度） |
|---|---|---|
| `shared_prefs/com.byyoung.setting_preferences.xml` 的 `lastUseYcMode` | 存在，值 `1`（均衡模式） | 不存在该键 |
| `files/YcPattern/powercfg.sh` | 存在（764 B） | 不存在 |
| `WorkSettingPro/service.d/preferredPowercfg.sh` | 存在 | 不存在 |
| App 首页 / 性能与调度页 | 显示“最后设定：均衡模式”、“上次执行：均衡模式” | 未开启调度 |

结论：Ace 3 Pro 上爱玩机工具箱只使用了扩展功能，未改 CPU 频率；v2.8.2 的关键词规则属于误报。

## 3. 自动化回归

### 3.1 模块回归

命令：`sh pb_review/run_tests.sh`

结果：**PASS=69 FAIL=0**

| 用例 | 内容 | 结果 |
|---|---|---|
| T50（调整） | 扫描分级：uperf / scene / yc 高风险，2 个通用关键词模块需留意，WorkSettingPro 在沙箱无调度痕迹时不计入（`N_MED=2`、输出不含 WorkSettingPro） | PASS |
| T55（新增） | 未开启调度：扫描 0 条、`--remove WorkSettingPro` 返回 `ERR not conflict`（rc=3）；prefs `lastUseYcMode=1` → “爱玩机工具箱已开启调度（上次执行：均衡模式）”；仅 `YcPattern/powercfg.sh` → “（已导入调度脚本）”；仅 `preferredPowercfg.sh` → “（开机自动套用调度配置）”；开启后 `--disable` / `--enable` 正常 | PASS |

其余 67 项原有用例全部通过（含 T51 误删保护、T52 服务巡检日志、T53 默认配置可选、T54 安装向导冲突处理）。

### 3.2 WebUI 回归

命令：`node pb_review/ui_test/test_ui.js`

结果：**PASS=194 FAIL=0**

版本断言（状态徽标 `v2.8.3`）更新并通过；冲突卡片渲染、两次点击确认、命令白名单、只读隐藏等原有断言全部通过。

### 3.3 静态检查

- `dash -n` / `bash -n`：`service.sh`、`customize.sh`、`action.sh`、`uninstall.sh`、`conflict_scan.sh`、`run_tests.sh` 全部通过
- `unzip -t power-balance-magisk-v2.8.3.zip`：通过（20 个文件）
- 构建目录 `pb_build/v2.8.3/` 与测试镜像 `pb_review/fix/` 内容一致（仅测试镜像多两个旧版备份文件 `*.v276`）

## 4. 真机验证

两台设备均通过 `adb push` + `magisk --install-module` 安装 v2.8.3 后重启。

### 4.1 安装向导

- 刷入页显示 v2.8.3、“本次更新 · 对比 v2.8.2”、自检行“模块 69 项 / UI 194 项通过”。
- 冲突检测：
  - OnePlus 7 Pro：无高风险；需留意列出 `WorkSettingPro`「爱玩机工具箱已开启调度（上次执行：均衡模式）」；
  - OnePlus Ace 3 Pro：显示“未发现同时修改 CPU/GPU 频率的模块”，不再提示 WorkSettingPro。
- 原有配置保留并补齐新增键（统计迁移：7 Pro 1573532 秒 / 50 次；Ace 3 Pro 1530484 秒 / 87 次）；版本 v2.8.3 / versionCode 26。

### 4.2 OnePlus 7 Pro（GM1911 / Android 17）重启后

- 11:25:50 服务启动（pid 1950），配置：`mode=always level=balanced threshold=80 thermal=1 batt_boost=1 screen_off_save=1 gov_switch=1 drift_repair=1 gpu_save=1 gpu_devices=[auto] exclude=[none]`。
- 11:25:57 `applied level=balanced core_off=0 gpu_save=1 gpu_applied=1 temp=258`，`adaptive sleep=55`。
- 11:26:55 `drift: repaired: policy0:1785600->1113600 policy4:2419200->1497600 policy7:2841600->2131200; (ROM override?)`（ROM 回写更高频率后漂移修复一次补回）。
- 冲突巡检：`conflict: detected high=0 medium=1`，`conflict: WorkSettingPro (爱玩机工具箱（应用核心功能拓展） 22.09(极速稳定版)) [中]`。
- 手动运行 `conflict_scan.sh`：`CONFLICT medium WorkSettingPro active ... 爱玩机工具箱已开启调度（上次执行：均衡模式）`，`N_HIGH 0 / N_MED 1 / N_OFF 0`。

### 4.3 OnePlus Ace 3 Pro（PJX110 / Android 17）重启后

- 11:26:02 服务启动（pid 3376），原配置保留（同上）。
- 11:26:07 `gov: vendor governor(s) scx walt uag present; frequency-only mode (no switch attempt)`；11:26:08 `applied level=balanced core_off=0 gpu_save=1 gpu_applied=1 temp=262`，`adaptive sleep=50`。
- 冲突巡检：11:26:08、11:27:10 两次均为 `conflict: none detected`。
- 手动运行 `conflict_scan.sh`：无任何 `CONFLICT` 行，`N_HIGH 0 / N_MED 0 / N_OFF 0`。

## 5. 已知说明

- 爱玩机工具箱的调度识别基于其 App 数据目录与模块目录中的三处文件痕迹（root 可读），属于启发式判断；若 App 后续版本改动存储位置，可能需要再适配。
- 其余冲突判定仍基于已知模块名单与关键词；“需留意”级别只提示、默认不改动。
- 刷入页快捷入口沿用既有方向：音量下 = 酷安主页，音量上 = QQ 群 517697821。

## 6. 交付物校验

- `power-balance-magisk-v2.8.3.zip`：93275 B，SHA256 `5a296886f31f001e3786bb6bc2cecb60174ae787688556d03285f650e0d05c9a`
- `power-balance-src-v2.8.3.tar.gz`：118054 B，SHA256 `921a5818e40f25b6ef9832c42b608dcafbad8984c1ccbe239c20fe347fc14ad4`