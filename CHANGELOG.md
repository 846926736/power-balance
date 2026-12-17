# 续航天平 PowerBalance v2.8.1

**对比上一版本：v2.8.0（versionCode 23）→ v2.8.1（versionCode 24）**

本次只针对双机日志暴露的三个实际问题做优化修复，并把 QQ 反馈群加入 WebUI。

## 1. ROM 更严格限频不再刷屏日志

- 之前 ColorOS / 温控把 `scaling_max_freq` 压得比模块目标更低时，模块虽然不反向抬高，但仍会每轮写 `drift: ... below-target` 和 `drift: cleared`；Ace 3 Pro 两天 500 行日志里 403 行是 drift。
- v2.8.1 把“ROM 更严格”从漂移日志中拆出：
  - 不写进入日志，也不写 cleared 日志；
  - 只累计到 `health` 的 `STRICT` 轮数和 `STRICT_DETAIL` 节点明细；
  - WebUI 运行健康显示“ROM 更严 N 项”和“当前频率 / 目标频率”，持续时间超过 1 轮时显示已持续轮数。
- 真正的“被 ROM 抬高 / 被 min 卡住 / governor 被改 / 节点护栏”仍按原聚合逻辑记录。

## 2. 还原回读改为统一校验，修正 KGSL 误报

- 之前 `restore_all` 按 `max_gpuclk → max_freq` 顺序逐个写、写完立刻回读；KGSL 两个节点联动，写第一个时会被另一个当前值暂时夹住，导致正常还原却被记成 `ROM clamped after write` 并累计 `restore: N node(s) clamped by ROM`。
- v2.8.1 修复：
  - 还原阶段改为 `governor → max_freq → min_freq → max_gpuclk → hispeed → online`；
  - 先把全部节点写回，再统一回读最终值；
  - 只有最终值仍与备份不符才记为 clamped，并保留 `(chmod fallback)` 提示。

## 3. 识别 Uperf 等外部 CPU 调度器

- 一加 7 Pro 上 Uperf Game Turbo 会把 CPU governor 切到 `powersave` 并动态改 `scaling_min_freq`，模块再写 CPU 上限会被持续拦住，health 永远 `limited`、每 30 分钟写一条 sustained。
- v2.8.1 新增外部 CPU 调度器检测：
  - 运行中的 `uperf` 进程，或已启用且无 `disable/remove` 标记的 `/data/adb/modules/uperf` 模块；
  - 识别到后跳过 CPU 限频，只保留 GPU 限频；
  - `state` 写入 `EXTCPU uperf`，`health` 写入 `EXTCPU uperf` 且 `STATE external`；
  - WebUI 徽标显示“外部接管”，接管项显示 `uperf · 跳过 CPU`，详情说明仅保留 GPU；
  - 外部调度器退出后下一轮自动重套用并恢复 CPU 限频；外部调度器在开机后晚启动时，通过模块目录预检测避免先写 CPU 再还原。

## 4. WebUI 新增 QQ 反馈群

- 新增独立「QQ 反馈群」卡片与页脚入口，群号 **517697821**。
- 点击后优先用 QQ 群名片深链 `mqqapi://card/show_pslcard?...&uin=517697821&card_type=group` 拉起 `com.tencent.mobileqq`；未安装 QQ 时提示手动搜索群号。
- 刷入页原有快捷入口保持不变：音量下 = 酷安作者主页，音量上 = QQ 群 517697821。

## 5. 版本与兼容

- 版本：`v2.8.1` / `versionCode 24`。
- 保留 v2.8.0 全部能力：KGSL 双节点同写同锁、5 秒 GPU 快速护栏、权限备份还原、漂移聚合、节点护栏退避、厂商 governor 预检、打赏弹窗隐私处理与页头页脚酷安昵称。
- 回归测试：模块 **63/63**、WebUI **169/169** 通过。
