# 续航天平 PowerBalance v2.7.10 测试报告

## 版本

- 版本：v2.7.10
- versionCode：22
- 基线：v2.7.9 / versionCode 21

## 本次改动

- 删除 `update_state_target`：state 里的 `policyN 目标` 恢复为“原始目标”，不再被动态 `scaling_min_freq` 改写。
- `apply_level` CPU 逻辑拆成 `desired` / `eff`：`desired` 只受 `cpuinfo_min_freq` 约束，`eff` 不高于当前 max；目标低于当前 min 时写 min；当前 max 已低于 min 时保持低 max，不反向抬高。
- GPU 逻辑同样拆成 `gdesired` / `geff`，state 保存原始目标。
- 漂移检测不再回写 state；目标低于 min 时只压当前 max 到 min 或记录 `blocked`。
- 新增 `write_node_chmod`：`repair_node`、`restore_all`、CPU/GPU 施加限制、`action.sh`、`uninstall.sh` 共用；`0444` 节点临时 `chmod 644` 后写回并恢复原权限。
- 还原写成功后立即回读，日志区分 `readback=... (ROM clamped after write)`、`(chmod fallback)` 和普通成功。
- CPU `pick_freq` 优先以 `cpuinfo_max_freq` 为 base，GPU `pick_gpu_freq` 优先取 `available_frequencies` 最高档；实际写入仍受当前 max 限制。
- 频率乘法改为先除后乘，修复 32 位 shell 下 `585000000*70` 溢出。
- governor 漂移日志改为 `gov:policyN=当前值 expected=期望值`。
- WebUI 版本徽标 v2.7.10；目标显示 `→ 目标`，受限时加 `· 受限`。

## 回归结果

- 模块回归：**51 / 51 通过**
  - T33：min 抬高时只压当前 max，原始目标保持 900000。
  - T34：当前 max 低于 min 时保持低频 1200000，不反向抬高。
  - T35：首次应用保留原始目标，实际写到 min（900000 / 1500000）。
  - T36：GPU 保留原始目标，实际写到 min（400000000 / 600000000）。
  - T37：`0444` 节点施加限制成功，写后权限恢复为 444。
  - T38：CPU 目标按硬件上限算，实际受当前 max 限制（900000 / 1200000）。
  - T39：GPU 目标按可用最高档算，实际受当前 max 限制（400000000 / 345000000）。
- WebUI 回归：**143 / 143 通过**
  - 版本徽标 v2.7.10。
  - 目标受限标记与注释回显正确。
- `dash -n`：service / action / customize / uninstall 全部通过。
- 成品包 `unzip -t`：通过。

## 真机验证

### OnePlus 7 Pro（GM1911 / Android 17 / Magisk 31.1）

- 通过 Magisk 安装 v2.7.10 / versionCode 22，自检输出“模块 51 项 / UI 143 项通过”，配置保留。
- 热更新服务后单实例 PID 30285，state：
  - `policy0 1113600`
  - `policy4 1497600`
  - `policy7 2131200`
  - `gpu:2c00000.qcom,kgsl-3d0 345000000`
- GPU 溢出修复生效：`available_frequencies` 最高 585000000，balanced 70% 目标为 345000000；修复前同一公式得到 257000000。实际 devfreq `max_freq=345000000`，与 state 目标一致。
- CPU 目标不再被动态 min 改写：ROM 把 policy0 min/max 锁在 1209600 或 1382400 时，state 仍保留 1113600，日志记录 `blocked: policy0:target=1113600<min=...`，没有把 1113600 改成 min。
- policy7 被 ROM 锁在 825600、低于目标 2131200 时，日志记录 `below-target`，模块不反向抬高，也不改写 state。
- `action.sh` 停用：服务在下一轮轮询还原 devfreq 585000000 与 CPU 当前 max，backup/state 清空；重新开启后恢复单实例运行。
- 漂移日志去重：同一组漂移在连续两轮轮询中只记录一次。

### OnePlus Ace 3 Pro（PJX110 / Android 16 / Magisk 31.1）

