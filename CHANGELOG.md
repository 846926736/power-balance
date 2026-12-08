# 续航天平 PowerBalance v2.7.10

**稳定性修复版：v2.7.9 → v2.7.10 · versionCode 21 → 22**

本日志只列与上一版 **v2.7.9** 的差异。

## 模块修复

- 修复 OnePlus 7 Pro 上目标被“棘轮”顶高：`state` 现在保存**原始目标**，不再保存被 ROM 动态 `scaling_min_freq` 夹过的值；删除 `update_state_target`。ROM 抬高 min 只影响本轮实际写入，不会把 balanced 目标一路改高，等 ROM 放宽限制后还能回到原目标。
- 重写 CPU / GPU 施加逻辑：`desired` 与 `effective` 分离。`desired` 只受硬件下限约束；`effective` 不高于当前 max，目标低于当前 min 时写 min；如果当前 max 已经低于 min，保持更低的 max，**绝不为了夹到 min 反而抬高频率**。
- 漂移检测不再修改 state。目标低于当前 min 时只记录 `blocked` 或把当前 max 压到 min；当前 max 已低于 min 时保持低频，不反向抬高。
- 还原统一走 `write_node_chmod`：`scaling_max_freq` 等节点是 `0444` 时，临时 `chmod 644`，写完恢复原权限。`action.sh`、`uninstall.sh` 的还原也使用同一逻辑，不再只覆盖 service。
- 还原写成功后立即回读：日志会记录 `readback=... (ROM clamped after write)`，不再只信 `write()` 返回值；写失败则保留 backup 继续重试。
- 修复 32 位 shell 乘法溢出：GPU 频率从 `base * pct / 100` 改为先除后乘，OnePlus 7 Pro 上 `585000000 * 70` 不再溢出成负数、不再把 GPU 目标算成最低档 257MHz。
- CPU 目标基准改为优先 `cpuinfo_max_freq`，GPU 目标基准优先 `available_frequencies` 最高档；实际写入仍受当前 max 限制。ROM 压低当前 max 时，同一档位的原始目标不会越算越低。
- governor 检测日志改为 `gov:policyN=当前值 expected=期望值`，只表示“检测到 ROM 覆盖”，不再写成容易误解的 `walt->conservative`。
- `drift_repair` 注释补充：state 保留原始目标，不会被动态 min 改写。

## WebUI

- CPU / GPU 目标改为显示“→ 目标”；目标低于当前 cap 时追加 `· 受限`。
- 注释和帮助文案说明：state 里是原始目标，实际值可能被 ROM 当前 min/max 限制。
- 版本徽标更新为 v2.7.10。
- 页头/页脚继续保留 `作者：酷安@一颗初心`；打赏二维码保持纯码，不含姓名、头像等个人信息。

## 兼容性

- 没有新增机型判断，没有写死 OnePlus / 高通路径；CPU 继续按 `cpufreq/policy*` 自动发现，GPU 继续按 `devfreq/*` 自动发现。
- `kgsl-busmon` 等 `*bus*` 节点继续排除，不会被限频。
- 白名单、备份还原顺序、GPU 原子回滚和 WALT 只降不升逻辑保持不变。
- `customize.sh` 刷入文案改为对比 v2.7.9，自检数更新为 51 / 143。

## 验证

- 模块回归：**51/51 通过**（新增 T34 当前 max 低于 min 不抬高、T35 CPU 原始目标、T36 GPU 原始目标、T37 0444 施加限制、T38/T39 硬件基准）。
- WebUI 回归：**143/143 通过**。
- `dash -n`：service / action / customize / uninstall 全部通过。
- 成品包 `unzip -t`：通过。
- OnePlus 7 Pro 真机：GPU 目标由溢出的 `257000000` 修正为 `345000000`，state 与 devfreq 实际值一致；CPU state 目标 `1113600 / 1497600 / 2131200`，实际 max 被 ROM 固定在更低值时只记录 `blocked`，不再改写目标。
- OnePlus Ace 3 Pro 真机：确认安装最终 v2.7.10（6 个关键文件哈希与 Release 包一致）；用户重启后服务自启、停用还原、重新启用均通过。ColorOS 把 governor 拉回 `walt` 时记录 `GOVFALLBACK 1`，之后只降频，不反复切换。

## 成品

- 文件：`power-balance-magisk-v2.7.10.zip`
- 大小：73,947 bytes
- SHA256：`1466bb2e26d7f1716c462a749b260f09b6d1dc34c96c06c9d8435ca9cf18048a`

## 说明

OnePlus 7 Pro 的 `scaling_min_freq`、`scaling_max_freq` 会被 ROM 动态改写。v2.7.10 不再把“目标被夹到 min”写回 state，因此 WebUI 会同时显示原始目标和 `· 受限` 标记；ROM 把整个集群锁在某个频率时，模块不会为了“达标”反向抬高频率，也不会谎报完全生效。
