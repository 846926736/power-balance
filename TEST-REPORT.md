# PowerBalance v2.8.1 测试报告

测试日期：2026-12-17
版本：v2.8.1 / versionCode 24
对比基线：v2.8.0 / versionCode 23

## 1. 测试范围

1. ROM 更严格限频是否静默累计到 health，不再写入/清除 drift 日志；
2. 外部 CPU 调度器（Uperf）识别与跳过 CPU、只保留 GPU，以及外部退出后的自动恢复；
3. 还原顺序与统一回读是否避免 KGSL 联动误报 clamped；
4. WebUI 的 QQ 反馈群入口、严格限频 / 外部接管健康展示及无桥/未装 QQ 回退。

## 2. 自动化回归

### 2.1 模块回归

命令：`sh pb_review/run_tests.sh`

结果：**PASS=63 FAIL=0**

新增用例：

| 用例 | 内容 | 结果 |
|---|---|---|
| T47 | ROM 把 policy0 上限压到 600000（目标 900000），不抬高、不写 drift，health 记 `STRICT 1` 与 `STRICT_DETAIL` | PASS |
| T48 | 模拟 `PHONESAVER_EXT_CPU=1`：CPU 保持原值、GPU 写目标并锁 444，state/health 标记 Uperf 外部接管；外部退出后下一轮自动恢复 CPU 限频 | PASS |
| T49 | 还原日志中 `max_freq` 先于 `max_gpuclk`，且无 `ROM clamped after write` / `clamped by ROM` 误报 | PASS |

保留的原有 60 项全部通过，包括 T40 漂移聚合、T41 厂商 governor、T42 护栏退避、T43 health 摘要、T44~T46 KGSL 双节点。

### 2.2 WebUI 回归

命令：`node pb_review/ui_test/test_ui.js`

结果：**PASS=169 FAIL=0**

新增覆盖：QQ 群卡片与群号、页脚入口、`qqCmd` 深链与包名、点击发送命令与提示、未安装 QQ 提示搜索群号、只读预览回退显示群号；健康卡片“ROM 更严 N 项 / 持续轮数”、`STATE external` 徽标与 `uperf · 跳过 CPU` 展示；版本徽标更新为 v2.8.1。

### 2.3 静态检查

- `dash -n service.sh`：通过
- `dash -n customize.sh`：通过
- `dash -n action.sh`：通过
- `dash -n uninstall.sh`：通过
- `unzip -t power-balance-magisk-v2.8.1.zip`：通过
- 包内 `service.sh` / `webroot/index.html` / `customize.sh` SHA256 与构建目录一致

## 3. 真机验证

### 3.1 OnePlus Ace 3 Pro

设备：PJX110 / Android 17 / SDK 37 / Magisk 31.1

- 安装：Magisk 安装 v2.8.1 / versionCode 24 成功，重启后服务 pid 3368。
- 状态：`STATE gov`、`LEVEL balanced`、`GOV vendor:scx walt uag`、`LIMITS` 空、`GUARD` 空。
- 严格限频降噪：`STRICT` 由 1 增至 2（约 75 秒一个轮询周期），`STRICT_DETAIL policy7:max=2169600<target=2438400;`；`service.log` 重启后仅 6 行且没有新增 `drift:` 进/出记录。
- 节点：GPU `max_freq` 与 `max_gpuclk` 均为 `629000000`、权限 `444`；CPU 由 ColorOS 压至 policy2 `1824000`、policy5 `1824000`、policy7 `2246400`（均低于目标，模块保持不反向抬高）。
- QQ：已安装 QQ，`cmd package resolve-activity` 解析 `mqqapi://...uin=517697821...` 到 `com.tencent.mobileqq/.activity.JumpActivity`。

### 3.2 OnePlus 7 Pro

设备：GM1911 / Android 17 / SDK 37 / Magisk 31.1

- 安装：Magisk 安装 v2.8.1 / versionCode 24 成功，重启后服务 pid 2015。
- 外部调度器：启动即记录 `cpu: external controller uperf active; skip CPU limiting (GPU only)`；`health` 为 `STATE external`、`EXTCPU uperf`、`LIMITS` 空、`GUARD` 空、`STRICT 0`。
- 状态文件：`state` 只包含 `gpu:2c00000.qcom,kgsl-3d0 345000000`、`GPUN 1`、`APPLY balanced|1|0|1|`、`EXTCPU uperf`，无 CPU 目标行。
- 节点：GPU `max_freq` 与 `max_gpuclk` 均为 `345000000`、权限 `444`；CPU 由 Uperf 管理（powersave + 动态 min/max），模块不再与之拉锯。
- 日志：重启后 7 行，无 CPU `drift` / `ROM clamped` 记录。
- 未安装 QQ：WebUI 会显示“未检测到 QQ，请搜索群号 517697821 加入”的回退提示。

## 4. 交付物校验

- `power-balance-magisk-v2.8.1.zip`：85374 B，SHA256 `545a866524da4b2830b5f8ff2477c2ccd3a37136bbc34c406ecc3ec32a5c0ee8`
- `power-balance-src-v2.8.1.tar.gz`：105290 B，SHA256 `c5a5129907c432156cec3aefcfad79c7d0e63b3598eb166af89a1035a2cf18e0`