- 2026-12-08 在第二台 PC 通过 USB 连接（serial `554a21ae`），确认设备已安装最终 v2.7.10 / versionCode 22；`service.sh`、`action.sh`、`uninstall.sh`、`customize.sh`、`module.prop`、`webroot/index.html` 的 SHA256 与 Release 包逐项一致，排除了旧候选包。
- 关键文件哈希：
  - `service.sh` `da0fd2d3400bcedce6277a1a8eb553a700eece574a8fe197def33310ec9857bc`
  - `action.sh` `1ead2a98415e0c42bafc67c40b7e2c88ea9535e6e16a1a1c3f06a02cf3431766`
  - `uninstall.sh` `9f05c761fef2a51048027cdb747ccd830b2c1b176b1bb72503a6754595f3fe23`
  - `customize.sh` `4bd03bb514fe2fc72b8e98e6bf05716c459d5637f992d668cc549253c462ed6c`
  - `module.prop` `669fbba07a57dae4a56df875e7840d032b28f1db65237a82fee50dc9d3cdad45`
  - `webroot/index.html` `0f3cbf497998d49aeb4ca38e12637b457b41786b5a47bf9072ca564dc9718170`
- 07:47 开机自启，PID 2794；state 目标为 `policy0=1459200 / policy2=2035200 / policy5=1920000 / policy7=2438400`，GPU 目标 `629000000`。
- 首次应用时 ROM 当前 min 较高，日志记录 `desired=1459200 effective=1920000`、`desired=2035200 effective=2956800`；下一轮检测到 ColorOS 把 governor 拉回 `walt`，写入 `GOVFALLBACK 1` 并转入只降频模式，随后把实际 max 拉回目标；全程没有 `RESTORE FAILED`。
- 09:29 执行 `action.sh` 停用：governor 还原，CPU max 回到 `2265600 / 3148800 / 2956800 / 3244800`，GPU `903000000`；日志为普通 `restored`，没有 readback 夹紧提示。
- 09:31 设备以 `reboot,shell` 原因重启（不是 kernel panic），服务以 PID 2494 自启；当时配置仍为 `enabled=0`，所以只启动不降频。
- 重启后重新建立的原值备份为：CPU max `2265600 / 3148800 / 2956800 / 3302400`，GPU `903000000`，governor 全为 `walt`。
- 09:40 第二次停用：governor 回到 `walt`，CPU max 回到 `2265600 / 3148800 / 2956800 / 3302400`，GPU `903000000`；备份目录清空。还原值与重启后的原值备份逐项一致。
- 09:41 再次启用，09:41:52 应用成功；实际 CPU max 为 `1459200 / 2035200 / 1920000 / 2438400`，governor 为 `conservative`，GPU `629000000`。连续两轮轮询后目标/实际值保持不变，没有重复漂移日志。
- 09:45 设备再次重启（`shutdown,userrequested`，用户主动）。停机前服务在 09:45:14 执行 `restoring before stop` 并完整还原；09:45:36 服务以 PID 2598 自启，09:45:39 重新应用 balanced，目标仍为 `1459200 / 2035200 / 1920000 / 2438400`、GPU `629000000`。09:47:00 ColorOS 再次把四个 governor 拉回 `walt`，模块写入 `GOVFALLBACK 1` 并转入只降频模式，实际 CPU max 保持目标值，没有 `RESTORE FAILED`。这次完整验证了“停机还原 → 开机自启 → 应用 → ROM governor 回退”链路。
- 该机 CPU `scaling_max_freq` 权限为 664、GPU devfreq `max_freq` 为 644，本次没有实际走到 `0444` chmod 分支；该分支由回归 T37 和 7 Pro 的 action 日志覆盖。

## 成品

- 文件：`power-balance-magisk-v2.7.10.zip`
- 大小：73,947 bytes
- SHA256：`1466bb2e26d7f1716c462a749b260f09b6d1dc34c96c06c9d8435ca9cf18048a`

## 未做 / 风险

- 7 Pro 的标准重启验证未完成：系统安全策略禁止通过 ADB 执行重启、关机或强制重启；本轮通过 Magisk 安装 + 热更新服务验证。`post-fs-data.sh`、`service.sh` 启动入口相对 v2.7.9 未改，仍建议下一次手动重启后复查一次开机自愈。
- 7 Pro 当前 backup 记录的是 ROM 锁频后的低值，不是最初高值；`0444` 高值还原只在 v2.7.9 的 action 日志中验证过，且写入后仍可能被 ROM 再次夹紧。
- 还原回读是“写后立即回读”，能发现毫秒级夹紧；ROM 若延迟数秒再夹紧，日志仍会先显示成功，需要结合后续实际频率判断。
- Ace 3 Pro 本轮有两次重启：09:31 `reboot,shell`（触发者未确认）和 09:45 `shutdown,userrequested`（用户主动）；都不是 kernel panic。09:45 这次完成了标准重启验证，服务自启、停机还原、重新启用均正常。
- Ace 3 Pro 的 CPU/GPU 节点权限为 664/644，本次未实际走到 `0444` chmod 分支；该分支由回归 T37 与 7 Pro 的 action 日志覆盖。
