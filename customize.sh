#!/system/bin/sh
# customize.sh — 安装/升级时执行
# 模块作者：酷安：一颗初心

ui_print() { echo "$1"; }

# 版本号直接从 module.prop 读取，避免刷入页与模块本体版本不一致。
APP_VER=$(sed -n 's/^version=//p' "$MODPATH/module.prop" 2>/dev/null | head -n 1)
APP_CODE=$(sed -n 's/^versionCode=//p' "$MODPATH/module.prop" 2>/dev/null | head -n 1)
[ -n "$APP_VER" ] || APP_VER="v2.8.6"
[ -n "$APP_CODE" ] || APP_CODE="29"

# 安装时音量键快捷入口：音量下 → 酷安作者主页，音量上 → QQ 群。
# 不支持的环境只打印地址/群号，不阻塞安装。
AUTHOR_URL=${PS_AUTHOR_URL:-https://www.coolapk.com/u/1361950}
AUTHOR_SCHEME=${PS_AUTHOR_SCHEME:-coolapk://www.coolapk.com/u/1361950}
COOLAPK_PKG=${PS_COOLAPK_PKG:-com.coolapk.market}
QQ_GROUP=${PS_QQ_GROUP:-517697821}
QQ_PKG=${PS_QQ_PKG:-com.tencent.mobileqq}
QQ_SCHEME=${PS_QQ_SCHEME:-mqqapi://card/show_pslcard?src_type=internal&version=1&uin=${QQ_GROUP}&card_type=group&source=qrcode}
AM_BIN=${PS_AM:-/system/bin/am}
PM_BIN=${PS_PM:-/system/bin/pm}
GETEVENT_BIN=${PS_GETEVENT:-/system/bin/getevent}
KEY_WAIT=${PS_KEY_WAIT:-8}
# 冲突模块扫描范围（测试时可改到沙箱目录）
CS_ROOT=${PS_MODULES_ROOT:-/data/adb/modules}
CS_UPD=${PS_MODULES_UPDATE_ROOT:-/data/adb/modules_update}

ui_print " "
ui_print "  续航天平 PowerBalance"
ui_print "  ${APP_VER} · 酷安@一颗初心"
ui_print "  --------------------------------"
if command -v getprop >/dev/null 2>&1; then
  MODEL=$(getprop ro.product.model 2>/dev/null)
  ANDROID=$(getprop ro.build.version.release 2>/dev/null)
  ABI=$(getprop ro.product.cpu.abi 2>/dev/null)
  KERNEL=$(uname -r 2>/dev/null)
  ui_print "  设备：${MODEL:-未知}"
  ui_print "  Android ${ANDROID:-未知} · ${ABI:-未知}"
  ui_print "  内核：${KERNEL:-未知}"
  ui_print "  --------------------------------"
fi
ui_print "  CPU / GPU 双天平 · 续航自动优化"
ui_print "  低电量或息屏时降频，结束按原值还原"
ui_print " "
ui_print "  本次更新 · 对比 v2.8.5"
ui_print " "
ui_print "  优化"
ui_print "  · 节点写入报错时先读回确认，再退避 1 秒重试一次；值已落盘就直接算成功，"
ui_print "    不再因 ROM 并发写瞬时失败而整轮回滚（7 Pro 偶发约 1 分钟无省电）"
ui_print "  · ROM 夹住频率的提示按轮去重，相同夹值不再每轮重复写日志"
ui_print " "
ui_print "  WebUI"
ui_print "  · 定时任务：每个时段可按星期几运行（支持工作日 / 周末 / 每天预设，跨午夜按开始日判断）"
ui_print "  · 定时任务：新增「跳过节假日」开关与节假日列表（内置 2027 年法定节假日，支持"
ui_print "    YYYY-MM-DD、MM-DD 每年生效、YYYY-MM-DD~YYYY-MM-DD 区间）"
ui_print "  · 省电统计：新增「本次充电后」累计省电时长与进入次数，充电或接电源自动清零"
ui_print "  · 前台排除名单：直接显示应用名（内置 applabel.dex 读取），搜索同时匹配应用名与包名"
ui_print "  · 首屏优化：移除动态光斑、模糊光晕、滚动渐显与透明入场等待重特效，打开 WebUI"
ui_print "    不再先黑屏卡顿再出画面，保留暗色科技风与开关/弹窗/波纹等交互动画"
ui_print "  · 定时卡片：当前命中的时段高亮，并显示「生效中 / 等待息屏 / 即将生效 / 今日跳过」"
ui_print "  · 运行日志：新增 全部 / 异常 / 漂移修复 / 定时 / 档位 筛选，尾部 200 行"
ui_print "  · 省电累计：超过 24 小时改用「天」显示；新增「重置省电统计」按钮（两次确认）"
ui_print "  · 高级设置：新增「日志保留行数」（10–5000，默认 500）"
ui_print " "
ui_print "  修复"
ui_print "  · 修复 WebUI 定时状态读不到服务端息屏摘要，导致「即将生效/生效中」判断不准"
ui_print " "
ui_print "  默认配置"
ui_print "  · 与 v2.8.5 一致：沿用一加 7 Pro 在用设置；定时各时段默认关闭，按需开启"
ui_print " "
ui_print "  保留"
ui_print "  · 冲突模块检测：音量上键一键标记删除高风险模块；默认配置可选"
ui_print "  · 安装向导：音量下键打开酷安主页，音量上键跳转 QQ 群 ${QQ_GROUP}"
ui_print "  · Uperf 等外部调度器识别、KGSL 双节点同写同锁、GPU 快速护栏、按原值还原"
ui_print " "
ui_print "  自检：模块 100 项 / UI 322 项通过"
ui_print "  --------------------------------"
ui_print "  作者主页：coolapk.com/u/1361950"
ui_print "  反馈群：QQ ${QQ_GROUP}"

# 读取一次音量键，结果写入 KEY（up / down / 空）。
# 每道题单独起一次 getevent；读到按键后等它松开再返回，
# 避免长按产生的连发事件被下一题误读。没有 getevent 时直接返回空。
wait_key() {
  KEY=''
  if [ ! -x "$GETEVENT_BIN" ]; then
    return 0
  fi
  KF="$MODPATH/.keycheck"
  : > "$KF" 2>/dev/null
  "$GETEVENT_BIN" -ql > "$KF" 2>/dev/null &
  GEPID=$!
  i=0
  while [ "$i" -lt "$KEY_WAIT" ]; do
    sleep 1
    if grep -q 'KEY_VOLUMEDOWN' "$KF" 2>/dev/null; then
      KEY=down
      break
    fi
    if grep -q 'KEY_VOLUMEUP' "$KF" 2>/dev/null; then
      KEY=up
      break
    fi
    i=$((i+1))
  done
  kill "$GEPID" 2>/dev/null
  wait "$GEPID" 2>/dev/null
  rm -f "$KF"
  if [ -n "$KEY" ]; then
    sleep 1
  fi
  return 0
}

# ---------- 冲突模块检测（规则在 conflict_scan.sh，与 service / WebUI 共用） ----------
# 只读 module.prop 与标记文件；删除 = 写 remove 标记，管理器重启后移除。
# 默认全部保留，只有明确按下音量上键才标记高风险模块。
if [ -r "$MODPATH/conflict_scan.sh" ]; then
  CS_OUT=$(PHONESAVER_MODULES_ROOT="$CS_ROOT" PHONESAVER_MODULES_UPDATE_ROOT="$CS_UPD" sh "$MODPATH/conflict_scan.sh" 2>/dev/null)
  cs_get() {
    printf '%s\n' "$CS_OUT" | sed -n "s/^$1 //p" | head -n 1
  }
  CS_HI=$(cs_get N_HIGH)
  CS_MD=$(cs_get N_MED)
  CS_OFF=$(cs_get N_OFF)
  case "$CS_HI" in ''|*[!0-9]*) CS_HI=0 ;; esac
  case "$CS_MD" in ''|*[!0-9]*) CS_MD=0 ;; esac
  case "$CS_OFF" in ''|*[!0-9]*) CS_OFF=0 ;; esac
  if [ "$CS_HI" -gt 0 ]; then
    ui_print "  冲突检测：发现 $CS_HI 个高风险模块（与 CPU/GPU 限频互相覆盖）"
    printf '%s\n' "$CS_OUT" | while IFS= read -r cs_l; do
      case "$cs_l" in
        'TEXT 高 '*) ui_print "    · ${cs_l#TEXT 高 }" ;;
      esac
    done
    if [ "$CS_MD" -gt 0 ]; then
      ui_print "  另有 $CS_MD 个需留意的模块（不改动，仅提示）："
      printf '%s\n' "$CS_OUT" | while IFS= read -r cs_l; do
        case "$cs_l" in
          'TEXT 中 '*) ui_print "    · ${cs_l#TEXT 中 }" ;;
        esac
      done
    fi
    if [ -x "$GETEVENT_BIN" ]; then
      ui_print "  ${KEY_WAIT} 秒内可选，不按 = 全部保留："
      ui_print "  · 音量上键 → 标记删除上述高风险模块（重启后由管理器移除）"
      ui_print "  · 音量下键 / 不按 → 全部保留"
      wait_key
    else
      KEY=''
      ui_print "  当前环境不支持按键选择，已全部保留"
    fi
    if [ "$KEY" = "up" ]; then
      CS_IDS=$(cs_get HIGH_IDS)
      cs_done=0
      for cs_id in $CS_IDS; do
        if PHONESAVER_MODULES_ROOT="$CS_ROOT" PHONESAVER_MODULES_UPDATE_ROOT="$CS_UPD" sh "$MODPATH/conflict_scan.sh" --remove "$cs_id" 2>/dev/null | grep -q '^OK '; then
          cs_done=$((cs_done + 1))
          ui_print "  · 已标记删除：$cs_id"
        else
          ui_print "  · 标记失败：$cs_id"
        fi
      done
      ui_print "  · 共标记 $cs_done 个，重启后生效；需留意的模块未改动"
    else
      ui_print "  · 已保留全部模块（可稍后在 WebUI「冲突模块」中处理）"
    fi
  elif [ "$CS_MD" -gt 0 ] || [ "$CS_OFF" -gt 0 ]; then
    ui_print "  冲突检测：无高风险模块"
    if [ "$CS_MD" -gt 0 ]; then
      ui_print "  需留意的模块（不改动，仅提示）："
      printf '%s\n' "$CS_OUT" | while IFS= read -r cs_l; do
        case "$cs_l" in
          'TEXT 中 '*) ui_print "    · ${cs_l#TEXT 中 }" ;;
        esac
      done
    fi
  else
    ui_print "  冲突检测：未发现同时修改 CPU/GPU 频率的模块"
  fi
