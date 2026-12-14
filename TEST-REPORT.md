# PowerBalance v2.8.0 测试报告（修复版）

测试日期：2026-12-13
版本：v2.8.0 / versionCode 23
对比基线：v2.7.10 / versionCode 22

## 1. 测试范围

本次只改 GPU 链路，验证四件事：

1. 高通 KGSL 的 `max_freq` 与 `max_gpuclk` 是否同写、同备份、同还原；
2. `0444` 只读锁是否能挡住 ColorOS，以及还原时权限是否恢复；
3. 5 秒快速护栏能否在主轮询间隙补回被抬高的 GPU；
4. 非 KGSL 平台、CPU 链路、WebUI 是否保持 v2.8.0 行为。

## 2. 自动化回归

### 2.1 模块回归

命令：`bash pb_review/run_tests.sh`

结果：**PASS=60 FAIL=0**

新增用例：

| 用例 | 内容 | 结果 |
|---|---|---|
| T44 | KGSL 双节点同时写目标，两个节点都锁 `0444` | PASS |
| T45 | 模拟 ROM 把两个节点抬回 800MHz，快速护栏钩子补回目标并重新上锁 | PASS |
| T46 | 停用后两个节点回原值，`0444` 恢复 `644`，state/backup 清理 | PASS |

保留的 v2.8.0 用例全部通过，包括 T31 漂移修复、T37 0444 还原、T42/T42b/T42c 护栏退避、T40 漂移聚合、T43 health 摘要。

### 2.2 WebUI 回归

命令：`node pb_review/ui_test/test_ui.js`

结果：**PASS=153 FAIL=0**

版本徽标与默认版本为 `v2.8.0`，运行健康卡片、日志、配置、打赏弹窗等 16 节用例全部通过。

### 2.3 静态检查

- `dash -n service.sh`：通过
- `dash -n customize.sh`：通过
- `dash -n action.sh`：通过
- `dash -n uninstall.sh`：通过
- `unzip -t power-balance-magisk-v2.8.0-fix2.zip`：通过

## 3. 真机验证

### 3.1 一加 Ace 3 Pro

设备：PJX110 / Android 17 / SDK 37 / Magisk 31.1

GPU 节点：

- `/sys/class/devfreq/3d00000.qcom,kgsl-3d0/max_freq`
- `/sys/class/kgsl/kgsl-3d0/max_gpuclk`

应用后：

```
max_freq=629000000  mode=444
max_gpuclk=629000000 mode=444
```

模拟 ColorOS 回写：

1. `chmod 644` 两个节点；
2. 两个节点都写 `903000000`；
3. 等待 12 秒。

结果：

```
max_freq=629000000  mode=444
max_gpuclk=629000000 mode=444
```

日志：

```
2026-12-13 10:55:55 gpu fast: 3d00000.qcom,kgsl-3d0 max 903000000->629000000 (fixes=1)
```

停止服务后：

```
max_freq=903000000  mode=644
max_gpuclk=903000000 mode=644
state/backup 已清理
```

日志记录 `restored ... max_gpuclk=903000000` 和 `restored ... max_freq=903000000`；`max_gpuclk` 写入后曾被 ROM 立刻夹回 `629000000`，随后 `max_freq` 还原把两者一起带回 `903000000`，最终值正确。

只读锁长稳测试：

- 两个节点写成 `629000000` 并 `chmod 444`；
- 后台每 5 秒采样一次，持续 11 分钟；
- 120+ 次采样全部为 `629000000` / `444`，ColorOS 没有绕过只读权限。

### 3.2 一加 7 Pro

设备：GM1911 / Android 17 / SDK 37 / Magisk 31.1

GPU 节点：

- `/sys/class/devfreq/2c00000.qcom,kgsl-3d0/max_freq`
- `/sys/class/kgsl/kgsl-3d0/max_gpuclk`

应用后：

```
max_freq=345000000  mode=444
max_gpuclk=345000000 mode=444
```

ColorOS 把 `max_gpuclk` 抬到 `585000000` 后：

```
2026-12-13 10:52:44 gpu fast: 2c00000.qcom,kgsl-3d0 max_gpuclk 585000000->345000000 (fixes=1)
```

25 秒内回到 `345000000` / `444`。

