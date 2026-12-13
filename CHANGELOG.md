# 续航天平 PowerBalance v2.8.0（修复版）

**版本不变：v2.8.0 / versionCode 23**

本说明只对比上一版 **v2.7.10**，并记录 2.8.0 初版到本次修复版的 GPU 链路变化。

## 为什么 2.8.0 初版还需要修

v2.8.0 初版在 Ace 3 Pro 上仍然存在一个具体问题：GPU 目标写入 `629MHz` 后，ColorOS 会反复把它抬回 `903MHz`，`health` 在 `guarded` 与 `mixed` 之间切换，`GUARD` 计数一路涨到 `x4`。

根因不在 CPU，也不在模块的备份/还原，而在高通 KGSL 的两个联动节点：

- `/sys/class/devfreq/3d00000.qcom,kgsl-3d0/max_freq`
- `/sys/class/kgsl/kgsl-3d0/max_gpuclk`

这两个节点会互相同步：只写 `max_freq`，ColorOS 从 `max_gpuclk` 写回 `903MHz` 时会把 `max_freq` 一起带回 `903MHz`。v2.8.0 只监控 `max_freq`，而且 GPU 也共用主轮询的 `x1/x2/x4` 退避，最坏要等约 4 个轮询（约 4~5 分钟）才补写一次，所以 GPU 有很长一段时间停在 `903MHz`。

另外，Ace 的 `available_governors` 只有 `msm-adreno-tz`，没有 `userspace`，不能靠切换 governor 固定频率。

## 2.8.0 修复版改动

### 1. KGSL 双节点：max_freq + max_gpuclk 同写、同备份、同锁

- GPU 限频时，如果设备存在 KGSL 伴生节点，同时写入同一个目标频率：
  - devfreq `max_freq`
  - KGSL `max_gpuclk`
- 两个节点都纳入白名单、备份、还原和原子回滚，不再只备份 `max_freq`。
- 写入后把两个节点设为 `0444` 只读，挡住非 root 的 ColorOS performance 服务；模块自己仍可在需要时临时 `chmod 644` 补写。
- 还原时先写回原值，再把权限恢复成备份里的原权限，不会把节点永久留成只读。
- 兼容 2.8.0 初版的两行旧备份：第一次写入前自动补上权限行。

### 2. 5 秒 GPU 快速护栏：不再等主轮询和 x4 退避

- 复用主循环本来就有的 5 秒分段 `sleep`，每段醒来顺带检查一次 GPU 目标；不新增唤醒次数。
- 只补“当前值高于目标”的节点，不把 ROM 已经压得更低的值反向抬高。
- 目标低于当前 `min_freq` 时跳过，不在每 5 秒里做无效补写。
- 补写成功后重新上 `0444`；第一次修复立即记一条 `gpu fast:`，之后最多每 5 分钟补一条，避免刷屏。
- 主轮询、`drift` 日志聚合和 `health` 摘要保持 2.8.0 初版的语义；快速护栏只是把“轮询间隙”补上。

### 3. 还原链路补齐

- `restore_all` 新增 `max_gpuclk` 阶段，按 `governor -> max_gpuclk -> max_freq -> min_freq -> hispeed -> online` 顺序还原。
- GPU 批量写入失败的原子回滚，现在同时还原 `max_freq`、`min_freq` 和 KGSL `max_gpuclk`。
- CPU 节点的权限语义保持不变：写前是什么权限，写完还回什么权限，不强行套用备份权限。
- 还原后仍做回读；ROM 立刻夹回时会记录 `readback=... (ROM clamped after write)`。

### 4. 兼容性

- 只有检测到 KGSL 伴生节点的设备才走双节点逻辑；Mali / g3d / gpufreq 等没有该节点的设备行为不变。
- 不要求 `userspace` governor，不改变 CPU 主逻辑、配置项和 state 格式。
- 5 秒快速护栏只在服务已激活、state 里有 `gpu:` 目标时运行；未激活、停用、还原中都不会误补写。

## 验证结果

### 自动化

- 模块回归：**60/60 通过**（2.8.0 初版的 57 项 + T44 KGSL 双写/双锁 + T45 快速护栏 + T46 双节点还原与权限恢复）。
- WebUI 回归：**153/153 通过**。
- `dash -n`：`service.sh`、`customize.sh`、`action.sh`、`uninstall.sh` 全部通过。
- `unzip -t`：成品包通过。

### 真机

一加 Ace 3 Pro（PJX110 / Android 17 / Magisk 31.1）：

- 应用后 `max_freq=629000000`、`max_gpuclk=629000000`，两者权限都是 `444`。
- 手工模拟 ColorOS 把两个节点改回 `903MHz` 并 `chmod 644`，12 秒内被快速护栏补回 `629MHz`，权限重新变回 `444`；日志：`gpu fast: 3d00000.qcom,kgsl-3d0 max 903000000->629000000 (fixes=1)`。
- 停止服务后两个节点回到 `903000000`、权限 `644`，`state` / `backup` 清理干净；日志记录 `restored ... max_gpuclk=903000000` 与 `restored ... max_freq=903000000`。
- 单独对 `0444` 做 11 分钟采样：两个节点始终 `629000000` / `444`，ColorOS 没有绕过只读权限。

一加 7 Pro（GM1911 / Android 17 / Magisk 31.1）：

- 应用后 `max_freq=345000000`、`max_gpuclk=345000000`，权限 `444`。
- ColorOS 把 `max_gpuclk` 抬到 `585MHz` 后，快速护栏在 25 秒内补回 `345MHz`；日志：`gpu fast: 2c00000.qcom,kgsl-3d0 max_gpuclk 585000000->345000000 (fixes=1)`。
- 停止服务后两个节点回到 `585000000`、权限 `644`。
- 两台设备重新启动后再次复核（Ace 10:55:08、7 Pro 10:55:20）：Ace 保持 `629000000` / `444`，7 Pro 保持 `345000000` / `444`；7 Pro 启动阶段被抬到 `585MHz` 的 `max_gpuclk` 由快速护栏在 25 秒内补回。
- 运行中再次注入（10:55:55）：Ace 写入 `903MHz` 后约 1 秒补回 `629MHz`；7 Pro 写入 `585MHz` 后 12 秒内补回 `345MHz`（日志受 5 分钟限流，读回已确认）；10:56:08 复核两机均为目标值 / `444`。

## 成品

- 模块包：`power-balance-magisk-v2.8.0-fix.zip`
- 大小：82,326 bytes
- SHA256：`1a160221fd5a0bb894a0d39285091f1925628b379aaf90ee87ff35631fb2bed8`
- `service.sh` SHA256：`706aa082a1100f91e0b05443c24e0e48812a24261045497e6d54a345708eb02a`
- 源码包：`power-balance-src-v2.8.0-fix.tar.gz`
- 源码包大小：106,802 bytes
- 源码包 SHA256：`c6f2a5b70842fd5c5cd4fedc134ebe5d2ff5b2824fd9eab3b351365da62254af`

## 说明

2.8.0 修复版不改变“低电量/息屏降频、条件结束还原”的核心，只把 GPU 这条链路补完整：KGSL 双节点同写、只读锁、5 秒快速护栏、权限备份还原。CPU 和其他 GPU 平台仍按 2.8.0 初版的逻辑运行。
