# PowerBalance v2.8.6 测试报告（本轮四项升级迭代）

版本：`v2.8.6`（`versionCode=29`，按要求版本号保持不变）
测试日期：2027-01-01
对比基线：`v2.8.5`（`versionCode=28`）

## 1. 本轮改动清单

| 需求 | 服务端实现 | WebUI 实现 |
|---|---|---|
| 定时任务按星期几运行 | `sched_days` / `sched2_days` / `sched3_days`（0–127 bitmask，bit0=周一…bit6=周日，默认 127）；`sched_eval` 按运行日过滤，跨午夜窗口后半段按开始日（昨天）判断；非法值告警并回退 127，前导零规范为十进制 | 三个时段卡片各加 7 个星期按钮与控制显示 + 「每天/工作日/周末」预设；`renderSchedNow` 同步按开始日判断，被跳过时显示「今日不运行」且不高亮 |
| 定时任务跳过节假日 | `sched_skip_holidays`（0/1 默认 0）与 `sched_holidays`（`YYYY-MM-DD` / `MM-DD` / `YYYY-MM-DD~YYYY-MM-DD`，逐 token 校验日期合法性与区间起止顺序，最多 100 条）；默认内置 2027 年法定节假日（国办发明电〔2026〕10 号）；命中跳过并记 `skip:holiday:N` | 新增开关、节假日输入框（清洗/去重/非法提示）、实时状态「已跳过…今天是节假日」「节假日跳过」徽标 |
| 本次充电后省电累计 | 新增 `stats_charge`（秒 / 次数 / 上次 uptime）；`stats_tick` 在 Charging/Full/Not charging 时清零并暂停；拔电后首次进入或重新进入次数 +1，持续省电按 uptime 差值累加，退出时结算；`decide_and_apply` 每轮刷新 `BAT_CHARGING` | 状态主卡新增「本次充电后」指标（`X时Y分 · Z次`，超 24 小时按天）；充电/已充满/接电源时显示对应状态；状态脚本新增 `@SCHG@` 分段；「重置省电统计」同时清 `stats` 与 `stats_charge` |
| 排除名单显示应用名 | 新增 `applabel.dex`（`com.pb.AppLabelDump`）：通过反射隐藏 API 豁免 + `Looper.prepareMainLooper` + `ActivityThread.systemMain()` 取系统 Context，调用 `PackageManager.getInstalledApplications` 过滤系统应用后输出 `包名\t应用名` | 应用选择器优先执行 `CLASSPATH=…/applabel.dex app_process /system/bin com.pb.AppLabelDump`；列表双行显示应用名+包名、按应用名排序；搜索匹配应用名或包名；dex 不可用时回退 `pm list packages -3` |
| 进入 WebUI 黑屏/卡顿优化 | — | 移除 `.bgfx` 三个 70–78vmax 动态光斑 + `mix-blend-mode:screen`、`body::before` 网格遮罩、`.hero::before` 460px 模糊光晕、卡片透明入场与滚动渐显（早期 `has-io` 脚本与 IntersectionObserver）、`textFlow`/`edgeSweep`/`logoGlow`/`nowPulse` 等无限重绘动画；改为静态多层径向渐变底图；保留开关/分段/弹窗/Toast/波纹等交互动画 |

同时修复的两个健壮性问题：
- `service.sh` 的 `sched_holidays` 区间校验先判断起止日期是否合法，避免 `2027-13-99~bad` 这类非法区间因 `&&` 短路被误收；星期掩码去前导零，避免 `031` 在算术中被当作八进制；
- `read_uptime` 读取 `PHONESAVER_UPTIME_FILE` 时与 `/proc/uptime` 一致只取第一列秒数（兼容两列测试文件）。

## 2. 自动化回归

| 测试集 | 结果 | 本轮新增覆盖 |
|---|---|---|
| 服务端 shell 沙箱回归（dash） | **100 / 100 通过** | **T77** 工作日掩码跨午夜开始日（周一凌晨按周日跳过、周二凌晨按周一命中）；**T78** 周末掩码 96（周日凌晨命中、周二凌晨跳过）；**T79** 非法 `sched_days=999` 回退 127 并告警、`031` 规范为 31；**T80** 节假日区间/跨午夜开始日/收假恢复/每年 `06-09`/`bad` 与倒序区间 token 清洗告警；**T81** 关闭跳节假日不跳过、缺省内置 2027 国庆清单命中、普通日恢复；**T82** Charging 清零 `stats_charge`；**T83** 拔电首次进入 `0 1 1000` → 持续 `60 1 1060` → 退出收尾 `100 1 0` → 再次进入 `100 2 1200`；**T84** Not charging 同样清零；**T85** 旧配置迁移补写 5 个新键且幂等；**T86** 版本号保持 v2.8.6/29 |
| WebUI jsdom 回归 | **322 / 322 通过** | 第 11 节共 61 项：星期/节假日配置解析、清洗、回显、星期按钮与预设点击写回、无效节假日提示、跨午夜与节假日实时状态文案/徽标/高亮（含收假次日凌晨按开始日、2028-06-09 每年匹配、内置 2027 国庆）、本次充电后显示（累计/差值/充电中/已充满/空数据）、`@SCHG@` 脚本分段与重置命令同时清 `stats_charge`、应用选择器 dex 命令/中文应用名/包名双行/应用名与包名搜索/点击应用名加入名单/关闭/无 dex 回退 pm 包名列表、首屏旧特效与 `has-io`/`IntersectionObserver` 移除检查 |

