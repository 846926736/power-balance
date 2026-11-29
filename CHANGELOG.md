# 续航天平 PowerBalance v2.7.8

**小改版：v2.7.7 → v2.7.8 · versionCode 19 → 20**

本日志只列与上一版 **v2.7.7** 的差异。

## 模块优化

- `write_node` 写入前先读回当前值；目标值与当前值相同时直接跳过，不再重复写 sysfs。减少无意义唤醒和日志噪声，`action.sh` 的还原路径同步生效。
- 配置自检：`enabled`、`mode`、`level`、`threshold`、`poll`、`log_lines`、`gpu_devices` 等键出现非法值或越界值时，回退到安全默认值，并在 `service.log` 记录键名和回退值，不再静默忽略。
- 停止/卸载响应更快：轮询 sleep 分片从最长 10 秒缩短到 5 秒，停用、卸载或收到停止信号后最多 5 秒进入还原流程。

## WebUI

- 恢复页头和页脚的酷安昵称：`作者：酷安@一颗初心`，不再使用“独立开发 / 独立维护”替代。
- 打赏二维码从裸码改为卡片式展示：暖金外框、支付宝 / 微信标识、角标、虚线分隔和“扫码支持 · 感谢你的心意”；二维码本身保持纯码，不叠加任何元素，不改变识别区域。
- 微信打赏点按流程：先把 `wechat.png` 保存到 `Pictures/PowerBalance/PowerBalance-wechat-qr.png`，触发媒体扫描，再尝试 `weixin://scanqrcode` / `weixin://dl/scan`；微信版本不支持 scheme 时退回微信首页，并提示从相册选择刚保存的二维码。
- 保留打赏隐私说明：二维码不含姓名、头像等个人信息；打赏不影响模块功能。
- 版本徽标更新为 v2.7.8。

## 兼容性

- 没有新增机型判断，没有写死 OnePlus / 高通路径；CPU 继续按 `cpufreq/policy*` 自动发现，GPU 继续按 `devfreq/*` 自动发现。
- `kgsl-busmon` 等 `*bus*` 节点继续排除，不会被限频。
- 白名单、备份还原顺序、GPU 原子回滚和 WALT 只降不升逻辑保持不变。

## 验证

- 模块回归：**40/40 通过**（新增 T29 非法配置告警、T30 相同目标值跳过写入）。
- WebUI 回归：**139/139 通过**。
- `dash -n`：service / action / customize / uninstall 全部通过。
- 成品包 `unzip -t`：通过。

## 成品

- 文件：`power-balance-magisk-v2.7.8.zip`
- 大小：71,148 bytes
- SHA256：`fe701f7508c406f15d928219d0d4f395ec6daf5a9372298c98b253a73981ea94`

## 说明

v2.7.7 的实机验证结论继续有效；v2.7.8 本轮改动集中在写入去重、配置告警、停止响应和 WebUI，尚未重新真机刷入。建议先在本机确认可用，再上传 GitHub / 创建 Release。