else
  ui_print "  冲突检测：扫描脚本缺失，已跳过"
fi
ui_print " "

# ---------- 配置来源 ----------
#   升级且已有配置：音量上键 = 改用默认配置（原配置备份为 config.bak），
#                   不按 / 音量下键 = 保留原配置并补齐新键
#   旧版 phone-saver 配置：同样可选，默认迁移
#   都没有：用 config.example 生成默认配置
SAME_CONF=${PS_SAME_CONF:-/data/adb/modules/power-balance/config}
SAME_STATS=${PS_SAME_STATS:-/data/adb/modules/power-balance/stats}
OLD_CONF=${PS_OLD_CONF:-/data/adb/modules/phone-saver/config}

migrate_keys() {
  # 升级迁移：给老配置补上新增的键（不覆盖用户已有值）
  CF="$MODPATH/config"
  if ! grep -q '^gov_switch=' "$CF" 2>/dev/null; then
    echo 'gov_switch=1' >> "$CF"
  fi
  if ! grep -q '^drift_repair=' "$CF" 2>/dev/null; then
    echo 'drift_repair=1' >> "$CF"
  fi
  if ! grep -q '^exclude=' "$CF" 2>/dev/null; then
    echo 'exclude=' >> "$CF"
  fi
  if ! grep -q '^thermal_boost=' "$CF" 2>/dev/null; then
    echo 'thermal_boost=1' >> "$CF"
  fi
  if ! grep -q '^batt_boost=' "$CF" 2>/dev/null; then
    echo 'batt_boost=1' >> "$CF"
  fi
  if ! grep -q '^gpu_save=' "$CF" 2>/dev/null; then
    echo 'gpu_save=1' >> "$CF"
  fi
  if ! grep -q '^sched_enable=' "$CF" 2>/dev/null; then
    {
      echo ''
      echo '# 定时档位时段 1（夜间）：时间段内息屏时省电并改用指定档位，支持跨午夜。'
      echo 'sched_enable=0'
      echo 'sched_start=23:00'
      echo 'sched_end=07:00'
      echo 'sched_level=extreme'
    } >> "$CF"
  fi
  if ! grep -q '^sched_off_only=' "$CF" 2>/dev/null; then
    echo 'sched_off_only=1' >> "$CF"
  fi
  if ! grep -q '^sched2_enable=' "$CF" 2>/dev/null; then
    {
      echo ''
      echo '# 定时档位时段 2（午间）：默认模板 12:30-14:00，默认关闭。'
      echo 'sched2_enable=0'
      echo 'sched2_start=12:30'
      echo 'sched2_end=14:00'
      echo 'sched2_level=extreme'
    } >> "$CF"
  fi
  if ! grep -q '^sched3_enable=' "$CF" 2>/dev/null; then
    {
      echo ''
      echo '# 定时档位时段 3（自定义）：默认模板 18:00-19:00，默认关闭。'
      echo 'sched3_enable=0'
      echo 'sched3_start=18:00'
      echo 'sched3_end=19:00'
      echo 'sched3_level=balanced'
    } >> "$CF"
  fi
  if ! grep -q '^sched_days=' "$CF" 2>/dev/null; then
    echo 'sched_days=127' >> "$CF"
  fi
  if ! grep -q '^sched2_days=' "$CF" 2>/dev/null; then
    echo 'sched2_days=127' >> "$CF"
  fi
  if ! grep -q '^sched3_days=' "$CF" 2>/dev/null; then
    echo 'sched3_days=127' >> "$CF"
  fi
  if ! grep -q '^sched_skip_holidays=' "$CF" 2>/dev/null; then
    echo 'sched_skip_holidays=0' >> "$CF"
  fi
  if ! grep -q '^sched_holidays=' "$CF" 2>/dev/null; then
    echo 'sched_holidays=2027-01-01~2027-01-03,2027-02-05~2027-02-13,2027-04-03~2027-04-05,2027-05-01~2027-05-05,2027-06-09,2027-09-15,2027-10-01~2027-10-07' >> "$CF"
  fi
}

