# 续航天平 PowerBalance v2.7.9

**小改版：v2.7.8 → v2.7.9 · versionCode 20 → 21**

本日志只列与上一版 **v2.7.8** 的差异。

## 模块修复

- 新增 `drift_repair`（默认开启）：检测到 ROM / 性能服务把 `scaling_max_freq`、GPU `max_freq` 抬回更高值时，下一轮自动补写目标；只补高、不补低，系统已经压得更低时不反向抬高。
- 漂移修复覆盖 CPU 与 GPU；同一组漂移只记录一次，避免每分钟刷 `service.log`。
- 兼容 `scaling_max_freq` 被 ROM 改成 `0444` 的机型：普通写失败时临时 `chmod 644`，写完恢复原权限，再记录结果。
- governor 回退：`gov_switch=1` 时若检测到 ROM 覆盖 governor，写入 `GOVFALLBACK 1`，本服务周期内不再反复切 governor、不再重复记录 governor drift；改配置或重启后重新尝试一次。
- min 夹紧：运行中 ROM 把 `scaling_min_freq` 抬到目标以上时，把 state 目标夹到当前 min 并补写，避免 WebUI 继续显示不可达目标。
- 运行中配置诊断：`load_config` 每轮执行后，如果未知键 / 非法值集合发生变化，立即写 `service.log` 并去重；不再只有启动时告警。

## WebUI

- 版本徽标更新为 v2.7.9。
- 新增「漂移修复」开关，默认开启；关闭后只记录 drift 日志，不补写。
- 页头/页脚继续保留 `作者：酷安@一颗初心`。
- 打赏二维码继续保持纯码，不含姓名、头像等个人信息。

## 兼容性

- 没有新增机型判断，没有写死 OnePlus / 高通路径；CPU 继续按 `cpufreq/policy*` 自动发现，GPU 继续按 `devfreq/*` 自动发现。
- `kgsl-busmon` 等 `*bus*` 节点继续排除，不会被限频。
- 白名单、备份还原顺序、GPU 原子回滚和 WALT 只降不升逻辑保持不变。
- `customize.sh` 升级迁移会给旧配置补 `drift_repair=1`。

## 验证

- 模块回归：**43/43 通过**（新增 T31 漂移修复、T32 governor 回退、T33 min 夹紧）。
- WebUI 回归：**140/140 通过**。
- `dash -n`：service / action / customize / uninstall 全部通过。
- 成品包 `unzip -t`：通过。
- 真机：OnePlus Ace 3 Pro（PJX110 / Android 16 / Magisk 31.1）与 OnePlus 7 Pro（GM1911 / Android 17 / Magisk 31.1）均已刷入 v2.7.9 / versionCode 21 并重启；服务正常启动，`drift_repair=1`。

## 成品

- 文件：`power-balance-magisk-v2.7.9.zip`
- 大小：72,052 bytes
- SHA256：`e0ee43a86e2d4d832ba1268f5e7184cb872678fbc25f04cbaf7ce5ff2b5f8192`

## 说明

Ace 3 Pro 上 `gov_switch=1` 仍会被 ColorOS 拉回 `walt`，v2.7.9 已按设计回退为“只降频”，没有再反复切 governor；CPU/GPU 上限保持在模块目标值。

OnePlus 7 Pro 上 GPU 漂移修复已实际生效（`585000000 -> 345000000`），CPU 受 ROM 把 `scaling_min_freq` 抬高影响，部分目标不可达时会夹到 min 或记录 `below-target`，不再把无效值当成已生效。