## 3. 真机验证

### 3.1 `applabel.dex`（静默正式版）双机实测通过

在设备无线调试在线期间，将 `applabel.dex`（3556 B，MD5 `f50b7503ec2968b0114160cec67ccd2e`）推送到 `/data/local/tmp/applabel_silent.dex`，用 su 执行：

```
CLASSPATH=/data/local/tmp/applabel_silent.dex app_process /system/bin com.pb.AppLabelDump
```

| 设备 | 输出应用数 | `pm list packages -3` 数量 | 末尾标记 | 样例 |
|---|---|---|---|---|
| 一加 7 Pro（GM1911） | 46 | 46（一致） | `#COUNT 46` | `com.google.android.youtube → YouTube`、`io.github.duofuwang.clearall → ClearAllPin` |
| 一加 Ace 3 Pro（PJX110） | 125 | 125（一致） | `#COUNT 125` | `lexue.mryyyd → 每日英语阅读`、`com.jdd.judd.app → 剧多多` |

输出中文应用名正常，无诊断污染 stdout。

### 3.2 新包安装与双机真机运行验证：通过（2027-01-01 12:43–12:46）

两台手机无线调试恢复后，推送 `power-balance-magisk-v2.8.6.zip` 并执行 `magisk --install-module`，重启完成后核对：

| 核对项 | 一加 7 Pro（GM1911） | 一加 Ace 3 Pro（PJX110） |
|---|---|---|
| 版本 | `v2.8.6` / `versionCode 29` | `v2.8.6` / `versionCode 29` |
| 文件 MD5（service.sh / index.html / applabel.dex / config.example / customize.sh） | 全部与包内一致（`db551f92…` / `a7708aaf…` / `f50b7503…` / `bbf71c7a…` / `c408bf17…`） | 全部与包内一致（同左） |
| 原定时时段保留 | `22:00-08:30`、`12:30-19:55` | `23:30-06:40`、`12:30-14:30` |
| 新键补齐 | `sched_days=127`、`sched2_days=127`、`sched3_days=127`、`sched_skip_holidays=0`、`sched_holidays=<2027 清单>` | 同左；核对时 `sched2_days` 已为 `31`（工作日，`config` 写入时间 12:45:32，为 WebUI 保存） |
| 统计保留与迁移 | `stats` 2614323 秒 / 68 次；`stats_charge` 已生成（初始 `123 1 136`） | `stats` 2493108 秒 / 108 次；`stats_charge` 已生成（初始 `89 1 102`，随后增长到 `140 1 153`） |
| 服务启动日志 | 0 条 `config_warn` / ERROR；`conflict: none detected` | 0 条 `config_warn` / ERROR；`conflict: none detected` |
| 健康摘要 | `SCHED slot2 12:30-19:55 paused:screen-on` | `SCHED slot2 12:30-14:30 paused:screen-on` |
| 运行实测 | 12:45:32 息屏命中午间时段切换 `extreme`，12:45:59 亮屏恢复 `balanced` | 屏幕保持点亮，时段按 `paused:screen-on` 等待息屏 |
| 模块目录 `applabel.dex` | 46 项，与 `pm list packages -3` 46 一致，样例 `YouTube` / `ClearAllPin`，耗时约 2 秒 | 125 项，与 `pm list packages -3` 125 一致，样例 `每日英语阅读` / `剧多多`，耗时约 2 秒 |
| WebUI 文件标记 | `chargeStatsText`×2、`sched_holidays`×11、`wd-chip`×30、旧 `bgfx`×0 | 同左 |

结论：新包已在两台真机完成覆盖安装并重启生效，原有配置与定时时段保留，新功能与统计文件实际运行正常，启动日志无报错。

## 4. 包内关键文件校验

| 文件 | 大小 | MD5 | SHA-256 |
|---|---|---|---|
| `service.sh` | 106982 B | `db551f92539740277f176bded4181109` | `fdf48764058442b0b73392decb90f67c6801364a3464755c9543183ff0cc7d32` |
| `webroot/index.html` | 152830 B | `a7708aafcd6614bc855a1fb148beedcd` | `0362853a941b4f67cd4f4ad6ac7101294c83bb894ba073933ed2d9615e81036b` |
| `applabel.dex` | 3556 B | `f50b7503ec2968b0114160cec67ccd2e` | `ee1fafffbc1c07d8265a3979478c8b5a89a78718e847692ed42332a30550468a` |
| `customize.sh` | 16817 B | `c408bf17be5f4c20478fb2a281460935` | `70797747474b31ed5fec9f2727c16c1073c89bdc737402215b664e538e6c943d` |
| `config.example` | 8289 B | `bbf71c7a6227251d23e38983307e0ffb` | `51e0d895c1a1e88a71e74fb04e8afb7c9b2ad7e61435c32d74340eae516bb3eb` |
| `module.prop` | 674 B | `7d13df41a688e0b7e137352848554082` | `78ebd387931e7c77f3101cfa38f0bc7d87ca72969ad0563e4c14e44035fdfacc` |

- `power-balance-magisk-v2.8.6.zip`（119859 字节，21 个条目，含 `applabel.dex`）
  SHA-256：`6e80c7132131c0c9bf18fade2c05caab418f0ea623c430442c227d5b6c4dc269`
- `power-balance-src-v2.8.6.tar.gz`（163195 字节）
  SHA-256：`c6599e668957100336fe8b4ee5e2cd14026c3a112af7dfe330d16b38edd44fa4`
