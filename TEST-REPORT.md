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

- 本轮设备未上线：`adb devices`、`adb mdns services` 只有 7 Pro；旧端点 `192.168.0.12:43109`、`192.168.0.12:5555` 均连接超时。
- 未复刷 v2.7.10，以下为上一轮 v2.7.9 日志复核结论：
  - 5 次启动、5 次 governor 回退、0 CPU/GPU drift、0 `RESTORE FAILED`。
  - ColorOS 把 governor 拉回 `walt` 后，模块写入 `GOVFALLBACK 1`，之后只降频，不反复切 governor。
- v2.7.10 未修改 governor 回退分支，也未新增机型判断；Ace 的既有路径保持。

## 成品

- 文件：`power-balance-magisk-v2.7.10.zip`
- 大小：73,947 bytes
- SHA256：`1466bb2e26d7f1716c462a749b260f09b6d1dc34c96c06c9d8435ca9cf18048a`

## 未做 / 风险

- 7 Pro 的标准重启验证未完成：系统安全策略禁止通过 ADB 执行重启、关机或强制重启；本轮通过 Magisk 安装 + 热更新服务验证。`post-fs-data.sh`、`service.sh` 启动入口相对 v2.7.9 未改，仍建议下一次手动重启后复查一次开机自愈。
- 7 Pro 当前 backup 记录的是 ROM 锁频后的低值，不是最初高值；`0444` 高值还原只在 v2.7.9 的 action 日志中验证过，且写入后仍可能被 ROM 再次夹紧。
- 还原回读是“写后立即回读”，能发现毫秒级夹紧；ROM 若延迟数秒再夹紧，日志仍会先显示成功，需要结合后续实际频率判断。
- Ace 3 Pro 的 v2.7.10 实机复测未做，等设备重新开启无线调试后可补测。