USE_DEFAULT=0
if [ -f "$SAME_CONF" ] || [ -f "$OLD_CONF" ]; then
  if [ -x "$GETEVENT_BIN" ]; then
    ui_print "  检测到已有配置。${KEY_WAIT} 秒内可选，不按 = 保留原配置："
    ui_print "  · 音量上键 → 改用默认配置（原配置备份为 config.bak）"
    ui_print "  · 音量下键 / 不按 → 保留原配置并补齐新键"
    wait_key
    if [ "$KEY" = "up" ]; then
      USE_DEFAULT=1
    fi
  else
    ui_print "  检测到已有配置：保留原配置并补齐新键"
  fi
fi

if [ "$USE_DEFAULT" = "1" ] && [ -f "$MODPATH/config.example" ]; then
  if [ -f "$SAME_CONF" ]; then
    cp -f "$SAME_CONF" "$MODPATH/config.bak"
  elif [ -f "$OLD_CONF" ]; then
    cp -f "$OLD_CONF" "$MODPATH/config.bak"
  fi
  cp -f "$MODPATH/config.example" "$MODPATH/config"
  ui_print "  · 配置：已改用默认配置（原配置备份为 config.bak）"
elif [ -f "$SAME_CONF" ]; then
  cp -f "$SAME_CONF" "$MODPATH/config"
  ui_print "  · 配置：保留原配置 + 补齐新键"
  migrate_keys
