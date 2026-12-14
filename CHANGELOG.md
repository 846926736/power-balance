# 续航天平 PowerBalance v2.8.0（修复版）

**大版本：v2.7 全系列 → v2.8.0 · versionCode 22 → 23**

**修复版版本不变：v2.8.0 / versionCode 23**

本日志对比 **v2.7.0 ~ v2.7.10 整个 2.7 系列**，不是只对比 v2.7.10。

## 为什么要做 2.8.0

两台真机的日志暴露了 2.7 系列最后剩下的三个问题：

- **日志刷屏**：一加 7 Pro 的 499 行 `service.log` 里有 480 行是 `drift:`，`policy0` 的 blocked/repaired 交替出现，同一组条件每分钟重复；Ace 3 Pro 的 GPU 每个轮询周期都被 ColorOS 拉回 `903MHz`，模块再补写到 `629MHz`，同样刷屏。
- **节点互抢**：ROM 的 performance/thermal 服务会周期性把 `max_freq` 改回上限。2.7 每轮都补写，频率不低，但和 ROM 形成 60~80 秒一次的拉锯。
- **误导性 governor 日志**：Ace 的可用调度器里有 `uag/walt/scx`，模块仍打印 `expected=conservative`；虽然已有 `GOVFALLBACK 1`，看起来却像一直失败。

2.8.0 不改变“降频省电、结束还原”的核心，只把这三件事做干净。

## v2.7 全系列回顾

| 版本 | 主题 | 关键变化 |
|---|---|---|
| v2.7.0 | 双天平起点 | CPU/GPU 双天平、低电量/息屏降频、自动还原、GPU 自动识别，versionCode 12 |
| v2.7.1 | WebUI 成型 | 设备信息、打赏码、日志导出、14 节状态读取 |
| v2.7.2 | 兼容与保护 | 电池状态变体、卸载还原保护、导出错误提示 |
| v2.7.3 | 待机开销 | `exclude` 为空时跳过前台查询 |
| v2.7.4 | 更新入口 | WebUI GitHub 更新按钮 |
| v2.7.5 | GPU 边界 | extreme 无频率表回退、先备份 max 再改 min、卸载停服务、导出回退 |
| v2.7.6 | 运行中重套用 | 改 `gov/core/gpu` 下一轮自动生效、CPU 写失败回滚 |
| v2.7.7 | WALT | hispeed 只降不升，按 `policyN/walt/hispeed_freq` 探测 |
| v2.7.8 | 写放大 | 相同值跳过 write、非法配置回退、sleep 分片 5 秒 |
| v2.7.9 | 漂移修复 | `drift_repair`、CPU/GPU 补写、`0444` chmod、governor fallback |
| v2.7.10 | 目标稳定 | state 保存原始目标、desired/effective 分离、不反向抬高、`0444` 还原回读 |
| **v2.8.0** | **降噪与护栏 + GPU 双节点** | **漂移日志聚合、稳定主键、health 摘要、节点护栏退避、厂商 governor 预检、WebUI 运行健康；修复版补 KGSL `max_freq` / `max_gpuclk` 双写同锁与 5 秒快速护栏** |

## v2.8.0 初版新增

### 1. 漂移日志聚合：同一组受限条件不再每分钟刷屏

- `log_drift` 从“完整字符串不同就写”改为按 `dkey` 聚合：
  - 首次出现：完整记录一次；
  - 同一条件持续：默认 **30 分钟**补一条 `drift: sustained key=... hits=...` 摘要；
  - 条件消失：写一条 `drift: cleared`。
- 聚合键只取“主条件”，避免键抖动：
  - CPU 上限被抬高/压低优先；
  - 没有 CPU 上限问题时取 GPU；
  - 最后才用纯 governor。
  - CPU 统一用家族键 `cpu:limit`，GPU 统一用 `gpu:limit`；`policy0/2/5/7` 的具体受限项仍保留在 `DETAIL` / `LIMITS` 里。
  - 这样 Ace 的 CPU policy 子集怎么变都算同一组，7 Pro 的 policy0 min-block 也不会把日志拆成两种键。
- 一加 7 Pro 实测：同一组 `policy7 below-target + policy0 blocked` 只保留首条完整日志，后续进入 `HITS/SUPPRESSED` 计数；不再每 60 秒一行。
- Ace 3 Pro 的 `gpu 903→629` 不再因为 CPU 主键存在而每轮单独刷 `drift:`；GPU 护栏与 `guarded:` 详情仍保留。

### 2. 运行健康摘要：WebUI 一眼看到“有没有真的生效”

新增模块目录 `health` 文件（易失摘要，不参与还原）：

```
STATE stable|limited|guarded|gov|mixed
LEVEL balanced
KEY  cpu:limit
DETAIL ...
HITS 12
SUPPRESSED 11
GOV vendor:uag
LIMITS  policy0:1113600/1209600
GUARD  gpu:...:x2
TS ...
```