停止服务后：

```
max_freq=585000000  mode=644
max_gpuclk=585000000 mode=644
```

CPU 侧仍按原逻辑还原；7 Pro 的 ROM 在停服务后会把 `policy0/4/7` 的 `scaling_max_freq` 夹到更低值，日志如实记录 `readback=... (ROM clamped after write)`，这是 ROM 自身行为，不是本次改动引入。

### 3.3 重启后持续复核

两台设备在停服务还原验证后重新启动，确认 v2.8.0 能自动拉起、自动应用并持续保持：

| 设备 | 首次应用 | 复核时间 | max_freq / max_gpuclk | 权限 | 结果 |
|---|---|---|---|---|---|
| Ace 3 Pro | 10:54:07 | 10:55:08 | `629000000` / `629000000` | `444` / `444` | 持续锁定 |
| 7 Pro | 10:52:19 | 10:52:44 补写；10:55:20 复核 | `345000000` / `345000000` | `444` / `444` | 持续锁定 |

7 Pro 启动后 25 秒记录 `gpu fast: 2c00000.qcom,kgsl-3d0 max_gpuclk 585000000->345000000 (fixes=1)`，说明 ROM 启动阶段的 KGSL 回写也已被快速护栏接住。Ace 启动后直接写入双节点并锁 `444`，复核时无反弹。两台设备重启后均不再需要手工干预。

### 3.4 运行中双机注入复核

重启并进入 active 后，再次在运行中模拟 ROM 回写：

- 10:55:55，两台设备都把两个 GPU 节点改成 `644` 并写入上限（Ace `903000000`、7 Pro `585000000`）。
- Ace 在 10:55:55 记录 `gpu fast: 3d00000.qcom,kgsl-3d0 max 903000000->629000000 (fixes=1)`，约 1 秒恢复。
- 7 Pro 在 12 秒内恢复；由于 10:52:44 已记过一条 `gpu fast:`，5 分钟日志限流不再重复打印，10:56:07 读回 `345000000` / `444`。
- 10:56:08 复核：Ace 为 `629000000` / `444`，7 Pro 为 `345000000` / `444`，两个节点都已重新上锁。

## 4. 风险与边界

- `0444` 只读锁会挡住非 root 的 performance 服务；如果 ROM 以 root 绕过权限，5 秒快速护栏会补写并重新上锁。
- 只读锁只作用于 GPU 的两个频率上限节点，不影响内核热管理直接调整当前频率。
- 目标低于 `min_freq` 时快速护栏跳过，避免每 5 秒无效撞墙；这种情况仍由主循环按 `clamped` 记录。
- 没有 KGSL 伴生节点的 Mali / g3d / gpufreq 设备不执行双节点逻辑，行为与 v2.8.0 一致。
- 快速护栏复用原有 5 秒分段唤醒，不新增定时器或唤醒源。

## 5. 结论

v2.8.0 修复版在 Ace 3 Pro 上把 GPU 从“每 70 秒拉锯、x4 退避后长时间停在 903MHz”改为“双节点同锁 + 5 秒内补回”；在 7 Pro 上同样能把 KGSL 侧回写压回目标。模块回归 60/60、WebUI 153/153，双机应用与还原均通过。

## 安装向导音量键（fix2）

用假 `am` / `pm` / `getevent` 跑通五个分支，均为 `rc=0`、不阻塞安装：

| 分支 | 期望 | 结果 |
|---|---|---|
| 音量下 + 已装酷安 | 只发一条 `coolapk://www.coolapk.com/u/1361950 -p com.coolapk.market` | 通过 |
| 音量下 + 未装酷安 | 回退 `https://www.coolapk.com/u/1361950` | 通过 |
| 音量上 + 已装 QQ | 发 `mqqapi://card/show_pslcard...uin=517697821&card_type=group...`，带 `-p com.tencent.mobileqq` | 通过 |
| 音量上 + 未装 QQ | 不发链接，提示“未检测到 QQ，请手动搜索群号 517697821” | 通过 |
| 不按键 | 0 条 `am` 调用，直接继续 | 通过 |

`dash -n customize.sh` 通过；模块包 `unzip -t` 通过，包内 `customize.sh` 哈希与构建目录一致（`0169fd27...`）。