elif [ -f "$OLD_CONF" ]; then
  cp -f "$OLD_CONF" "$MODPATH/config"
  ui_print "  · 配置：迁移 phone-saver + 补齐新键"
  ui_print "  · 注意：请手动卸载旧模块，避免双重调度"
  migrate_keys
elif [ -f "$MODPATH/config.example" ]; then
  cp -f "$MODPATH/config.example" "$MODPATH/config"
  ui_print "  · 配置：生成默认配置"
else
  ui_print "  · 配置：未找到模板，跳过生成"
fi

# 保留累计统计（只迁移数字字段，重启后清空活动 uptime 基准，避免跨重启误计时）。
if [ -r "$SAME_STATS" ]; then
  read stat_seconds stat_entries stat_last < "$SAME_STATS"
  case "$stat_seconds" in ''|*[!0-9]*) stat_seconds=0 ;; esac
  case "$stat_entries" in ''|*[!0-9]*) stat_entries=0 ;; esac
  echo "$stat_seconds $stat_entries 0" > "$MODPATH/stats"
  ui_print "  · 统计：迁移 ${stat_seconds} 秒 / ${stat_entries} 次（基准清零）"
else
  ui_print "  · 统计：无历史记录，从零开始"
fi

# ---------- 安装时读取音量键：音量下 = 酷安主页，音量上 = QQ 群 ----------
# 只在系统已启动、am/getevent 都可用时尝试，失败一律不打断安装。
open_author() {
  # 和 WebUI 同一套顺序：已装酷安先走 coolapk://；不接收再按包名拉起；
  # 仍失败才回退系统浏览器。不能保证每个酷安版本都接收深链，但不会卡住。
  if command -v "$PM_BIN" >/dev/null 2>&1 && "$PM_BIN" path "$COOLAPK_PKG" >/dev/null 2>&1; then
    "$AM_BIN" start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d "$AUTHOR_SCHEME" -p "$COOLAPK_PKG" -f 0x10000000 >/dev/null 2>&1 && return 0
    "$AM_BIN" start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d "$AUTHOR_URL" -p "$COOLAPK_PKG" -f 0x10000000 >/dev/null 2>&1 && return 0
  fi
  "$AM_BIN" start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d "$AUTHOR_URL" -f 0x10000000 >/dev/null 2>&1
}