- `STATE limited`：有节点被 ROM 的 min/max 限制，目标暂时不可达。
- `STATE guarded`：节点反复被改回，护栏已退避。
- `STATE gov`：厂商 governor 接管，当前只降频。
- `STATE mixed`：受限与 governor 接管同时存在。
- `STATE stable`：目标已达成，或当前没有受限节点。
- WebUI 新增「运行健康」卡片：状态徽标、目标、governor、合并条数、受限节点、护栏退避。
- 停用/卸载还原成功时清理 `health`；`guard` 计数不因一次恢复或服务重启清零，只在 15 分钟窗口过期、持续低于目标或卸载时失效。

### 3. 节点护栏：不再和 ROM 每 60 秒互抢

- 同一节点 15 分钟内反复被改回，修复计数达到 **10 次**后降为每 **2 轮**补写一次；达到 **20 次**后降为每 **4 轮**。
- 节点短暂回到目标只结束 `guard` 提示，不清空计数；15 分钟窗口过期、持续低于目标或卸载时才清空。
- 计数按节点落盘（`guard/`），服务重启后仍能识别“这个 ROM 一直在改”；Ace 的 20:50 x2 退避不会因为 20:53 重启而重新从 0 开始。
- 进入退避时只写一条 `guard: ... repeated repairs=N -> backoff xN`，不刷屏。
- GPU 与 CPU 共用同一套护栏；`guarded:` 仍会出现在 drift 详情与 health 里。

### 4. 厂商 governor 预检：uag / walt / scx 直接只降频

- 应用档位前先检查每个 policy 的 `scaling_available_governors`。
- 发现 `uag`、`walt`、`scx` 时：
  - 不再先切 `conservative` 再被 ROM 改回；
  - 直接设置 `GOV_FALLBACK=1`，本会话只降频；
  - health 记录 `GOV vendor:uag` 等；
  - 日志写 `gov: vendor governor(s) ... present; frequency-only mode`。
- 没有厂商 governor 时，仍保留 2.7.9 的“检测到覆盖后回退”路径，兼容普通 ROM。
- 不再打印误导性的 `expected=conservative` 作为失败结论。

### 5. 受限节点摘要

- `apply_level` 记录 CPU/GPU 的 `desired != effective` 到 `APPLY_LIMITS`。
- health 的 `LIMITS` 直接列出受限节点，WebUI 可显示“被 min 抬到 … / 目标 …”。
- 漂移扫描里 `policyN:min` 与 `policyN:limit` 统一归并为 `policyN:limit`，避免 blocked/repaired 交替导致键抖动。

### 6. 继承 2.7 全系列并保留

- state 保存原始目标，desired/effective 分离，不反向抬高。
- `0444` 节点 `chmod` 写回、写后回读、还原回读。
- GPU 原子回滚、WALT hispeed 只降不升、配置热重套用。
- 卸载/停用还原保护、`exclude` 空跳过前台查询、同值跳过 write。
- WebUI 页头/页脚保留 `作者：酷安@一颗初心`；打赏二维码不含姓名/头像。
- 继续按 `cpufreq/policy*` 与 `devfreq/*` 自动发现，不写死机型。

## 2.8.0 修复版新增：ColorOS / KGSL GPU 双节点

### 7. 修复目标

2.8.0 初版在 Ace 3 Pro 上把 GPU 目标写到 `629MHz` 后，ColorOS 会反复把它抬回 `903MHz`，`health` 在 `guarded` 与 `mixed` 之间切换，`GUARD` 计数一路涨到 `x4`。修复版要求：目标写下去后，即使 ROM 在轮询间隙回写，也不能长时间停在 `903MHz`。

### 8. 根因

- devfreq `max_freq` 与 KGSL `max_gpuclk` 是联动节点：写任意一个，另一个会同步到相同频率。
- 初版只监控并写 `max_freq`；ColorOS 从 `max_gpuclk` 侧写回 `903MHz` 时，会把 `max_freq` 一起带回 `903MHz`。
- GPU 与 CPU 共用主轮询的 `x1/x2/x4` 护栏退避；Ace 轮询约 70 秒，`x4` 时最坏要等约 4 个轮询才补写一次。
- Ace 的 `available_governors` 只有 `msm-adreno-tz`，没有 `userspace`，不能靠切换 governor 固定频率。

### 9. 修复

- **KGSL 双节点同写、同备份、同锁**：GPU 限频时同时写 devfreq `max_freq` 与 KGSL `max_gpuclk`，一起备份、一起还原，并设为 `0444` 只读，挡住非 root 的 ColorOS performance 服务。
- **5 秒 GPU 快速护栏**：复用主循环已有的 5 秒分段唤醒，轮询间隙发现 GPU 被抬高就立即补回并重新上锁；只补高不补低，目标低于 `min_freq` 时跳过。
- **权限可逆**：备份中记录 GPU 节点原权限，还原时先写值再恢复权限；兼容初版的两行旧备份。
- **还原链路补齐**：`restore_all` 增加 `max_gpuclk` 阶段，GPU 原子回滚同时还原 `max_freq`、`min_freq`、`max_gpuclk`。
- **兼容性**：没有 KGSL 伴生节点的 Mali / g3d / gpufreq 设备保持初版行为；CPU 主逻辑、配置项、state 格式不变。

