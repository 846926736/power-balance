# 续航天平 PowerBalance v2.7.8 测试报告

## 版本

- 版本：v2.7.8
- versionCode：20
- 基线：v2.7.7 / versionCode 19

## 本次改动

- `write_node` 写入前读回当前值；目标值与当前值相同时直接返回成功，不重复写 sysfs；`action.sh` 同步。
- 配置非法/越界值回退默认，并在 `service.log` 记录 `config: invalid value(s) fell back to safe defaults: ...`。
- `sleep_chunked` 单段上限从 10 秒改为 5 秒，停用/卸载/停止信号最多 5 秒进入还原。
- WebUI 恢复酷安昵称；打赏二维码改为卡片式展示；二维码本身保持纯码，不叠加内容。
- 微信打赏支持一键保存 PNG 到 `Pictures/PowerBalance`，并尝试 `weixin://scanqrcode` / `weixin://dl/scan`；失败退回微信首页。

## 回归结果

- 模块回归：**40 / 40 通过**
  - T29：`threshold=999`、`poll=abc` 触发告警并回退默认。
  - T30：目标值与当前值相同的只读节点不触发写入，不导致 CPU 回滚。
- WebUI 回归：**139 / 139 通过**
- `dash -n`：service / action / customize / uninstall 全部通过
- 成品包 `unzip -t`：通过

## 成品

- 文件：`power-balance-magisk-v2.7.8.zip`
- 大小：71,148 bytes
- SHA256：`fe701f7508c406f15d928219d0d4f395ec6daf5a9372298c98b253a73981ea94`

## 未做 / 风险

- v2.7.8 尚未重新真机刷入；v2.7.7 的 OnePlus Ace 3 Pro 实机结论继续有效，但新版本建议先在目标机型确认。
- `write_node` 的“相同值跳过”依赖节点可读；节点不可读时仍按原逻辑直接写入并重试，不会因为读不回而跳过。
- 微信自动保存和扫一扫跳转的 shell 命令已通过 UI 命令层测试与语法检查，但未在真机微信上验证；`weixin://scanqrcode` / `weixin://dl/scan` 若被当前微信版本屏蔽，会按设计退回微信首页。
- 配置告警只写日志，不会阻断服务启动；非法值仍按安全默认值运行。
- GitHub Release 和仓库主分支尚未上传 v2.7.8；按“实机确认可用后再上传”的规则，等确认后再发布。
