# 续航天平 PowerBalance v2.7.9 测试报告

## 版本

- 版本：v2.7.9
- versionCode：21
- 基线：v2.7.8 / versionCode 20

## 本次改动

- 新增 `drift_repair`（默认 1）：检测到 CPU `scaling_max_freq` / GPU `max_freq` 被 ROM 抬回更高值时补写目标，只补高不补低；同一组漂移日志去重。
- `repair_node`：兼容 `0444` 节点，普通写失败时临时 `chmod 644`，写完恢复原权限；失败记录 `drift repair write failed`。
- governor 回退：`gov_switch=1` 且检测到 ROM 覆盖时写入 `GOVFALLBACK 1`，本服务周期不再反复切 governor；配置变化或重启后重试。
- min 夹紧：目标低于当前 `scaling_min_freq` 时，将目标夹到 min、同步 state 并补写，避免 WebUI 显示不可达目标。
- 运行中配置诊断：`log_config_diag` 在每轮 `load_config` 后比较未知键/非法值集合，变化时写日志并去重。
- WebUI 新增「漂移修复」开关，版本徽标更新为 v2.7.9。
- `customize.sh` 升级迁移补 `drift_repair=1`，刷入文案改为对比 v2.7.8，自检数更新为 43 / 140。

## 回归结果

- 模块回归：**43 / 43 通过**
  - T31：模拟 ROM 抬高 CPU/GPU max，漂移修复把 p0 / p6 / GPU 写回 state 目标，日志出现 `repaired:`。
  - T32：模拟 ROM 把 policy0 governor 改回 `walt`，首次检测写 `GOVFALLBACK 1` 且 `gov:policy0` 只记录一次，后续轮询不重复刷。
  - T33：模拟 ROM 把 policy0 `scaling_min_freq` 抬到目标以上，目标夹到 1500000、state 同步、日志出现 `clamped:`。
- WebUI 回归：**140 / 140 通过**
  - 默认版本徽标 `v2.7.9`。
  - `drift_repair` 默认开启并正确回显。
- `dash -n`：service / action / customize / uninstall 全部通过
- 成品包 `unzip -t`：通过

## 真机验证

### OnePlus Ace 3 Pro（PJX110 / Android 16 / Magisk 31.1）

- 刷入 v2.7.9 / versionCode 21，重启后服务 PID 2777。
- 配置读取 `drift_repair=1`；state 为 `balanced`，CPU 四个 policy 与 GPU 目标写入成功。
- `gov_switch=1` 下 ColorOS 仍把 governor 拉回 `walt`；v2.7.9 检测后写 `GOVFALLBACK 1`，日志只出现一次 `gov: ROM override detected...`，之后未再重复切 governor。
- CPU/GPU 上限保持在 state 目标：policy0 1459200、policy2 2035200、policy5 1920000、policy7 2438400、GPU 629000000。

### OnePlus 7 Pro（GM1911 / Android 17 / Magisk 31.1）

- 刷入 v2.7.9 / versionCode 21，重启后服务 PID 2087。
- 配置读取 `drift_repair=1`；GPU 漂移修复实际生效：`585000000 -> 345000000`。
- CPU 受 ROM 动态抬高 `scaling_min_freq` 影响：
  - policy0 目标 1113600 被夹到当前 min 1382400，后续实际 max 1209600（低于目标，模块不反向抬高）。
  - policy7 在 max 825600 时记录 `below-target`；在 max 2227200 / min 2227200 时目标 2131200 不可达。
- 结论：v2.7.9 不再把“写入返回成功”当成一定生效；可修复的 GPU/CPU 漂移会补写，不可达目标会夹紧或记录 `below-target`，不会静默假装生效。

## 成品

- 文件：`power-balance-magisk-v2.7.9.zip`
- 大小：72,052 bytes
- SHA256：`e0ee43a86e2d4d832ba1268f5e7184cb872678fbc25f04cbaf7ce5ff2b5f8192`

## 未做 / 风险

- 7 Pro 的 CPU `scaling_min_freq` 由 ROM 动态调整，部分目标天然不可达；v2.7.9 选择夹紧到 min 或记录 `below-target`，没有强行下探 min，避免与 ROM 省电策略/温控互相打架。
- `0444` 节点的 `chmod` 回退依赖 root 与 SELinux 策略；Ace 3 Pro 的部分节点即使 chmod 后仍不可写，模块会记录失败，不会谎报成功。
- 微信打赏自动保存/扫一扫仍依赖微信版本对 `weixin://scanqrcode` / `weixin://dl/scan` 的支持；不支持时按设计退回微信首页。
- GitHub Release 和仓库主分支的 v2.7.9 发布状态以实际上传结果为准。