open_qq_group() {
  # mqqapi 群名片：已装 QQ 时直接落到群资料页，可申请加群。
  # QQ 不接这个链接时退回拉起 QQ 主界面，群号已打印在刷入页可手动搜索。
  if command -v "$PM_BIN" >/dev/null 2>&1 && "$PM_BIN" path "$QQ_PKG" >/dev/null 2>&1; then
    "$AM_BIN" start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d "$QQ_SCHEME" -p "$QQ_PKG" -f 0x10000000 >/dev/null 2>&1 && return 0
    "$AM_BIN" start -a android.intent.action.VIEW -d "$QQ_SCHEME" -p "$QQ_PKG" -f 0x10000000 >/dev/null 2>&1 && return 0
    "$AM_BIN" start -n "${QQ_PKG}/.activity.SplashActivity" -f 0x10000000 >/dev/null 2>&1 && return 0
  fi
  return 1
}

if [ -x "$AM_BIN" ] && [ -x "$GETEVENT_BIN" ]; then
  ui_print "  快捷入口 · ${KEY_WAIT} 秒内可选，不按直接继续："
  ui_print "  · 音量下键 → 打开酷安作者主页"
  ui_print "  · 音量上键 → 加入 QQ 群 ${QQ_GROUP}"
  wait_key
  case "$KEY" in
    down)
      ui_print "  已按音量下键，正在打开酷安主页…"
      if open_author; then
        ui_print "  已尝试打开；安装继续"
      else
        ui_print "  打开失败，请手动访问 coolapk.com/u/1361950"
      fi
      ;;
    up)
      ui_print "  已按音量上键，正在跳转 QQ 群 ${QQ_GROUP}…"
      if open_qq_group; then
        ui_print "  已尝试打开 QQ；安装继续"
      else
        ui_print "  未检测到 QQ，请手动搜索群号 ${QQ_GROUP}"
      fi
      ;;
    *)
      ui_print "  未按键，继续安装"
      ;;
  esac
else
  ui_print "  当前环境不支持打开应用，继续安装"
fi

ui_print "  提示：游戏 / 相机 / 导航等重负载会变慢"
ui_print "  执行操作按钮 = 总开关（开 / 关）"
ui_print "  配置文件：模块目录/config"
ui_print " "

# 权限（Magisk 环境里这些函数存在；离线测试环境没有就跳过）
if type set_perm_recursive >/dev/null 2>&1; then
  set_perm_recursive "$MODPATH" 0 0 0755 0644
  set_perm "$MODPATH/service.sh" 0 0 0755
  set_perm "$MODPATH/action.sh" 0 0 0755
  set_perm "$MODPATH/uninstall.sh" 0 0 0755
  set_perm "$MODPATH/customize.sh" 0 0 0755
  set_perm "$MODPATH/conflict_scan.sh" 0 0 0755
  ui_print "  · 权限：脚本 0755 / 文件 0644"
else
  ui_print "  · 权限：跳过（非 Magisk 安装环境）"
fi

ui_print " "
ui_print "  --------------------------------"
ui_print "  安装完成 · ${APP_VER} · 重启后生效"
ui_print "  版本：${APP_VER} / versionCode ${APP_CODE}"
ui_print "  日志：模块目录/service.log"
ui_print " "
exit 0