### 10. 安装向导：音量键两个入口

- **音量下键**：打开酷安作者主页，仍按“`coolapk://` 深链 → 指定包名的 https → 系统浏览器”三级回退。
- **音量上键**：跳转 QQ 反馈群 `517697821`，走 `mqqapi://card/show_pslcard` 群名片；QQ 不接这个链接时退回拉起 QQ 主界面，群号同时打印在刷入页，可手动搜索。
- **10 秒内二选一**，不按键直接继续，任何一个键都不会阻塞安装；未装酷安 / 未装 QQ 时只打印地址与群号。
- 群号可用环境变量 `PS_QQ_GROUP` 覆盖，链接可用 `PS_QQ_SCHEME` 覆盖，方便换成正式的群邀请链接。
- 只改安装流程，`service.sh`、WebUI、配置项都不动，版本继续是 `v2.8.0 / versionCode 23`。

## 兼容性

- 最低 Magisk 20.4+；两台实测机为 Magisk 31.1。
- 一加 7 Pro（GM1911 / Android 17 / SDK 37）：`powersave` 原厂 governor，`policy0/4/7`，GPU `2c00000.qcom,kgsl-3d0`。
- 一加 Ace 3 Pro（PJX110 / Android 17 / SDK 37）：`uag` 厂商 governor，`policy0/2/5/7`，GPU `3d00000.qcom,kgsl-3d0`。
- 其他机型仍按节点探测，识别不到就跳过；不保证所有机型逐一实测。

## 验证

### 自动化

- 模块回归：**60/60 通过**（初版 57 项 + T44 KGSL 双写/双锁 + T45 快速护栏 + T46 双节点还原与权限恢复）。
- WebUI 回归：**153/153 通过**。
- `dash -n`：service / customize / action / uninstall 全部通过。
- 成品包 `unzip -t`：通过。

安装向导用假 `am` / `pm` / `getevent` 跑了四个分支：

- 音量下 + 已装酷安：只发一条 `coolapk://www.coolapk.com/u/1361950 -p com.coolapk.market`。
- 音量下 + 未装酷安：回退 `https://www.coolapk.com/u/1361950`。
- 音量上 + 已装 QQ：发出 `mqqapi://card/show_pslcard?...uin=517697821&card_type=group...`，带 `-p com.tencent.mobileqq`。
- 音量上 + 未装 QQ：不误发链接，提示“未检测到 QQ，请手动搜索群号 517697821”。
- 不按键：0 条 `am` 调用，直接继续安装。

### 真机

一加 Ace 3 Pro（PJX110 / Android 17 / Magisk 31.1）：

- 应用后 `max_freq=629000000`、`max_gpuclk=629000000`，权限均 `444`。
- 重启后 10:55:08 复核仍为目标值 / `444`。
- 10:55:55 模拟 ColorOS 把两个节点改回 `903MHz` 并 `chmod 644`，约 1 秒被快速护栏补回 `629MHz` / `444`。
- 停止服务后两个节点回到 `903000000` / `644`，`state` / `backup` 清理干净。

一加 7 Pro（GM1911 / Android 17 / Magisk 31.1）：

- 应用后 `max_freq=345000000`、`max_gpuclk=345000000`，权限均 `444`。
- 启动阶段 `max_gpuclk` 被抬到 `585MHz`，10:52:44 由快速护栏在 25 秒内补回 `345MHz`。
- 10:55:20 复核仍为目标值 / `444`；10:55:55 再次注入 `585MHz`，12 秒内补回，10:56:07 读回 `345MHz` / `444`。
- 停止服务后两个节点回到 `585000000` / `644`。

## 成品

- 模块包：`power-balance-magisk-v2.8.0-fix2.zip`
- 大小：82,738 bytes
- SHA256：`274167ac1e56d2a14c5b10cfd31ccf22b049a667ded10d3839670471c809dea4`
- `customize.sh` SHA256：`0169fd27064b79d8e4fe783a74d7aad2256319f8fbe06a60e79a57b89aefd879`
- `service.sh` SHA256：`706aa082a1100f91e0b05443c24e0e48812a24261045497e6d54a345708eb02a`
- 源码包：`power-balance-src-v2.8.0-fix2.tar.gz`
- 源码包大小：101,023 bytes
- 源码包 SHA256：`eb3a339a7d33887675cd1ca2a4fedb43e413917780e6ae3bcf1b1453c4f813c8`

## 说明

2.8.0 修复版保持 `v2.8.0 / versionCode 23`，不改变“低电量/息屏降频、条件结束还原”的核心，只把 GPU 这条链路补完整：KGSL 双节点同写、只读锁、5 秒快速护栏、权限备份还原。CPU 和其他 GPU 平台仍按 2.8.0 初版的逻辑运行。刷入页新增音量下开酷安、音量上跳 QQ 群两个入口，只是安装向导的便利项。
