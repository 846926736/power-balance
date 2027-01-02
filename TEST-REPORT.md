# PowerBalance v2.8.7 测试报告（后台休眠与息屏检测专项优化）

版本：`v2.8.7`（`versionCode=30`）
测试日期：2027-01-02
对比基线：`v2.8.6`（`versionCode=29`）

## 1. 本轮改动清单

| 方向 | 服务端实现 | WebUI 实现 |
|---|---|---|
| 后台唤醒开销 | `decide_and_apply()` 删除“只要 `sched_off_only=1` 且任一时段启用就强制 `SCHED_WAKE_GUARD=1`”的全局块；仅 `SCHED_ON=1` 或 `SCHED_HIT=1`（窗口内生效 / 亮屏暂停）时保持守卫，窗口外由主循环按 poll 节奏进入下一时段 | 无布局改动，仅 `verBadge` 同步为 `v2.8.7` |
| 分段休眠片长 | `sleep_chunked()` 动态片长：`PHONESAVER_SLICE_MAX` 为空时，`SCHED_WAKE_GUARD=1` → 10 秒；否则 15 秒（GPU 护栏 / 空闲）；显式值合法范围 1–30 秒 | — |
| 息屏检测快路径 | `read_screen()` 改为：测试钩子 → `fb0/blank` → 先扫描 DRM 已连接 `card*-*` 的 `status` / `dpms`；`dpms=Off` 直接 `return 0`，不调用 `dumpsys power`；`dpms=On` 时仍走 `dumpsys power` 的 `mWakefulness` 区分亮屏 / AOD；`dumpsys` 不可用则按 dpms 返回 1 / 2 | — |
| 版本与自检 | `module.prop` 升 `v2.8.7 / versionCode 30`；`customize.sh` 更新说明改为「对比 v2.8.6」，安装自检写「模块 102 项 / UI 322 项通过」 | `index.html` 静态版本徽标与断言改为 `v2.8.7` |

说明：本版无新增配置键，无新功能；默认配置仍沿用一加 7 Pro 在用设置，定时规则、省电档位、冲突检测与安装向导选项保持不变。

## 2. 自动化回归

| 测试集 | 结果 | 本轮新增 / 调整覆盖 |
|---|---|---|
| 服务端 shell 沙箱回归（dash） | **102 / 102 通过** | **T87** 息屏快检：`card0-DSI-1` 连接且 `dpms=Off` 时直接判息屏并切 `extreme`，模拟 `dumpsys` 的 called 标记未生成（确认未调用 `dumpsys power`）；**T88** 定时窗口外（`23:00-07:00` 之外）保持 `balanced`，`health` 为 `SCHED idle (off-only=1)`，不误触发守卫；T70 / T86 版本断言更新为 v2.8.7 / 30 |
| WebUI jsdom 回归 | **322 / 322 通过** | `@VER@` 与两处 `verBadge` 断言同步为 v2.8.7，其余用例保持通过 |

## 3. 真机验证

### 3.1 安装与重启（2027-01-02 14:46 起）

两台手机均通过无线 ADB 推送 `power-balance-magisk-v2.8.7.zip` 到 `/data/local/tmp/pb287.zip`，执行 `su -c 'magisk --install-module /data/local/tmp/pb287.zip'`，安装向导不按键走默认「保留原配置 + 补齐新键」，随后重启。7 Pro 约 20 秒上线；Ace 约 6 分钟后恢复无线调试上线（期间通过 `adb mdns services` 重新发现地址）。安装后已清除 `/data/local/tmp` 下的临时包与探针脚本。

### 3.2 双机核对结果

