# 续航天平 PowerBalance v2.8.0 测试报告

## 版本

- 版本：v2.8.0
- versionCode：23
- 基线：v2.7.10 / versionCode 22

## 本次改动

- `log_drift` 改为按 `dkey` 聚合：首次完整记录，30 分钟 `sustained`，条件消失 `cleared`；`DRIFT_HITS` / `DRIFT_SUPPRESSED` 写入 `health`。
- 聚合键改为稳定家族键：CPU 统一 `cpu:limit`，GPU 统一 `gpu:limit`，最后才用 governor；`policy0/2/5/7` 的具体受限项保留在 `DETAIL` / `LIMITS`，不因 policy 子集变化拆成多条日志键。
- 新增 `health_state` / `health_write`：`STATE / LEVEL / KEY / DETAIL / HITS / SUPPRESSED / GOV / LIMITS / GUARD / TS`，只在签名变化时落盘。
- 新增节点护栏 `guard_*`：窗口 900 秒，修复 10/20 次后降为每 2/4 轮补写；节点短暂回到目标只结束 `guard` 提示，不清计数；窗口过期、持续低于目标或卸载时才清；进入护栏只写一条日志。
- `apply_level` 新增 `APPLY_LIMITS`，记录 CPU/GPU `desired != effective`。
- 新增 `vendor_governors` 预检：`uag/walt/scx` 存在时 `GOV_FALLBACK=1`，直接只降频；health 记录 `GOV vendor:...`。
- 漂移扫描把 `policyN:min` 与 `policyN:limit` 归并为 `policyN:limit`；GPU 同样归并。
- `restore_all`、`action.sh`、`uninstall.sh` 成功还原时清理 `health`；`guard` 计数保留 15 分钟窗口，服务重启不丢；服务启动无 `state` 时只清理陈旧 `health`。
- WebUI 新增「运行健康」卡片、`@HEALTH@` 状态读取、健康解析与渲染；版本徽标 v2.8.0。
- 版本与文案：`module.prop` v2.8.0 / 23；`customize.sh` 对比 v2.7 全系列、自检 57/153；`config.example` 补充聚合/护栏/厂商 governor 说明。

## 回归结果

- 模块回归：**57 / 57 通过**
  - T40 漂移聚合：外部每 1 秒把 policy6 max 改回 3.2GHz，12 秒后 drift 行 1 条、health HITS=3、SUPPRESSED=2、KEY 为 `cpu:limit`、DETAIL 含 `policy6`。
  - T41 vendor governor 预检：`uag/walt/scx` 可用时保持 `uag`，state 有 `GOVFALLBACK 1`，health 有 `GOV vendor:...uag`，无 `gov not applied`。
  - T42/T42b/T42c GPU 护栏：手工写 guard 计数 12，GPU 被拉回 800MHz 时不立即回写，health `STATE guarded`；恢复 400MHz 后 guard 计数保留但 `GUARD` 提示清空；窗口内再次拉回仍保持 x2 退避。
  - T43 health 受限摘要：policy0 min 高于目标时 `STATE limited`，`LIMITS` 含 policy0。
- WebUI 回归：**153 / 153 通过**
  - 版本徽标 v2.8.0。
  - 第 16 节运行健康：稳定/受限/护栏/ROM 接管/混合、受限节点、合并条数、护栏退避。
  - 无 jsdom 脚本错误。
- `dash -n`：service / action / customize / uninstall 全部通过。
- 成品包 `unzip -t`：通过。

## 真机验证

### OnePlus 7 Pro（GM1911 / Android 17 / SDK 37 / Magisk 31.1）

- 通过 Magisk CLI 重新安装本次修复后的 v2.8.0，`module.prop` 为 `v2.8.0 / versionCode 23`，安装后 `service.sh` SHA256 为 `11a1a310...`；重启后服务自启。
- 日志由 2.7.10 的每分钟重复 `drift` 降为按主条件聚合；同一组 `policy7 below-target` 与 `policy0 blocked` 不再拆成两种键反复刷屏。
- health 实测（修复后同版本）：`STATE limited`、`KEY cpu:limit`、`DETAIL policy7 max=825600 below-target=2131200 ...`；`policy0` 的 min 夹取不再把键拆成第二种，`health` 不参与还原。
- 7 Pro 的 ROM 仍会把 `policy0` min 锁在 `1209600`、`policy7` max 锁在 `825600`；模块不再反向抬高，也不修改 state 原始目标。
- GPU 目标 `345000000` 与 devfreq 实际值一致；`585000000 * 70` 溢出修复继续生效。

### OnePlus Ace 3 Pro（PJX110 / Android 17 / SDK 37 / Magisk 31.1）

- 用户提供的 v2.8.0 运行日志（2026-12-12 20:02:27–22:50:05，导出 22:50:28）已确认设备在运行 v2.8.0 / versionCode 23。
- 启动日志：`gov: vendor governor(s) scx walt uag present; frequency-only mode`，`GOV_FALLBACK=1` 生效，未再切 `conservative`。
- GPU `3d00000.qcom,kgsl-3d0` 被 ColorOS 周期性拉回 `903000000`，模块补写 `629000000`；20:50:22 触发一次 `guard: ... repeated repairs=10 -> backoff x2`。
- ColorOS 在还原后仍会把 `policy7` 夹回 `2246400 / 2553600 / 2304000 / 2169600`，`policy0` 夹回 `1459200`；模块如实记录 `readback`，并新增 `restore: N node(s) clamped by ROM` 汇总。
- 修复包后的 2026-12-13 02:54 日志已确认修复生效：
  - `KEY cpu:limit` 稳定，CPU 受限只记 `sustained hits=5/7`，不再因 policy 子集变化拆键；
  - GPU 护栏 02:11 进入 `x2`，02:37 进入 `x4`；02:23、02:30、02:32 的 `cleared` 只是短暂恢复，计数没有被清零；
  - `vendor governor(s) scx walt uag` 空格已正常；
  - 同一时段日志从上一版 167 行降到 40 行（有效事件 32 条）。

## 关键文件 SHA256

- `service.sh` `11a1a31069302a420a3ad15b90942ed6c04372433ece5e0626fd4a30fd3d065c`
- `action.sh` `a1b0adbe2e6ffa4485f3192247b1f5d6edd25932ad1609f230450ae53b06301b`
- `uninstall.sh` `bf0a09dc7687efd58f8e3ad40e93d966d943b6f64311ab1a0aee35b23f35a6ef`
- `customize.sh` `617f7d160dbec9bc786cf78afc8d9de1f4734ff20e0146b41d380bc60d019d36`
- `module.prop` `a5edec272730fdd2d168e16d524623806a3ed713f9611c8c398c0928ff4f8d1d`
- `webroot/index.html` `53f377018a3b69b88fb6569290898089b24bc1bb77c210ad6037be77b626e553`
- `config.example` `0fdf66d292cb4962efc235c5d1e584649c2b13e7268ede2611bd3401b81de3f7`

## 成品

- 文件：`power-balance-magisk-v2.8.0.zip`
- 大小：80,298 bytes
- SHA256：`73166a59e94cf81819ec4a3a8aabd7cad8db259eca48f449b9df80c78e9a66ec`

## 未做 / 风险

- Ace 3 Pro 已通过 2026-12-13 02:54 日志确认修复包运行正常，护栏 x2/x4 与 `KEY cpu:limit` 均已实测；无需再补刷。
- 7 Pro 的 health 最终数值受 ROM 动态 min/max 影响，`STATE limited` 是真实受限，不是模块失败；WebUI 会显示受限节点与目标差异。
- 漂移聚合按家族键合并：如果同一轮里 CPU 与 GPU 同时异常，日志只完整记录一次，GPU 细节保留在 `DETAIL`、`GUARD` 与 `health`，不会丢失，但不会为 GPU 单独再刷一条 `drift:`。
- 护栏计数会跨服务重启保留 15 分钟；如果用户在窗口内反复停用/启用，仍可能看到一次 `guarded`，这是 ROM 持续回写的预期提示，不是新故障。
- 护栏退避只减少补写频率，不保证 ROM 不再改回；如果 ROM 把节点锁死，health 会持续显示受限，模块不会为了“达标”反向抬高频率。