| 核对项 | 一加 7 Pro（GM1911） | 一加 Ace 3 Pro（PJX110） |
|---|---|---|
| 版本 | `v2.8.7` / `versionCode 30` | `v2.8.7` / `versionCode 30` |
| 关键文件 MD5（service.sh / index.html / module.prop / customize.sh） | 与包内一致：`ae4cfd04…` / `2c5f76f2…` / `e0634bfc…` / `61321535…` | 同左 |
| 服务进程 | PID 1989 | PID 3330 |
| 运行档位 / state | `balanced`；`policy0 1113600 / policy4 1497600 / policy7 2131200 / gpu 345000000` | `balanced`；`policy0 1459200 / policy2 2035200 / policy5 1920000 / policy7 2438400 / gpu 629000000` |
| 保留的原定时时段 | `22:00-08:30`、`12:30-19:55` | `23:30-06:40`、`12:30-14:30` |
| 启动日志 | 0 条 error / 冲突，`conflict: none detected` | 0 条 error / 冲突，`conflict: none detected` |
| `health` 摘要 | `STATE stable / SCHED idle (off-only=1, skip:holiday:2)` | `STATE gov / SCHED idle (off-only=1)` |
| 核对时屏幕状态 | `DPMS=Off / Asleep`（息屏快路径已走到） | `DPMS=Off / Dozing`（息屏 AOD 同样命中断路） |

结论：新包已在两台真机完成覆盖安装并重启生效，原有配置与定时时段保留，启动日志无报错，`balanced` 限频正常。

### 3.3 自耗电与唤醒采样

| 指标 | 一加 7 Pro | 一加 Ace 3 Pro |
|---|---|---|
| 重启后诊断窗口 | uptime 1085.12s | uptime 1097.06s |
| 模块 shell 累计 CPU 时间 | 3.47s（TICKS=347） | 3.11s（TICKS=311） |
| 单核折算占用（诊断口径） | 约 0.32%（此前口径约 0.52%） | 约 0.29%（此前口径约 0.36%） |
| 采样到的唤醒节奏 | 约 15 秒一次 GPU 护栏小唤醒、约 70 秒一次完整 poll | 约 15 秒一次 GPU 护栏小唤醒、约 65 秒一次完整 poll |

- Ace 采样 ctxt 区间：`15:03:13 +19`、`15:03:42 +19`、`15:03:55 +258`（一次完整决策轮询），确认不再每 5 秒空醒。
- 口径说明：CPU 时间取自 `/proc/<pid>/stat` 中 shell 自身累计 tick，未计入子进程 fork 时的全部 CPU，与此前诊断口径一致，用于前后对比。

## 4. 包内关键文件校验

| 文件 | 大小 | MD5 | SHA-256 |
|---|---|---|---|
| `service.sh` | 107879 B | `ae4cfd043e7eab82a4b248f6698ffe5d` | `3d14b4b260f46fb367563fb9f8d15bb5bbfb5ecd6007a04652003fbd9ca01fbf` |
| `webroot/index.html` | 152830 B | `2c5f76f21f5dd19710ac9b6b889cec2f` | `0c631d4f9bc9422c9d6f17b49556122014a79646ddbfdef1a6da42f4d48654e9` |
| `applabel.dex` | 3556 B | `f50b7503ec2968b0114160cec67ccd2e` | `ee1fafffbc1c07d8265a3979478c8b5a89a78718e847692ed42332a30550468a` |
| `customize.sh` | 15431 B | `613215352837124898996d760f58fabd` | `7cb16c525fd2eae6e37ced26c54e3907a28f288b6b25d0eb26f35f359487818b` |
| `config.example` | 8289 B | `bbf71c7a6227251d23e38983307e0ffb` | `51e0d895c1a1e88a71e74fb04e8afb7c9b2ad7e61435c32d74340eae516bb3eb` |
| `module.prop` | 501 B | `e0634bfc39470aa12747f46bc3a6fe44` | `b339ba4528b493b46a36df4b8081c631a3739816560b3fadc47c3cbb78f2973a` |

- `power-balance-magisk-v2.8.7.zip`（120541 字节，21 个条目）
  SHA-256：`cf2acc47f322a1fafb1700c41a3ada483c67e4a9089f1393caf617335192b2ed`
- `power-balance-src-v2.8.7.tar.gz`（163388 字节）
  SHA-256：`5bd25bec3b06aea4d61a1993044cacec16514f3be1242f710a890efaba09c64f`
