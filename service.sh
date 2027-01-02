#!/system/bin/sh
# service.sh — 续航天平 PowerBalance 主调度（自包含版，无外部依赖）
# 模块作者：酷安：一颗初心
#
# 行为：按配置轮询；满足省电条件（电量低 / 息屏(可选) / always）时
# 降频/换调度/（可选）下线部分大核，条件结束后按原值逐项还原。
# 安全：对 /sys 的写入全部经 write_node()（白名单强制）；cpu0 永不下线。
umask 022

MODDIR=${PHONESAVER_MODDIR:-${0%/*}}

# ============ 公共函数（原 lib/common.sh） ============

SYS_ROOT=${PHONESAVER_SYS_ROOT:-/sys}

# v2.8.0：运行健康摘要与节点护栏。health 是给 WebUI 读的易失状态，
# 不参与还原；state 仍只保存还原所需的原始目标。
HEALTH="$MODDIR/health"
CFG_STAMP="$MODDIR/.cfg_seen"
GUARD_DIR="$MODDIR/guard"
APPLY_LIMITS=""
GUARD_HEALTH=""
GOV_HEALTH=""
# v2.8.1：ROM 压得比目标更低时不再刷进/出日志，只累计到 health 摘要。
STRICT_HITS=0
STRICT_DETAIL=""
LIM_DETAIL=""
# v2.8.1：检测到第三方 CPU 调度器（如 Uperf）时跳过 CPU 限频，只保留 GPU。
EXT_CPU=""
# v2.8.5 修订：外部调度器扫描结果缓存（见 detect_external_cpu）
EXT_SCAN_TS=""
EXT_SCAN_VAL=""

# ---------- 日志 ----------
log() {
  echo "$(date '+%F %T') $*" >> "$MODDIR/service.log" 2>/dev/null
}

# 决策日志去重：同一原因连续出现只记一次（状态变化时才再记）
LOG_LAST_REASON=""
log_reason() {
  r="$1"
  if [ "$r" != "$LOG_LAST_REASON" ]; then
    log "$r"
    LOG_LAST_REASON="$r"
  fi
}

# 自适应轮询日志：独立去重通道，只记间隔变化
LOG_LAST_ADAPT=""
log_adaptive() {
  if [ "$1" != "$LOG_LAST_ADAPT" ]; then
    log "$1"
    LOG_LAST_ADAPT="$1"
  fi
}

# 漂移日志：v2.8.0 从“内容不同就写”升级为“按条件签名聚合”。
# 7 Pro 的 policy0 blocked/repaired 会交替出现，Ace 的 GPU 每个轮询周期
# 都会 903MHz -> 629MHz；只比较完整字符串仍会每分钟刷屏。
# 现在同一组受限条件首次记录完整详情，之后默认 30 分钟才补一条
# sustained 摘要；条件消失时写一条 cleared。完整计数在 health 里给 WebUI。
LOG_LAST_DRIFT_KEY=""
# v2.8.6：上一轮 clamp 日志签名（与本轮 CLAMP_MSG 比对去重）
LOG_LAST_CLAMP="__init__"
LOG_LAST_DRIFT_TIME=0
DRIFT_LOG_INTERVAL=1800
DRIFT_HITS=0
DRIFT_SUPPRESSED=0
DRIFT_DETAIL=""
log_drift() {
  ld_msg=$1
  ld_key=$2
  ld_now=$(date +%s)
  if [ -z "$ld_key" ]; then
    if [ -n "$LOG_LAST_DRIFT_KEY" ]; then
      log "drift: cleared (held $DRIFT_HITS events, key=$LOG_LAST_DRIFT_KEY)"
    fi
    LOG_LAST_DRIFT_KEY=""
    LOG_LAST_DRIFT_TIME=0
    DRIFT_HITS=0
    DRIFT_SUPPRESSED=0
    DRIFT_DETAIL=""
    return 0
  fi
  if [ "$ld_key" != "$LOG_LAST_DRIFT_KEY" ]; then
    log "drift:$ld_msg (ROM override?)"
    LOG_LAST_DRIFT_KEY=$ld_key
    LOG_LAST_DRIFT_TIME=$ld_now
    DRIFT_HITS=1
    DRIFT_SUPPRESSED=0
    DRIFT_DETAIL=$ld_msg
    return 0
  fi
  DRIFT_HITS=$((DRIFT_HITS + 1))
  DRIFT_DETAIL=$ld_msg
  if [ $((ld_now - LOG_LAST_DRIFT_TIME)) -ge "$DRIFT_LOG_INTERVAL" ]; then
    log "drift: sustained key=$ld_key hits=$DRIFT_HITS; latest:$ld_msg"
    LOG_LAST_DRIFT_TIME=$ld_now
    return 0
  fi
  DRIFT_SUPPRESSED=$((DRIFT_SUPPRESSED + 1))
  return 0
}

# 健康状态写入：只在状态签名变化时落盘，避免每个轮询周期都写文件。
# LIMITS 来自本轮 apply 的 desired/effective 差异；GUARD 来自节点护栏；
# GOV 记录 vendor governor 接管；KEY/HITS/SUPPRESSED 记录当前漂移聚合。
HEALTH_SIG=""
health_state() {
  hh_lim=0
  [ -n "$APPLY_LIMITS" ] && hh_lim=1
  case "$LOG_LAST_DRIFT_KEY" in
    *:limit*|*:min*) hh_lim=1 ;;
  esac
  hh_gov=0
  [ "$GOV_FALLBACK" = "1" ] && hh_gov=1
  hh_ext=0
  [ -n "$EXT_CPU" ] && hh_ext=1
  if [ -n "$GUARD_HEALTH" ]; then
    echo guarded
  elif [ "$hh_lim" = "1" ] && { [ "$hh_gov" = "1" ] || [ "$hh_ext" = "1" ]; }; then
    echo mixed
  elif [ "$hh_lim" = "1" ]; then
    echo limited
  elif [ "$hh_ext" = "1" ]; then
    echo external
  elif [ "$hh_gov" = "1" ]; then
    echo gov
  else
    echo stable
  fi
}
health_write() {
  [ -f "$STATE" ] || {
    rm -f "$HEALTH" 2>/dev/null
    HEALTH_SIG=""
    return 0
  }
  hw_state=$1
  hw_hit_bucket=$DRIFT_HITS
  hw_sup_bucket=$DRIFT_SUPPRESSED
  hw_sig="$hw_state|$LOG_LAST_DRIFT_KEY|$APPLY_LIMITS|$GUARD_HEALTH|$GOV_HEALTH|$hw_hit_bucket|$hw_sup_bucket|$STRICT_HITS|$STRICT_DETAIL|$EXT_CPU|${LIM_DETAIL:-}|${SCHED_SUMMARY:-idle}"
  [ "$hw_sig" = "$HEALTH_SIG" ] && return 0
  {
    printf 'STATE %s\n' "$hw_state"
    printf 'LEVEL %s\n' "$(saver_level)"
    printf 'KEY %s\n' "$LOG_LAST_DRIFT_KEY"
    printf 'DETAIL %s\n' "$DRIFT_DETAIL"
    printf 'HITS %s\n' "$DRIFT_HITS"
    printf 'SUPPRESSED %s\n' "$DRIFT_SUPPRESSED"
    printf 'GOV %s\n' "$GOV_HEALTH"
    printf 'LIMITS %s\n' "$APPLY_LIMITS"
    printf 'GUARD %s\n' "$GUARD_HEALTH"
    printf 'STRICT %s\n' "$STRICT_HITS"
    printf 'STRICT_DETAIL %s\n' "$STRICT_DETAIL"
    printf 'LIMIT_DETAIL %s\n' "${LIM_DETAIL:-}"
    printf 'EXTCPU %s\n' "$EXT_CPU"
    printf 'SCHED %s\n' "${SCHED_SUMMARY:-idle}"
    printf 'TS %s\n' "$(date '+%F %T')"
  } > "$HEALTH.tmp" 2>/dev/null && mv -f "$HEALTH.tmp" "$HEALTH" 2>/dev/null
  HEALTH_SIG=$hw_sig
  return 0
}

trim_log() {
  lines=${CFG_LOG_LINES:-500}
  case "$lines" in ''|*[!0-9]*) lines=500 ;; esac
  [ "$lines" -ge 10 ] 2>/dev/null || lines=10
  f="$MODDIR/service.log"
  [ -f "$f" ] || return 0
  n=$(wc -l < "$f" 2>/dev/null)
  case "$n" in ''|*[!0-9]*) return 0 ;; esac
  if [ "$n" -gt "$lines" ]; then
    tail -n "$lines" "$f" > "$f.trim" 2>/dev/null && mv -f "$f.trim" "$f"
  fi
  return 0
}

# ---------- v2.8.2 冲突模块巡检（v2.8.3：签名含爱玩机调度状态） ----------
# 规则在 conflict_scan.sh（与安装向导、WebUI 共用一份）。这里只在模块目录
# 清单、disable/remove 标记或爱玩机调度状态变化时重新扫描；平时每个轮询
# 周期只多一次 ls，不反复 fork 整套扫描。结果只写日志，处理入口在安装向导
# 与 WebUI「冲突模块」。
CONFLICT_SIG=x
CONFLICT_LAST=''
conflict_check() {
  [ -r "$MODDIR/conflict_scan.sh" ] || return 0
  cc_root=${PHONESAVER_MODULES_ROOT:-/data/adb/modules}
  [ -d "$cc_root" ] || return 0
  cc_upd=${PHONESAVER_MODULES_UPDATE_ROOT:-/data/adb/modules_update}
  cc_wsp=${PHONESAVER_WSP_DATA:-/data/data/com.byyoung.setting}
  cc_sig=$(ls "$cc_root" "$cc_root"/*/disable "$cc_root"/*/remove "$cc_upd" 2>/dev/null | tr '\n' ' ')
  # 爱玩机会在 App 内开关调度：把它的状态文件（含修改时间）并入签名，开关后下一轮自动重扫
  cc_app=$(ls -l "$cc_wsp/shared_prefs/com.byyoung.setting_preferences.xml" \
    "$cc_wsp/files/YcPattern/powercfg.sh" \
    "$cc_root/WorkSettingPro/service.d/preferredPowercfg.sh" 2>/dev/null | tr '\n' ' ')
  cc_sig="$cc_sig|$cc_app"
  [ "$cc_sig" = "$CONFLICT_SIG" ] && return 0
  CONFLICT_SIG=$cc_sig
  cc_out=$(sh "$MODDIR/conflict_scan.sh" 2>/dev/null)
  [ -n "$cc_out" ] || return 0
  cc_hi=$(printf '%s\n' "$cc_out" | sed -n 's/^N_HIGH //p' | head -n 1)
  cc_md=$(printf '%s\n' "$cc_out" | sed -n 's/^N_MED //p' | head -n 1)
  case "$cc_hi" in ''|*[!0-9]*) cc_hi=0 ;; esac
  case "$cc_md" in ''|*[!0-9]*) cc_md=0 ;; esac
  # v2.8.4：冲突结果只在变化时写日志。此前每次重扫（模块列表/App 状态
  # 变化都会触发）都重复打印同样内容，一加 7 Pro 一天几十条、Ace 3 Pro
  # 反复写 "none detected"，把 service.log 刷满了。
  cc_detail=$(printf '%s\n' "$cc_out" | sed -n 's/^LOGTXT //p' | tr '\n' '|')
  cc_sum="$cc_hi:$cc_md:$cc_detail"
  if [ "$cc_sum" = "$CONFLICT_LAST" ]; then
    return 0
  fi
  CONFLICT_LAST=$cc_sum
  if [ "$cc_hi" = "0" ] && [ "$cc_md" = "0" ]; then
    log "conflict: none detected"
    return 0
  fi
  log "conflict: detected high=$cc_hi medium=$cc_md (manage in installer or WebUI)"
  printf '%s\n' "$cc_out" | while IFS= read -r cc_l; do
    case "$cc_l" in
      'LOGTXT '*) log "conflict: ${cc_l#LOGTXT }" ;;
    esac
  done
  return 0
}

# ---------- 配置 ----------
reset_config() {
  CFG_ENABLED=1
  CFG_MODE=always
  CFG_LEVEL=balanced
  CFG_THRESHOLD=80
  CFG_CORE_OFF=0
  CFG_SCREEN_OFF_SAVE=1
  CFG_GOV_SWITCH=1
  CFG_DRIFT_REPAIR=1
  CFG_THERMAL=1
  CFG_BATT_BOOST=1
  CFG_GPU_SAVE=1
  CFG_GPU_DEVICES=""
  CFG_EXCLUDE=""
  UNKNOWN_KEYS=''
  CFG_WARNINGS=''
  CFG_POLL=55
  CFG_LOG_LINES=500
  CFG_SCHED=0
  CFG_SCHED_START="23:00"
  CFG_SCHED_END="07:00"
  CFG_SCHED_LEVEL=extreme
  CFG_SCHED_OFF_ONLY=1
  CFG_SCHED2=0
  CFG_SCHED2_START="12:30"
  CFG_SCHED2_END="14:00"
  CFG_SCHED2_LEVEL=extreme
  CFG_SCHED3=0
  CFG_SCHED3_START="18:00"
  CFG_SCHED3_END="19:00"
  CFG_SCHED3_LEVEL=balanced
  CFG_SCHED_DAYS=127
  CFG_SCHED2_DAYS=127
  CFG_SCHED3_DAYS=127
  CFG_SCHED_SKIP_HOLIDAYS=0
  CFG_SCHED_HOLIDAYS="2027-01-01~2027-01-03,2027-02-05~2027-02-13,2027-04-03~2027-04-05,2027-05-01~2027-05-05,2027-06-09,2027-09-15,2027-10-01~2027-10-07"
}

config_warn() {
  CFG_WARNINGS="$CFG_WARNINGS $1"
}

# 运行中配置诊断：只有“未知键 / 非法值”集合变化时才写日志，避免每轮刷屏。
# v2.7.9 修复：以前只在启动时打印一次，运行中改坏配置会静默回退。
CFG_DIAG_LAST=''
log_config_diag() {
  cd_diag=""
  [ -n "$UNKNOWN_KEYS" ] && cd_diag="unknown:$UNKNOWN_KEYS"
  [ -n "$CFG_WARNINGS" ] && cd_diag="$cd_diag invalid:$CFG_WARNINGS"
  if [ "$cd_diag" = "$CFG_DIAG_LAST" ]; then
    return 0
  fi
  if [ -n "$UNKNOWN_KEYS" ]; then
    log "config: ignored unknown key(s):$UNKNOWN_KEYS"
  fi
  if [ -n "$CFG_WARNINGS" ]; then
    log "config: invalid value(s) fell back to safe defaults:$CFG_WARNINGS"
  fi
  CFG_DIAG_LAST=$cd_diag
  return 0
}

load_config() {
  reset_config
  [ -r "$MODDIR/config" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%%#*}
    case "$line" in
      *=*) ;;
      *) continue ;;
    esac
    key=${line%%=*}
    val=${line#*=}
    key=$(printf '%s' "$key" | tr -d ' \t\r')
    # 值只去首尾空白：保留 exclude 内部空格分隔，同时避免 "level=light " 这类
    # 尾随空格把整键变成非法值、静默回退默认档
    val=$(printf '%s' "$val" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    [ -n "$key" ] || continue
    case "$key" in
      enabled)
        case "$val" in
          0|1) CFG_ENABLED=$val ;;
          *) config_warn "enabled='$val' (want 0/1), using $CFG_ENABLED" ;;
        esac ;;
      mode)
        case "$val" in
          battery|always|off) CFG_MODE=$val ;;
          *) config_warn "mode='$val' (want battery/always/off), using $CFG_MODE" ;;
        esac ;;
      level)
        case "$val" in
          light|balanced|extreme) CFG_LEVEL=$val ;;
          *) config_warn "level='$val' (want light/balanced/extreme), using $CFG_LEVEL" ;;
        esac ;;
      threshold)
        case "$val" in
          ''|*[!0-9]*) config_warn "threshold='$val' (want 5-80), using $CFG_THRESHOLD" ;;
          *) if [ "$val" -ge 5 ] 2>/dev/null && [ "$val" -le 80 ] 2>/dev/null; then
               CFG_THRESHOLD=$val
             else
               config_warn "threshold='$val' (want 5-80), using $CFG_THRESHOLD"
             fi ;;
        esac ;;
      core_off)
        case "$val" in 0|1) CFG_CORE_OFF=$val ;; esac ;;
      screen_off_save)
        case "$val" in 0|1) CFG_SCREEN_OFF_SAVE=$val ;; esac ;;
      gov_switch)
        case "$val" in 0|1) CFG_GOV_SWITCH=$val ;; esac ;;
      drift_repair)
        # 1=系统把 max_freq 改回更高时自动补写（只补高不补低）；0=只记录。
        case "$val" in 0|1) CFG_DRIFT_REPAIR=$val ;; esac ;;
      thermal_boost)
        case "$val" in 0|1) CFG_THERMAL=$val ;; esac ;;
      batt_boost)
        case "$val" in 0|1) CFG_BATT_BOOST=$val ;; esac ;;
      gpu_save)
        case "$val" in 0|1) CFG_GPU_SAVE=$val ;; esac ;;
      gpu_devices)
        # 手动指定 GPU devfreq 设备（逗号分隔，支持通配符）。
        # 去掉空格；只保留白名单字符（字母数字 _ . - ? * 逗号），其余整键丢弃。
        val=$(printf '%s' "$val" | tr -d ' ')
        case "$val" in
          '') ;;
          *[!A-Za-z0-9_.,?*-]*) config_warn "gpu_devices has invalid chars, ignored" ;;
          *) CFG_GPU_DEVICES=$val ;;
        esac
        ;;
      exclude)
        # 空格分隔的包名列表；只保留 [A-Za-z0-9_.]+，逐个校验
        CFG_EXCLUDE=""
        for p in $val; do
          case "$p" in
            *[!A-Za-z0-9_.]*|'') continue ;;
          esac
          if [ -z "$CFG_EXCLUDE" ]; then
            CFG_EXCLUDE=$p
          else
            CFG_EXCLUDE="$CFG_EXCLUDE $p"
          fi
        done
        ;;
      sched_enable)
        case "$val" in 0|1) CFG_SCHED=$val ;; esac ;;
      sched2_enable)
        case "$val" in 0|1) CFG_SCHED2=$val ;; esac ;;
      sched3_enable)
        case "$val" in 0|1) CFG_SCHED3=$val ;; esac ;;
      sched_off_only)
        case "$val" in 0|1) CFG_SCHED_OFF_ONLY=$val ;; esac ;;
      sched_start|sched_end|sched2_start|sched2_end|sched3_start|sched3_end)
        # HH:MM（00:00-23:59），非法值保留默认并记录诊断
        case "$val" in
          [0-9]:[0-5][0-9]|[0-1][0-9]:[0-5][0-9]|2[0-3]:[0-5][0-9]) ;;
          *) config_warn "$key='$val' (want HH:MM)"; continue ;;
        esac
        case "$key" in
          sched_start)  CFG_SCHED_START=$val ;;
          sched_end)    CFG_SCHED_END=$val ;;
          sched2_start) CFG_SCHED2_START=$val ;;
          sched2_end)   CFG_SCHED2_END=$val ;;
          sched3_start) CFG_SCHED3_START=$val ;;
          sched3_end)   CFG_SCHED3_END=$val ;;
        esac ;;
      sched_level)
        case "$val" in
          light|balanced|extreme) CFG_SCHED_LEVEL=$val ;;
          *) config_warn "sched_level='$val' (want light/balanced/extreme), using $CFG_SCHED_LEVEL" ;;
        esac ;;
      sched2_level)
        case "$val" in
          light|balanced|extreme) CFG_SCHED2_LEVEL=$val ;;
          *) config_warn "sched2_level='$val' (want light/balanced/extreme), using $CFG_SCHED2_LEVEL" ;;
        esac ;;
      sched3_level)
        case "$val" in
          light|balanced|extreme) CFG_SCHED3_LEVEL=$val ;;
          *) config_warn "sched3_level='$val' (want light/balanced/extreme), using $CFG_SCHED3_LEVEL" ;;
        esac ;;
      sched_days|sched2_days|sched3_days)
        # 星期掩码：bit0=周一 ... bit6=周日，127=每天；0=该时段不运行。
        case "$val" in
          ''|*[!0-9]*) config_warn "$key='$val' (want 0-127), using 127" ;;
          *) if [ "$val" -ge 0 ] 2>/dev/null && [ "$val" -le 127 ] 2>/dev/null; then
               # 去掉前导 0，避免算术里被当成八进制（如 031 -> 25）
               sd_norm=$(printf '%s' "$val" | sed 's/^0*//'); [ -n "$sd_norm" ] || sd_norm=0
               case "$key" in
                 sched_days) CFG_SCHED_DAYS=$sd_norm ;;
                 sched2_days) CFG_SCHED2_DAYS=$sd_norm ;;
                 sched3_days) CFG_SCHED3_DAYS=$sd_norm ;;
               esac
             else
               config_warn "$key='$val' (want 0-127), using 127"
             fi ;;
        esac ;;
      sched_skip_holidays)
        case "$val" in 0|1) CFG_SCHED_SKIP_HOLIDAYS=$val ;;
          *) config_warn "sched_skip_holidays='$val' (want 0/1), using 0" ;;
        esac ;;
      sched_holidays)
        # 逗号分隔的节假日：YYYY-MM-DD、MM-DD（每年生效）或 YYYY-MM-DD~YYYY-MM-DD 区间。
        hv_clean=""
        hv_count=0
        for ht in $(printf '%s' "$val" | tr ',' ' '); do
          hv_ok=1
          case "$ht" in
            *~*)
              ha=${ht%%~*}; hb=${ht#*~}
              case "$ht" in *~*~*) hv_ok=0 ;; esac
              # 不允许 MM-DD 跨年区间，只接受完整日期区间；起点不得晚于终点
              if sched_valid_date "$ha" && sched_valid_date "$hb"; then
                [ "$ha" \> "$hb" ] && hv_ok=0
              else
                hv_ok=0
              fi
              ;;
            *)
              sched_valid_date "$ht" || sched_valid_mmdd "$ht" || hv_ok=0
              ;;
          esac
          if [ "$hv_ok" = "1" ]; then
            hv_count=$((hv_count + 1))
            if [ "$hv_count" -le 100 ]; then
              if [ -z "$hv_clean" ]; then hv_clean=$ht; else hv_clean="$hv_clean,$ht"; fi
            fi
          else
            config_warn "sched_holidays token '$ht' ignored"
          fi
        done
        CFG_SCHED_HOLIDAYS=$hv_clean
        ;;
      poll)
        case "$val" in
          ''|*[!0-9]*) config_warn "poll='$val' (want 5-3600), using $CFG_POLL" ;;
          *) if [ "$val" -ge 5 ] 2>/dev/null && [ "$val" -le 3600 ] 2>/dev/null; then
               CFG_POLL=$val
             else
               config_warn "poll='$val' (want 5-3600), using $CFG_POLL"
             fi ;;
        esac ;;
      log_lines)
        case "$val" in
          ''|*[!0-9]*) config_warn "log_lines='$val' (want 10-5000), using $CFG_LOG_LINES" ;;
          *) if [ "$val" -ge 10 ] 2>/dev/null && [ "$val" -le 5000 ] 2>/dev/null; then
               CFG_LOG_LINES=$val
             else
               config_warn "log_lines='$val' (want 10-5000), using $CFG_LOG_LINES"
             fi ;;
        esac ;;
      *)
        UNKNOWN_KEYS="$UNKNOWN_KEYS $key" ;;
    esac
  done < "$MODDIR/config"
  return 0
}

# ---------- sysfs 读写 ----------
node_get() {
  cat "$1" 2>/dev/null
}

# 白名单（SPEC 第 4 节）。cpu0/online 显式拒绝：cpu0 永不写入。
# GPU（devfreq 标准接口）也纳入白名单。机型无关：devfreq 设备目录名各家不一
# （kgsl/mali/g3d/gpufreq/sgx...），所以白名单放开到"任意 devfreq 设备的
# max/min_freq"；实际写哪些设备由 gpu_dev_list 发现逻辑决定，白名单只是最后一道防线。
whitelisted() {
  case "$1" in
    "$SYS_ROOT"/devices/system/cpu/cpu0/online)
      return 1 ;;
    "$SYS_ROOT"/devices/system/cpu/cpufreq/policy[0-9]*/scaling_max_freq|\
    "$SYS_ROOT"/devices/system/cpu/cpufreq/policy[0-9]*/scaling_min_freq|\
    "$SYS_ROOT"/devices/system/cpu/cpufreq/policy[0-9]*/scaling_governor|\
    "$SYS_ROOT"/devices/system/cpu/cpufreq/policy[0-9]*/walt/hispeed_freq|\
    "$SYS_ROOT"/devices/system/cpu/cpu[0-9]*/online)
      return 0 ;;
    "$SYS_ROOT"/class/devfreq/*/max_freq|\
    "$SYS_ROOT"/class/devfreq/*/min_freq|\
    "$SYS_ROOT"/class/devfreq/*/device/kgsl/*/max_gpuclk|\
    "$SYS_ROOT"/class/kgsl/*/max_gpuclk)
      return 0 ;;
  esac
  return 1
}

# 唯一合法的 sysfs 写入口：先校验白名单，再跳过“值已相同”的无效写入，
# 失败重试一次。跳过相同值可减少无意义唤醒和日志噪声，还原路径同样受益。
write_node() {
  wp=$1
  wv=$2
  if ! whitelisted "$wp"; then
    log "reject write, not whitelisted: $wp"
    return 1
  fi
  wcur=$(node_get "$wp" 2>/dev/null | tr -d ' \t\r')
  wv_cmp=$(printf '%s' "$wv" | tr -d ' \t\r')
  if [ -n "$wcur" ] && [ "$wcur" = "$wv_cmp" ]; then
    return 0
  fi
  if printf '%s\n' "$wv" > "$wp" 2>/dev/null; then
    return 0
  fi
  # v2.8.6：写调用报错时先读回确认——ROM/内核并发写会返回错误但值已落盘。
  wnow=$(node_get "$wp" 2>/dev/null | tr -d ' \t\r')
  if [ -n "$wnow" ] && [ "$wnow" = "$wv_cmp" ]; then
    log "write ok after readback: $wp=$wv"
    return 0
  fi
  sleep 1
  if printf '%s\n' "$wv" > "$wp" 2>/dev/null; then
    log "write retry ok: $wp=$wv"
    return 0
  fi
  wnow=$(node_get "$wp" 2>/dev/null | tr -d ' \t\r')
  if [ -n "$wnow" ] && [ "$wnow" = "$wv_cmp" ]; then
    log "write retry ok (readback): $wp=$wv"
    return 0
  fi
  log "write failed: $wp (target value: $wv)"
  return 1
}

# 还原/漂移/受限节点共用：普通写失败后先读回确认（v2.8.6：ROM 并发写下写调用
# 可能报错但值已落盘，读回一致即视为成功），未生效则退避 1 秒重试一次并再次读回，
# 仍失败再临时改 644 写完恢复原权限。
# 失败路径才产生日志，由调用方区分“还原”“漂移修复”和“施加限制”。
WNC_USED_CHMOD=0
write_node_chmod() {
  wp=$1
  wv=$2
  WNC_USED_CHMOD=0
  if ! whitelisted "$wp"; then
    return 1
  fi
  wcur=$(node_get "$wp" 2>/dev/null | tr -d ' \t\r')
  wv_cmp=$(printf '%s' "$wv" | tr -d ' \t\r')
  if [ -n "$wcur" ] && [ "$wcur" = "$wv_cmp" ]; then
    return 0
  fi
  if printf '%s\n' "$wv" > "$wp" 2>/dev/null; then
    return 0
  fi
  wnow=$(node_get "$wp" 2>/dev/null | tr -d ' \t\r')
  if [ -n "$wnow" ] && [ "$wnow" = "$wv_cmp" ]; then
    log "write ok after readback: $wp=$wv"
    return 0
  fi
  sleep 1
  if printf '%s\n' "$wv" > "$wp" 2>/dev/null; then
    log "write retry ok: $wp=$wv"
    return 0
  fi
  wnow=$(node_get "$wp" 2>/dev/null | tr -d ' \t\r')
  if [ -n "$wnow" ] && [ "$wnow" = "$wv_cmp" ]; then
    log "write retry ok (readback): $wp=$wv"
    return 0
  fi
  wmode=$(stat -c '%a' "$wp" 2>/dev/null)
  case "$wmode" in
    ''|644) return 1 ;;
  esac
  chmod 644 "$wp" 2>/dev/null || return 1
  if printf '%s\n' "$wv" > "$wp" 2>/dev/null; then
    chmod "$wmode" "$wp" 2>/dev/null
    WNC_USED_CHMOD=1
    return 0
  fi
  chmod "$wmode" "$wp" 2>/dev/null
  return 1
}

# 漂移修复专用写入口：只用于把被 ROM/性能服务抬高的 max_freq 补写回目标。
# 只补高不补低，绝不把已更低的系统限制抬高。
repair_node() {
  rp=$1
  rv=$2
  if ! whitelisted "$rp"; then
    return 1
  fi
  rcur=$(node_get "$rp" 2>/dev/null | tr -d ' \t\r')
  [ -n "$rcur" ] && [ "$rcur" = "$rv" ] && return 0
  if write_node_chmod "$rp" "$rv"; then
    return 0
  fi
  log "drift repair write failed: $rp (target $rv)"
  return 1
}

# ---------- GPU 双节点与快速护栏（v2.8.0 修复版） ----------
# 高通 KGSL 的 devfreq max_freq 与 /sys/class/kgsl/kgsl-3d0/max_gpuclk 是联动节点：
# ColorOS 的 performance 服务从 KGSL 侧写 903MHz 时，devfreq max_freq 也会一起弹回去。
# 因此限频时两个节点一起写、一起备份、一起锁 0444；还原时按备份里的原权限恢复。
gpu_kgsl_node() {
  gkn=$1
  if [ -r "${gkn}device/kgsl/kgsl-3d0/max_gpuclk" ]; then
    printf '%s' "${gkn}device/kgsl/kgsl-3d0/max_gpuclk"
    return 0
  fi
  if [ -r "$SYS_ROOT/class/kgsl/kgsl-3d0/max_gpuclk" ]; then
    printf '%s' "$SYS_ROOT/class/kgsl/kgsl-3d0/max_gpuclk"
    return 0
  fi
  return 1
}

# 只读锁：挡住非 root 的 ColorOS performance 服务；root 仍可写，
# 所以快速护栏保留，作为 ROM 用 root 绕过权限时的第二道保险。
gpu_lock_node() {
  gln=$1
  [ -e "$gln" ] || return 0
  glm=$(node_mode "$gln")
  [ "$glm" = "444" ] && return 0
  chmod 444 "$gln" 2>/dev/null
  return 0
}

# 同时锁 devfreq max_freq 与 KGSL 伴生节点。
gpu_lock_pair() {
  glp=$1
  gpu_lock_node "${glp}max_freq"
  glk=$(gpu_kgsl_node "$glp")
  [ -n "$glk" ] && gpu_lock_node "$glk"
  return 0
}

FAST_GPU_ACTIVE=0
FAST_GPU_FIXES=0
FAST_GPU_LOG_TS=0
FAST_GPU_DETAIL=""

fast_gpu_note() {
  fgn_now=$(date +%s)
  FAST_GPU_FIXES=$((FAST_GPU_FIXES + 1))
  FAST_GPU_DETAIL=$1
  if [ "$FAST_GPU_LOG_TS" = "0" ] || [ $((fgn_now - FAST_GPU_LOG_TS)) -ge 300 ]; then
    log "gpu fast: $1 (fixes=$FAST_GPU_FIXES)"
    FAST_GPU_LOG_TS=$fgn_now
  fi
}

# 复用主循环已有的 5 秒分段唤醒，不额外增加唤醒次数。
# 只补“高于目标”的节点；目标低于 min 时交给主循环按 clamped 处理，避免每 5 秒撞墙。
gpu_fast_guard() {
  [ "$FAST_GPU_ACTIVE" = "1" ] || return 0
  [ -f "$STATE" ] || return 0
  set -- $(tail -n +3 "$STATE" 2>/dev/null)
  while [ $# -ge 2 ]; do
    fgp=$1
    fgt=$2
    shift 2
    case "$fgp" in
      gpu:*) ;;
      *) continue ;;
    esac
    case "$fgt" in
      ''|*[!0-9]*) continue ;;
    esac
    fgd="$SYS_ROOT/class/devfreq/${fgp#gpu:}/"
    [ -r "${fgd}max_freq" ] || continue
    fgmin=$(node_get "${fgd}min_freq" 2>/dev/null | tr -d ' \t\r')
    case "$fgmin" in
      [0-9]*) [ "$fgt" -lt "$fgmin" ] 2>/dev/null && continue ;;
    esac
    fgmax=$(node_get "${fgd}max_freq" 2>/dev/null | tr -d ' \t\r')
    case "$fgmax" in
      [0-9]*)
        if [ "$fgmax" -gt "$fgt" ] 2>/dev/null; then
          if repair_node "${fgd}max_freq" "$fgt"; then
            fast_gpu_note "${fgp#gpu:} max ${fgmax}->${fgt}"
          fi
        fi
        ;;
    esac
    fgkg=$(gpu_kgsl_node "$fgd")
    if [ -n "$fgkg" ]; then
      fgkcur=$(node_get "$fgkg" 2>/dev/null | tr -d ' \t\r')
      case "$fgkcur" in
        [0-9]*)
          if [ "$fgkcur" -gt "$fgt" ] 2>/dev/null; then
            if repair_node "$fgkg" "$fgt"; then
              fast_gpu_note "${fgp#gpu:} max_gpuclk ${fgkcur}->${fgt}"
            fi
          fi
          ;;
      esac
    fi
    # 值已经达标（或 ROM 压得更低）时补上只读锁；只锁不写，避免把更低的值抬高。
    fgmax_now=$(node_get "${fgd}max_freq" 2>/dev/null | tr -d ' \t\r')
    case "$fgmax_now" in
      [0-9]*) [ "$fgmax_now" -le "$fgt" ] 2>/dev/null && gpu_lock_node "${fgd}max_freq" ;;
    esac
    [ -n "$fgkg" ] && gpu_lock_node "$fgkg"
  done
  return 0
}

# v2.8.0 节点护栏：同一节点在 15 分钟内被反复修复时，逐步退避到
# 每 2 轮 / 每 4 轮补写一次，避免和 ROM 性能服务每 60~80 秒互抢。
# 计数按节点落盘，服务重启后仍能识别“这个 ROM 一直在改”。
# 条件恢复（节点回到目标）时清掉计数，下次重新从 0 开始。
GUARD_WINDOW=900
GUARD_LOG_KEY=""
guard_file() {
  printf '%s' "$1" | tr '/: ,@' '______'
}
guard_read() {
  gr_f="$GUARD_DIR/$(guard_file "$1")"
  gr_c=0
  gr_t=0
  if [ -r "$gr_f" ]; then
    read gr_c gr_t < "$gr_f" 2>/dev/null
  fi
  case "$gr_c" in ''|*[!0-9]*) gr_c=0 ;; esac
  case "$gr_t" in ''|*[!0-9]*) gr_t=0 ;; esac
  gr_now=$(date +%s)
  if [ "$gr_t" -gt 0 ] && [ $((gr_now - gr_t)) -gt "$GUARD_WINDOW" ]; then
    gr_c=0
    gr_t=0
    case "$GUARD_LOG_KEY" in
      "$1":*) GUARD_LOG_KEY="" ;;
    esac
  fi
  printf '%s %s' "$gr_c" "$gr_t"
}
guard_factor() {
  gf_c=$1
  gf=1
  if [ "$gf_c" -ge 20 ] 2>/dev/null; then
    gf=4
  elif [ "$gf_c" -ge 10 ] 2>/dev/null; then
    gf=2
  fi
  printf '%s' "$gf"
}
guard_should_repair() {
  gs_key=$1
  set -- $(guard_read "$gs_key")
  gs_c=$1
  gs_t=$2
  gs_factor=$(guard_factor "$gs_c")
  gs_poll=${CFG_POLL:-55}
  case "$gs_poll" in ''|*[!0-9]*) gs_poll=55 ;; esac
  [ "$gs_poll" -ge 30 ] 2>/dev/null || gs_poll=30
  if [ "$gs_factor" -gt 1 ] && [ "$gs_t" -gt 0 ] \
    && [ $(( $(date +%s) - gs_t )) -lt $((gs_factor * gs_poll)) ]; then
    GUARD_HEALTH="$GUARD_HEALTH $gs_key:x$gs_factor"
    if [ "$GUARD_LOG_KEY" != "$gs_key:x$gs_factor" ]; then
      log "guard: $gs_key repeated repairs=$gs_c -> backoff x$gs_factor (enforce every $gs_factor polls)"
      GUARD_LOG_KEY="$gs_key:x$gs_factor"
    fi
    return 1
  fi
  return 0
}
guard_record() {
  grk=$1
  mkdir -p "$GUARD_DIR" 2>/dev/null
  set -- $(guard_read "$grk")
  grc=$1
  grc=$((grc + 1))
  printf '%s %s\n' "$grc" "$(date +%s)" > "$GUARD_DIR/$(guard_file "$grk")" 2>/dev/null
}
# 软清理：节点短暂回到目标时只结束本轮 guard 提示，不删除计数。
# 否则 ColorOS 每 60~80 秒“抬高 -> 补写 -> 短暂达标”一轮，计数每轮被清零，
# 永远到不了 10/20 次，x2/x4 退避形同虚设。
# 计数只在 15 分钟窗口过期、或明确进入“低于目标”/“目标低于 min”时清理。
guard_clear() {
  GUARD_HEALTH=""
}
guard_forget() {
  rm -f "$GUARD_DIR/$(guard_file "$1")" 2>/dev/null
  case "$GUARD_LOG_KEY" in
    "$1":*) GUARD_LOG_KEY="" ;;
  esac
}
guard_clear_all() {
  rm -rf "$GUARD_DIR" 2>/dev/null
  GUARD_HEALTH=""
  GUARD_LOG_KEY=""
}


# ---------- 备份 / 还原 ----------
BK="$MODDIR/backup"
STATE="$MODDIR/state"
LOCK="$MODDIR/lock"
STATS="$MODDIR/stats"
STATS_CHARGE="$MODDIR/stats_charge"

esc_path() {
  printf '%s' "$1" | tr '/' '_'
}

# 权限读取/恢复：v2.8.0 修复版起 GPU 节点会在限频期间设为 0444，
# 备份里多存一行原始权限，还原时先写值再把权限恢复，避免把用户节点永久留成只读。
node_mode() {
  stat -c '%a' "$1" 2>/dev/null
}

# 备份节点原值（只在第一次写入前做一次；已存在则不动）
# 文件格式：第 1 行节点路径、第 2 行原值、第 3 行原权限（旧备份没有第 3 行，按空处理）。
backup_node() {
  bp=$1
  [ -d "$BK" ] || mkdir -p "$BK" 2>/dev/null
  bf="$BK/$(esc_path "$bp")"
  if [ -f "$bf" ]; then
    # 兼容 v2.8.0 的两行备份：补权限行，后续还原才能把 0444 改回去。
    if [ "$(wc -l < "$bf" 2>/dev/null)" -lt 3 ] 2>/dev/null; then
      bm=$(node_mode "$bp")
      [ -n "$bm" ] && printf '%s\n' "$bm" >> "$bf" 2>/dev/null
    fi
    return 0
  fi
  bv=$(node_get "$bp")
  if [ -z "$bv" ]; then
    log "backup skipped, node unreadable: $bp"
    return 1
  fi
  bm=$(node_mode "$bp")
  if printf '%s\n%s\n%s\n' "$bp" "$bv" "$bm" > "$bf" 2>/dev/null; then
    return 0
  fi
  log "backup failed: $bp"
  return 1
}

# 还原一个备份文件；成功才删。先写值，再恢复原权限。
restore_backup_file() {
  rb_bf=$1
  rb_p=$(sed -n '1p' "$rb_bf" 2>/dev/null)
  rb_v=$(sed -n '2p' "$rb_bf" 2>/dev/null)
  rb_m=$(sed -n '3p' "$rb_bf" 2>/dev/null)
  if [ -z "$rb_p" ] || [ -z "$rb_v" ]; then
    log "backup file malformed, dropped: $rb_bf"
    rm -f "$rb_bf"
    return 0
  fi
  if write_node_chmod "$rb_p" "$rb_v"; then
    # 只有 GPU 节点会被模块主动锁 0444，才需要按备份里的原权限恢复；
    # CPU 节点保持 write_node_chmod 的旧语义：写前是什么权限，写完还回什么权限。
    case "$rb_p" in
      "$SYS_ROOT"/class/devfreq/*|"$SYS_ROOT"/class/kgsl/*)
        [ -n "$rb_m" ] && chmod "$rb_m" "$rb_p" 2>/dev/null
        ;;
    esac
    return 0
  fi
  return 1
}

# 按安全顺序还原全部备份：governor -> max -> min -> hispeed -> online。
# 还原优先走 write_node_chmod：0444 节点会临时 chmod，写完恢复原权限；
# 写失败的备份文件保留，等下一轮轮询或下次开机自愈重试；
# 只有全部成功才清空 backup 与 state，保证"所有改动可逆"成立。
restore_all() {
  APPLY_LIMITS=''
  if [ ! -d "$BK" ]; then
    rm -f "$STATE" 2>/dev/null
    rm -f "$HEALTH" 2>/dev/null
    HEALTH_SIG=""
    return 0
  fi
  RA_FAIL=0
  RA_CLAMPED=0
  RA_TMP="$MODDIR/.restore_$$.tmp"
  : > "$RA_TMP" 2>/dev/null
  # v2.8.1：先按阶段全部写回（max_freq 先于 KGSL 伴生 max_gpuclk），
  # 等所有节点写完后再统一回读。KGSL 两个节点联动，写第一个时可能
  # 被另一个当前值暂时夹住，逐文件立刻回读会把正常的联动误报成
  # "ROM clamped"；延迟到全部写完后校验才能反映最终值。
  for stage in governor max_freq min_freq max_gpuclk hispeed online; do
    for bf in "$BK"/*; do
      [ -f "$bf" ] || continue
      case "$bf" in
        *"$stage"*) ;;
        *) continue ;;
      esac
      p=$(sed -n '1p' "$bf" 2>/dev/null)
      v=$(sed -n '2p' "$bf" 2>/dev/null)
      if [ -z "$p" ] || [ -z "$v" ]; then
        log "backup file malformed, dropped: $bf"
        rm -f "$bf"
        continue
      fi
      if restore_backup_file "$bf"; then
        printf '%s|%s|%s|%s\n' "$bf" "$p" "$v" "$WNC_USED_CHMOD" >> "$RA_TMP"
      else
        RA_FAIL=1
        log "RESTORE FAILED: $p (expected $v); backup kept for retry"
      fi
    done
  done
  if [ -s "$RA_TMP" ]; then
    while IFS='|' read -r rbf rp rv rwc; do
      [ -n "$rbf" ] && [ -n "$rp" ] || continue
      rback=$(node_get "$rp" 2>/dev/null | tr -d ' \t\r')
      if [ -n "$rback" ] && [ "$rback" != "$rv" ]; then
        RA_CLAMPED=$((RA_CLAMPED + 1))
        log "restored $rp=$rv readback=$rback (ROM clamped after write)"
      elif [ "$rwc" = "1" ]; then
        log "restored $rp=$rv (chmod fallback)"
      else
        log "restored $rp=$rv"
      fi
      rm -f "$rbf"
    done < "$RA_TMP"
  fi
  rm -f "$RA_TMP" 2>/dev/null
  if [ "$RA_CLAMPED" -gt 0 ]; then
    log "restore: $RA_CLAMPED node(s) clamped by ROM; original values may not be fully restored"
  fi
  if [ "$RA_FAIL" = "1" ]; then
    log "restore incomplete; will retry next poll/boot"
    return 1
  fi
  rmdir "$BK" 2>/dev/null
  rm -f "$STATE" 2>/dev/null
  rm -f "$HEALTH" 2>/dev/null
  # v2.8.4：health 已删除，签名必须一起清零，否则紧接着的重新套用会因为
  # “签名没变”跳过写 health，WebUI 运行健康会空白到下一次漂移。
  HEALTH_SIG=""
  return 0
}

# v2.8.5：切换档位 / 配置变化重套用时，先把原始备份值写回但不删除备份文件。
# 旧版 restore_all 每次切档都删备份再重新备份当前值：一旦原值被 ROM 动态限频
# 夹在较低位置（如一加 Ace 3 Pro 夜间极限档下 policy2 max 被夹回 1824000），
# 原值就会被“棘轮”永久改写成夹后值，退出定时也恢复不到硬件原上限。
# 保留备份后，后续 apply_level 的 backup_node 直接复用最初原值，不再退化。
restore_keep() {
  APPLY_LIMITS=''
  [ -d "$BK" ] || return 0
  RK_FAIL=0
  for stage in governor max_freq min_freq max_gpuclk hispeed online; do
    for bf in "$BK"/*; do
      [ -f "$bf" ] || continue
      case "$bf" in
        *"$stage"*) ;;
        *) continue ;;
      esac
      p=$(sed -n '1p' "$bf" 2>/dev/null)
      v=$(sed -n '2p' "$bf" 2>/dev/null)
      if [ -z "$p" ] || [ -z "$v" ]; then
        continue
      fi
      if ! restore_backup_file "$bf"; then
        RK_FAIL=$((RK_FAIL + 1))
        log "restore before switch failed: $p (expected $v); backup kept"
      fi
    done
  done
  # 注意：不删 $BK，也不删 $STATE（保留 GOVFALLBACK / EXTCPU 标记供 apply_level 复用）。
  if [ "$RK_FAIL" -gt 0 ]; then
    return 1
  fi
  return 0
}

# ---------- 频率选取 ----------
policy_list() {
  ls "$SYS_ROOT/devices/system/cpu/cpufreq" 2>/dev/null | grep '^policy[0-9]*$' | sort
}

# 输出目标频率：从该 policy 的 scaling_available_frequencies 里
# 选 <= base*pct/100 的最大档；列表缺失时输出 "approx:<值>"。
# 注意：调用方必须用 $(...) 取输出，APPROX 无法通过子 shell 传回。
pick_freq() {
  pd=$1
  pct=$2
  hwmin=$(node_get "$pd/cpuinfo_min_freq")
  hwmax=$(node_get "$pd/cpuinfo_max_freq")
  cur_max=$(node_get "$pd/scaling_max_freq")
  # base 取硬件上限，保证同一档位的“原始目标”稳定：ROM 动态压低
  # scaling_max_freq 时只影响本轮 eff（实际写入），不会把目标越算越低。
  # 读不到硬件上限才退回当前 max。
  base=$hwmax
  case "$base" in
    ''|*[!0-9]*) base=$cur_max ;;
  esac
  case "$base" in
    ''|*[!0-9]*) echo ""; return 1 ;;
  esac
  # 先除后乘，避免 32 位 shell 下 585000000*70 这类中间值溢出。
  # 对正整数，结果与 floor(base*pct/100) 等价。
  want=$(( base / 100 * pct + (base % 100) * pct / 100 ))
  av=$(node_get "$pd/scaling_available_frequencies")
  # 可用频率列表必须非空且全是数字才做精确选档
  av_ok=1
  if [ -z "$av" ]; then
    av_ok=0
  else
    for f in $av; do
      case "$f" in
        ''|*[!0-9]*) av_ok=0 ;;
      esac
    done
  fi
  if [ "$av_ok" != "1" ]; then
    # 列表缺失或异常：近似模式，直接用计算值（内核会自行归到最近档）
    echo "approx:$want"
    return 0
  fi
  best=""
  for f in $av; do
    [ "$f" -le "$want" ] 2>/dev/null || continue
    if [ -z "$best" ] || [ "$f" -gt "$best" ]; then
      best=$f
    fi
  done
  if [ -z "$best" ]; then
    # 目标低于全部可选档：取最低档。部分平台 available_frequencies 为降序
    # （如高通 812M -> 315M），不能假设首项最小。
    for f in $av; do
      case "$f" in
        ''|*[!0-9]*) continue ;;
      esac
      if [ -z "$best" ] || [ "$f" -lt "$best" ]; then
        best=$f
      fi
    done
  fi
  case "$best" in
    ''|*[!0-9]*) echo ""; return 1 ;;
  esac
  # 不越过硬件下限
  case "$hwmin" in
    [0-9]*) [ "$best" -lt "$hwmin" ] 2>/dev/null && best=$hwmin ;;
  esac
  # 不越过硬件上限
  [ "$best" -gt "$base" ] 2>/dev/null && best=$base
  echo "$best"
  return 0
}

# ---------- GPU（devfreq 标准接口，机型无关） ----------
# GPU 设备发现（通用性核心，两步走）：
#   1. CFG_GPU_DEVICES 配置非空 -> 用户手动指定：按逗号分隔的模式（支持 shell
#      通配符，如 "13000000.mali" 或 "*kgsl*"）匹配目录名，指定即信任——任何
#      冷门命名都能覆盖；安全仍由白名单（只许写 max/min_freq）+ 备份还原兜底。
#   2. 未配置 -> 启发式自动发现：先过"非 GPU 设备"排除表（GPU 总线/带宽监控/
#      内存/L3/NPU 一律排除，压它们副作用不可控），再匹配主流厂商 GPU 命名
#      （kgsl/adreno/mali/g3d/gpufreq/sgx/pvr）。宁漏勿错：命名不认识就跳过，
#      用户可转手动模式。
# 两步共用同一节点有效性标准：max_freq 可读，且 available_frequencies 或
# cur_freq 含数字——与 CPU 相同的"只动读得到的节点"。
# 输出全部命中设备（每行一个，带尾斜杠）；一个都没有返回 1。
gpu_dev_list() {
  gdl_out=''
  for gd in "$SYS_ROOT"/class/devfreq/*/; do
    [ -d "$gd" ] || continue
    [ -r "${gd}max_freq" ] || continue
    gname=${gd%/}
    gname=${gname##*/}
    if [ -n "$CFG_GPU_DEVICES" ]; then
      gdl_hit=0
      gdl_oifs=$IFS
      IFS=,
      for gpat in $CFG_GPU_DEVICES; do
        case "$gpat" in
          ''|-*|*[!A-Za-z0-9_.?*]*) continue ;;
        esac
        case "$gname" in
          $gpat) gdl_hit=1 ;;
        esac
      done
      IFS=$gdl_oifs
      [ "$gdl_hit" = "1" ] || continue
    else
      case "$gname" in
        # 排除表：GPU 总线 / 带宽监控 / 内存类设备绝不碰
        *bus*|*bwmon*|*bw|*ddr*|*llcc*|*memlat*|*mem*|*noc*|*l3*|*dsu*|*npu*|*cdsp*|*adsp*|*modem*|*mdss*)
          continue ;;
        # 主流厂商 GPU 命名：高通 kgsl/adreno、Mali（MTK/瑞芯微/麒麟）、
        # Exynos g3d、MTK gpufreq、Imagination sgx/pvr、通用 gpu 字样
        *gpu*|*kgsl*|*mali*|*g3d*|*gpufreq*|*sgx*|*pvr*|*adreno*) ;;
        *) continue ;;
      esac
    fi
    gdl_ok=0
    gdl_v=$(node_get "${gd}available_frequencies")
    case "$gdl_v" in
      *[0-9]*) gdl_ok=1 ;;
    esac
    if [ "$gdl_ok" = "0" ]; then
      gdl_v=$(node_get "${gd}cur_freq")
      case "$gdl_v" in
        [0-9]*) gdl_ok=1 ;;
      esac
    fi
    [ "$gdl_ok" = "1" ] || continue
    gdl_out="$gdl_out$gd
"
  done
  case "$gdl_out" in
    '') return 1 ;;
  esac
  printf '%s' "$gdl_out"
  return 0
}

# GPU 频率选取：从 available_frequencies 里选 <= base*pct/100 的最大档；
# base 取当前 max_freq（缺失时回退 cur_freq）。列表缺失时输出 "approx:<值>"。
pick_gpu_freq() {
  gd=$1
  pct=$2
  base=$(node_get "${gd}max_freq")
  case "$base" in
    ''|*[!0-9]*) base=$(node_get "${gd}cur_freq") ;;
  esac
  av=$(node_get "${gd}available_frequencies")
  av_ok=1
  if [ -z "$av" ]; then
    av_ok=0
  else
    for f in $av; do
      case "$f" in
        ''|*[!0-9]*) av_ok=0 ;;
      esac
    done
  fi
  # 有可用频率表时，以表内最高档作为硬件上限，避免当前 max 被 ROM 压低后
  # 同一档位反复按更低 base 重算，目标越走越低。实际写入仍受当前 max 限制。
  if [ "$av_ok" = "1" ]; then
    for f in $av; do
      [ "$f" -gt "$base" ] 2>/dev/null && base=$f
    done
  fi
  case "$base" in
    ''|*[!0-9]*) echo ""; return 1 ;;
  esac
  # 先除后乘，避免 32 位 shell 下 GPU 频率乘法溢出。
  want=$(( base / 100 * pct + (base % 100) * pct / 100 ))
  if [ "$av_ok" != "1" ]; then
    # 没有可用频率表时，extreme 的 0% 目标不能直接写成 0（部分 GPU
    # devfreq 没有 available_frequencies，写 0 会把 min/max 一起压成
    # 非法值）。此时退回当前 min_freq，读不到就不写，宁可不限频。
    if [ "$pct" = "0" ]; then
      gmin=$(node_get "${gd}min_freq")
      case "$gmin" in
        [0-9]*) echo "$gmin"; return 0 ;;
      esac
      echo ""
      return 1
    fi
    echo "approx:$want"
    return 0
  fi
  best=""
  for f in $av; do
    [ "$f" -le "$want" ] 2>/dev/null || continue
    if [ -z "$best" ] || [ "$f" -gt "$best" ]; then
      best=$f
    fi
  done
  if [ -z "$best" ]; then
    # 目标低于全部可选档：取最低档（列表可能为降序，见 pick_freq 注释）
    for f in $av; do
      case "$f" in
        ''|*[!0-9]*) continue ;;
      esac
      if [ -z "$best" ] || [ "$f" -lt "$best" ]; then
        best=$f
      fi
    done
  fi
  case "$best" in
    ''|*[!0-9]*) echo ""; return 1 ;;
  esac
  echo "$best"
  return 0
}

# ---------- 电量（廉价路径优先） ----------
# 结果写入全局：BAT_LEVEL(0-100) BAT_STATUS BAT_CHARGING(0|1)。读不到返回 1。
# 读取顺序：
#   1. 测试钩子 PHONESAVER_BATTERY_FILE（第1行=电量，第2行=状态）
#   2. /sys/class/power_supply/battery/{capacity,status}  —— 纯 sysfs，零 binder
#   3. dumpsys battery 兜底（个别 ROM 的 power_supply 不标准时）
read_battery() {
  BAT_LEVEL=""
  BAT_STATUS=""
  BAT_CHARGING=0
  BATT_DUMP=""
  if [ -n "$PHONESAVER_BATTERY_FILE" ] && [ -r "$PHONESAVER_BATTERY_FILE" ]; then
    BAT_LEVEL=$(sed -n '1p' "$PHONESAVER_BATTERY_FILE" 2>/dev/null | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    BAT_STATUS=$(sed -n '2p' "$PHONESAVER_BATTERY_FILE" 2>/dev/null | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
  else
    supp="$SYS_ROOT/class/power_supply/battery"
    # status 只去首尾空白，保住 "Not charging" 这类带空格的状态词
    BAT_LEVEL=$(node_get "$supp/capacity" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    BAT_STATUS=$(node_get "$supp/status" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    if ! printf '%s' "$BAT_LEVEL" | grep -q '^[0-9][0-9]*$' 2>/dev/null; then
      BATT_DUMP=$(dumpsys battery 2>/dev/null)
      BAT_LEVEL=$(printf '%s\n' "$BATT_DUMP" | sed -n 's/.*level: \([0-9][0-9]*\).*/\1/p' | head -n 1)
      BAT_STATUS=$(printf '%s\n' "$BATT_DUMP" | sed -n 's/.*status: \(.*\)/\1/p' | head -n 1)
    fi
  fi
  case "$BAT_LEVEL" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "$BAT_LEVEL" -le 100 ] 2>/dev/null || return 1
  # 个别 ROM 开机早期 battery/status 为空或 Unknown，用 dumpsys 兜底，
  # 否则会把“插着电”误判成放电。
  case "$BAT_STATUS" in
    ''|Unknown|unknown)
      if [ -z "$BATT_DUMP" ]; then
        BATT_DUMP=$(dumpsys battery 2>/dev/null)
      fi
      BAT_STATUS=$(printf '%s\n' "$BATT_DUMP" | sed -n 's/.*status: *\(.*\)/\1/p' | head -n 1 | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
      ;;
  esac
  case "$BAT_STATUS" in
    1) BAT_STATUS="Unknown" ;;
    2) BAT_STATUS="Charging" ;;
    3) BAT_STATUS="Discharging" ;;
    4) BAT_STATUS="Not charging" ;;
    5) BAT_STATUS="Full" ;;
  esac
  # 开机更早期连 status 都是 Unknown 时，至少用充电器 online 节点区分
  # “接着电”和“没接电”，避免低电量插电开机被误降频。
  case "$BAT_STATUS" in
    ''|Unknown|unknown)
      online=""
      for ps in usb charger ac wireless; do
        p="$SYS_ROOT/class/power_supply/$ps"
        [ -r "$p/online" ] || continue
        v=$(node_get "$p/online" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
        case "$v" in
          1) online=1; break ;;
          0) [ -z "$online" ] && online=0 ;;
        esac
      done
      case "$online" in
        1) BAT_STATUS="Mains" ;;
        0) BAT_STATUS="Unplugged" ;;
      esac
      ;;
  esac
  case "$BAT_STATUS" in
    2|5|Mains|[Nn]ot\ charging)
      BAT_CHARGING=1 ;;
    Charging*|charging*|CHARGING*|Full*|FULL*|full*|充电中*|正在充电*|已充满*|充电完成*)
      BAT_CHARGING=1 ;;
  esac
  return 0
}

# 电池温度（单位 0.1℃，如 355 = 35.5℃）。读不到置空。
read_temp() {
  BAT_TEMP=''
  if [ -n "$PHONESAVER_TEMP_FILE" ] && [ -r "$PHONESAVER_TEMP_FILE" ]; then
    BAT_TEMP=$(sed -n '1p' "$PHONESAVER_TEMP_FILE" 2>/dev/null | tr -d ' \t\r')
  else
    BAT_TEMP=$(node_get "$SYS_ROOT/class/power_supply/battery/temp" | tr -d ' \t\r')
  fi
  case "$BAT_TEMP" in
    ''|*[!0-9]*) BAT_TEMP='' ;;
  esac
}

# ---------- 屏幕状态 ----------
# 返回码：0=息屏 1=亮屏 2=未知。
# v2.8.5：旧版在真机上完全失效——7 Pro / Ace 3 Pro 都没有 fb0，而 DRM 接口
# card*-*/enabled 在息屏下仍为 enabled（7 Pro 空置 DP 口恒为 disabled 导致
# read_screen 永远返回 0；Ace 3 Pro 只有一个 DSI enabled 导致永远返回 1）。
# v2.8.7：先扫描已连接接口的 dpms；dpms=Off 可直接判定息屏，省掉每 10 秒
# 启动一次 dumpsys power 的开销。dpms=On 时仍用 mWakefulness 区分真亮屏与
# AOD Dozing（Doze 下 dpms 可能保持 On，不能只凭 dpms=On 判亮屏）。
# 顺序：测试钩子 -> fb0/blank（存在才用）-> DRM dpms=Off 快判息屏 ->
# dumpsys power 的 mWakefulness（Awake/Dreaming=亮屏；Asleep/Dozing 息屏
# 显示 AOD=息屏）-> 已连接接口 dpms=On 兜底。
# 绝不读 enabled，也不读亮度（AOD 下亮度非 0）。
read_screen() {
  if [ -n "${PHONESAVER_SCREEN_FILE:-}" ] && [ -r "$PHONESAVER_SCREEN_FILE" ]; then
    sv=$(sed -n '1p' "$PHONESAVER_SCREEN_FILE" 2>/dev/null | tr 'A-Z' 'a-z' | tr -d ' \t\r')
    case "$sv" in
      off|0|asleep|dozing) return 0 ;;
      on|1|awake) return 1 ;;
    esac
  fi
  blank="$SYS_ROOT/class/graphics/fb0/blank"
  if [ -r "$blank" ]; then
    v=$(node_get "$blank" | tr -d ' \t\r')
    case "$v" in
      0) return 1 ;;
      ''|*[!0-9]*) ;;
      *) return 0 ;;
    esac
  fi
  # 轻量快路径：读取已连接 DRM 接口的 dpms（实测两台真机均为可读 sysfs）。
  # 只要所有已连接接口都是 Off，就是息屏；有一个 On 则可能是亮屏或 AOD，
  # 继续走下面的 mWakefulness 精确判断。
  rs_dpms_seen=0
  rs_dpms_on=0
  for rs_conn in "$SYS_ROOT"/class/drm/card*-*; do
    [ -d "$rs_conn" ] || continue
    case "$rs_conn" in *Virtual*|*Writeback*) continue ;; esac
    [ -r "$rs_conn/status" ] && [ -r "$rs_conn/dpms" ] || continue
    rs_st=$(node_get "$rs_conn/status" | tr -d ' \t\r')
    [ "$rs_st" = "connected" ] || continue
    rs_v=$(node_get "$rs_conn/dpms" | tr -d ' \t\r')
    case "$rs_v" in
      On) rs_dpms_seen=1; rs_dpms_on=1 ;;
      Off) rs_dpms_seen=1 ;;
    esac
  done
  if [ "$rs_dpms_seen" = "1" ] && [ "$rs_dpms_on" = "0" ]; then
    return 0
  fi
  if command -v dumpsys >/dev/null 2>&1; then
    rs_pw=$(dumpsys power 2>/dev/null)
    if [ -n "$rs_pw" ]; then
      rs_v=$(printf '%s\n' "$rs_pw" | sed -n 's/.*mWakefulness=\([^[:space:]]*\).*/\1/p' | head -n 1)
      case "$rs_v" in
        Asleep*|Dozing*|0|3) return 0 ;;
        Awake*|Dreaming*|1|2) return 1 ;;
      esac
    fi
  fi
  if [ "$rs_dpms_seen" = "1" ]; then
    return 1
  fi
  return 2
}

# ---------- 前台应用与排除名单 ----------
# 读取当前前台包名；测试钩子 PHONESAVER_FOREGROUND_FILE 优先。
get_foreground_package() {
  if [ -n "$PHONESAVER_FOREGROUND_FILE" ] && [ -r "$PHONESAVER_FOREGROUND_FILE" ]; then
    sed -n '1p' "$PHONESAVER_FOREGROUND_FILE" 2>/dev/null | tr -d ' \t\r'
    return 0
  fi
  # 不用带 "/" 的 sed 字符类（部分 ROM 的 toybox sed 会挂）；包名只含 [A-Za-z0-9_.]
  dumpsys activity activities 2>/dev/null | sed -n \
    -e 's/.*mResumedActivity:.*u[0-9][0-9]* \([A-Za-z0-9_.]*\)[^A-Za-z0-9_.].*/\1/p' \
    -e 's/.*topResumedActivity=ActivityRecord{[^ ]* u[0-9][0-9]* \([A-Za-z0-9_.]*\)[^A-Za-z0-9_.].*/\1/p' | head -n 1
}

is_excluded() {
  case " $CFG_EXCLUDE " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# ---------- 省电统计（模块私有文件；uptime 避免系统时间校准影响） ----------
# stats 格式：累计省电秒数 / 进入次数 / 上次记账 uptime 秒
read_uptime() {
  if [ -n "$PHONESAVER_UPTIME_FILE" ] && [ -r "$PHONESAVER_UPTIME_FILE" ]; then
    # 与 /proc/uptime 保持一致：只取第一列秒数（测试文件可能带 idle 第二列）
    uptime_raw=$(sed -n '1s/ .*//p' "$PHONESAVER_UPTIME_FILE" 2>/dev/null)
  else
    uptime_raw=$(sed -n '1s/ .*//p' /proc/uptime 2>/dev/null)
  fi
  case "$uptime_raw" in
    ''|*[!0-9.]* ) echo 0; return ;;
  esac
  uptime_sec=${uptime_raw%%.*}
  case "$uptime_sec" in ''|*[!0-9]*) uptime_sec=0 ;; esac
  echo "$uptime_sec"
}

stats_load() {
  STATS_SECONDS=0
  STATS_ENTRIES=0
  STATS_LAST=0
  [ -r "$STATS" ] || return 0
  read -r STATS_SECONDS STATS_ENTRIES STATS_LAST < "$STATS"
  case "$STATS_SECONDS" in ''|*[!0-9]*) STATS_SECONDS=0 ;; esac
  case "$STATS_ENTRIES" in ''|*[!0-9]*) STATS_ENTRIES=0 ;; esac
  case "$STATS_LAST" in ''|*[!0-9]*) STATS_LAST=0 ;; esac
}

stats_save() {
  if printf '%s %s %s\n' "$STATS_SECONDS" "$STATS_ENTRIES" "$STATS_LAST" > "$STATS.tmp" 2>/dev/null; then
    mv -f "$STATS.tmp" "$STATS" 2>/dev/null
  fi
}

# 本次充电周期统计（stats_charge：秒数 / 进入次数 / 上次 uptime）。
# 充电（含插电未充、已充满）时清零并暂停累计；拔电后重新累计本次省电时长与次数。
stats_charge_load() {
  CH_SECONDS=0
  CH_ENTRIES=0
  CH_LAST=0
  [ -r "$STATS_CHARGE" ] || return 0
  read -r CH_SECONDS CH_ENTRIES CH_LAST < "$STATS_CHARGE" 2>/dev/null || true
  case "$CH_SECONDS" in ''|*[!0-9]*) CH_SECONDS=0 ;; esac
  case "$CH_ENTRIES" in ''|*[!0-9]*) CH_ENTRIES=0 ;; esac
  case "$CH_LAST" in ''|*[!0-9]*) CH_LAST=0 ;; esac
}

stats_charge_save() {
  if printf '%s %s %s\n' "$CH_SECONDS" "$CH_ENTRIES" "$CH_LAST" > "$STATS_CHARGE.tmp" 2>/dev/null; then
    mv -f "$STATS_CHARGE.tmp" "$STATS_CHARGE" 2>/dev/null
  fi
}

stats_tick() {
  [ "$PHONESAVER_ONCE" = "1" ] && [ "$PHONESAVER_STATS_FORCE" != "1" ] && return 0
  stats_load
  stats_charge_load
  now=$(read_uptime)
  if [ "$1" = "1" ]; then
    if [ "$2" = "0" ]; then STATS_ENTRIES=$((STATS_ENTRIES + 1)); fi
    if [ "$STATS_LAST" -gt 0 ] && [ "$now" -ge "$STATS_LAST" ]; then
      STATS_SECONDS=$((STATS_SECONDS + now - STATS_LAST))
    fi
    STATS_LAST=$now
  else
    if [ "$STATS_LAST" -gt 0 ] && [ "$now" -ge "$STATS_LAST" ]; then
      STATS_SECONDS=$((STATS_SECONDS + now - STATS_LAST))
    fi
    STATS_LAST=0
  fi
  stats_save

  if [ "${BAT_CHARGING:-0}" = "1" ]; then
    # 充电时本轮清零；只在有旧数据或文件缺失时落盘，避免每轮重写。
    if [ "$CH_SECONDS" != "0" ] || [ "$CH_ENTRIES" != "0" ] || [ "$CH_LAST" != "0" ] || [ ! -f "$STATS_CHARGE" ]; then
      CH_SECONDS=0; CH_ENTRIES=0; CH_LAST=0
      stats_charge_save
    fi
  elif [ "$1" = "1" ]; then
    # 拔电后第一次进入省电（或一直保持省电跨过拔电时刻）记一次进入
    if [ "$2" = "0" ] || { [ "$CH_LAST" = "0" ] && [ "$CH_ENTRIES" = "0" ]; }; then
      CH_ENTRIES=$((CH_ENTRIES + 1))
    fi
    if [ "$CH_LAST" -gt 0 ] && [ "$now" -ge "$CH_LAST" ]; then
      CH_SECONDS=$((CH_SECONDS + now - CH_LAST))
    fi
    CH_LAST=$now
    stats_charge_save
  elif [ "$CH_LAST" -gt 0 ]; then
    if [ "$now" -ge "$CH_LAST" ]; then
      CH_SECONDS=$((CH_SECONDS + now - CH_LAST))
    fi
    CH_LAST=0
    stats_charge_save
  fi
}

# ---------- 状态文件与存活检查 ----------
saver_active() {
  [ -f "$STATE" ]
}

saver_level() {
  sed -n '2p' "$STATE" 2>/dev/null
}

# 配置签名：只包含“改变应用动作”的键。level 单独比对；
# gov_switch / core_off / gpu_save / gpu_devices 变化时需要整体重套用，
# 否则会出现 WebUI 关闭了开关、旧调度器或离线核却一直保留到省电结束。
config_signature() {
  printf '%s|%s|%s|%s|%s' "$CFG_LEVEL" "$CFG_GOV_SWITCH" "$CFG_CORE_OFF" "$CFG_GPU_SAVE" "$CFG_GPU_DEVICES"
}

# 状态文件：第 1 行 pid，第 2 行档位，第 3 行起每行 "policyN 目标频率"
# （第 3 行起用于全量漂移检测）
# 注意：这里保存的是“原始目标”，不是被 ROM 动态 min/max 夹后的实际值。
# 实际写入值可能因当前 min 更高或 max 更低而不同；不能把动态 min 写回这里，
# 否则目标会随着 ROM 调整一路棘轮，最后丢掉原始 balanced 目标。
# GOV_FALLBACK=1 时额外写 "GOVFALLBACK 1"：说明该 ROM 会覆盖 governor，
# 本会话后续只降频、不再反复切调度器。重启或配置变化后重新尝试一次。

GOV_FALLBACK=0
mark_gov_fallback() {
  [ -f "$STATE" ] || return 0
  grep -q '^GOVFALLBACK 1$' "$STATE" 2>/dev/null && return 0
  printf 'GOVFALLBACK 1\n' >> "$STATE" 2>/dev/null
  return 0
}

set_state() { # $1=level $2=多行 "<key> 目标频率" 文本（末尾自带换行）；$APPLY_FLAGS 非空时追加标志行
  # 原子写入（tmp + mv），避免 action.sh/WebUI 读到写了一半的状态文件
  {
    printf '%s\n%s\n%s' "$$" "$1" "$2"
    printf 'GPUN %s\n' "${GPU_N:-0}"
    if [ -n "$APPLY_FLAGS" ]; then
      printf '%s\n' "$APPLY_FLAGS"
    fi
    if [ -n "$APPLY_SIG" ]; then
      printf 'APPLY %s\n' "$APPLY_SIG"
    fi
    if [ "$GOV_FALLBACK" = "1" ]; then
      printf 'GOVFALLBACK 1\n'
    fi
    if [ -n "$EXT_CPU" ]; then
      printf 'EXTCPU %s\n' "$EXT_CPU"
    fi
  } > "$STATE.tmp" 2>/dev/null && mv -f "$STATE.tmp" "$STATE" 2>/dev/null
  return 0
}

# 低电量加深：升一档
escalate() {
  case "$1" in
    light) echo balanced ;;
    *) echo extreme ;;
  esac
}

# 判断 pid 是否是一个还活着的 续航天平 service（防误杀无关进程）
owner_alive_saver() {
  opid=$1
  [ -n "$opid" ] || return 1
  [ -d "/proc/$opid" ] || return 1
  grep -q 'power-balance/service.sh' "/proc/$opid/cmdline" 2>/dev/null && return 0
  opcmd=$(tr '\0' ' ' < "/proc/$opid/cmdline" 2>/dev/null)
  case "$opcmd" in
    *"$MODDIR/service.sh"*) return 0 ;;
  esac
  return 1
}

# ============ 主调度 ============

trim_log
if [ ! -f "$STATE" ]; then
  rm -f "$HEALTH" 2>/dev/null
fi
log "---- power-balance start (pid $$) sys=$SYS_ROOT ----"

# ---------- 单实例锁 ----------
if [ -f "$LOCK/pid" ]; then
  oldpid=$(cat "$LOCK/pid" 2>/dev/null)
  if owner_alive_saver "$oldpid"; then
    log "another instance ($oldpid) is running; exiting"
    exit 0
  fi
  rm -rf "$LOCK"
fi
# 残留锁目录但无 pid 文件（上次掉电/IO 失败）：清掉重来，
# 否则 mkdir 永远失败，服务会静默不启动。
if [ -d "$LOCK" ] && [ ! -f "$LOCK/pid" ]; then
  log "stale lock without pid; removing"
  rm -rf "$LOCK"
fi
mkdir "$LOCK" 2>/dev/null || {
  rm -rf "$LOCK" 2>/dev/null
  mkdir "$LOCK" 2>/dev/null || {
    log "cannot create lock; exiting"
    exit 0
  }
}
echo $$ > "$LOCK/pid"

# PHONESAVER_ONCE=1：只做一次决策然后退出（测试/手动单次），退出时不自动还原。
RESTORE_ON_EXIT=1
if [ "$PHONESAVER_ONCE" = "1" ]; then
  RESTORE_ON_EXIT=0
fi

cleanup() {
  # 防重入：清理过程中再收到信号不再触发
  trap - EXIT HUP INT TERM
  if [ "$RESTORE_ON_EXIT" = "1" ] && saver_active; then
    log "exit: restoring before stop"
    stats_tick 0 1
    restore_all
  fi
  if [ "$(cat "$LOCK/pid" 2>/dev/null)" = "$$" ]; then
    rm -rf "$LOCK"
  fi
  rm -f "$CFG_STAMP" 2>/dev/null
  # 陷阱处理完必须退出，否则 shell 会回到主循环继续跑
  exit 0
}
trap cleanup EXIT HUP INT TERM

# ---------- 开机自愈：上次崩溃留下的状态先还原 ----------
# PHONESAVER_SKIP_HEAL=1：跳过自愈（测试钩子，模拟常驻服务的连续循环）
if saver_active && [ "$PHONESAVER_SKIP_HEAL" != "1" ]; then
  sp=$(sed -n '1p' "$STATE" 2>/dev/null)
  if [ "$sp" != "$$" ] && owner_alive_saver "$sp"; then
    log "state owned by live pid $sp, exiting (lock race)"
    exit 0
  fi
  log "stale state from previous run (pid $sp); restoring first"
  restore_all
fi

# ---------- 省电动作 ----------
# 下线最大的非 cpu0 集群里最多 2 个核（该集群至少留 1 个在线）
offline_top_cores() {
  best=""
  bestmax=0
  bestcpus=""
  for pol in $(policy_list); do
    case "$pol" in
      policy0) continue ;;
    esac
    pd="$SYS_ROOT/devices/system/cpu/cpufreq/$pol"
    ac=$(node_get "$pd/affected_cpus")
    case "$ac" in ''|*[!0-9\ ]*) continue ;; esac
    n=$(printf '%s' "$ac" | wc -w)
    [ "$n" -ge 2 ] 2>/dev/null || continue
    m=$(node_get "$pd/cpuinfo_max_freq")
    case "$m" in [0-9]*) ;; *) continue ;; esac
    if [ "$m" -gt "$bestmax" ] 2>/dev/null; then
      bestmax=$m
      best=$pol
      bestcpus=$ac
    fi
  done
  if [ -z "$best" ]; then
    log "core-off: no eligible cluster (need a multi-core non-policy0 cluster)"
    return 0
  fi
  cnt=0
  first=1
  for c in $bestcpus; do
    [ "$c" = "0" ] && continue
    if [ "$first" = "1" ]; then
      first=0
      continue
    fi
    [ "$cnt" -ge 2 ] && break
    onp="$SYS_ROOT/devices/system/cpu/cpu$c/online"
    on=$(node_get "$onp")
    [ "$on" = "0" ] && continue
    if backup_node "$onp" && write_node "$onp" "0"; then
      cnt=$((cnt + 1))
      log "offlined cpu$c (cluster $best)"
    fi
  done
  if [ "$cnt" = "0" ]; then
    log "core-off: nothing offlined"
  fi
  return 0
}

# ---------- governor 期望值 ----------
# 返回当前档位在该 policy 上应使用的 governor；空字符串表示不切换。
# 独立成函数，apply_level 与漂移检测共用，避免两处判断不一致。
expected_governor() {
  eg_lvl=$1
  eg_ag=$2
  eg_out=''
  case "$eg_lvl" in
    balanced)
      case " $eg_ag " in *" conservative "*) eg_out=conservative ;; esac
      ;;
    extreme)
      case " $eg_ag " in
        *" powersave "*) eg_out=powersave ;;
        *" conservative "*) eg_out=conservative ;;
      esac
      ;;
  esac
  printf '%s' "$eg_out"
}

# v2.8.0：识别厂商自管调度器。ColorOS/部分 ROM 会提供 uag、walt、scx，
# 并由 performance 服务在模块写入后改回；提前识别后直接进入“只降频”，
# 不再先切 conservative 再被覆盖，日志也不会出现误导性的 expected=conservative。
vendor_governors() {
  vg_list=$1
  vg_out=''
  for vg in scx walt uag; do
    case " $vg_list " in
      *" $vg "*) vg_out="$vg_out $vg" ;;
    esac
  done
  printf '%s' "$vg_out"
}

# v2.8.1：检测会接管 CPU 调度的外部性能服务（当前已知 Uperf）。
# 这类服务把 governor 切到 powersave 并持续改 scaling_min_freq；
# 模块再写 CPU 上限只会每轮被拦住或压得更低，日志/health 永远 limited。
# 识别到运行时跳过 CPU 限频，只保留 GPU 限频，并明确标记升级为外部接管。
detect_external_cpu() {
  dec_name=''
  case "${PHONESAVER_EXT_CPU:-}" in
    1) dec_name=uperf ;;
    '')
      if command -v pidof >/dev/null 2>&1; then
        if pidof uperf >/dev/null 2>&1; then
          dec_name=uperf
        fi
      fi
      # Uperf 模块开机启动比 late_start service 晚，第一轮可能还看不到进程；
      # 已启用且未标记 disable/remove 时提前按外部接管处理，避免开机先写一遍
      # CPU 限频、等 Uperf 起来再还原造成无意义的 clamped 日志。
      if [ -z "$dec_name" ] && [ -d /data/adb/modules/uperf ] \
        && [ ! -e /data/adb/modules/uperf/disable ] \
        && [ ! -e /data/adb/modules/uperf/remove ]; then
        dec_name=uperf
      fi
      # v2.8.5 修订：旧版在这里逐个 cat /proc/<pid>/comm（本机 ~900 个进程，
      # 每轮 900 次 fork）。激进档把 CPU 压到最低时单轮实测被拖到 30 秒以上，
      # 直接表现为「息屏进激进 / 亮屏回原档」都要等半分钟以上。
      # 改为一次性 grep 全部 comm（实测 63ms 对 1423ms），并缓存 60 秒，
      # 不再每个轮询周期重复扫描。
      if [ -z "$dec_name" ]; then
        dec_ts=$(now_mono_secs)
        case "$dec_ts" in ''|*[!0-9]*) dec_ts=0 ;; esac
        if [ -z "${EXT_SCAN_TS:-}" ] || [ "$dec_ts" -lt "$EXT_SCAN_TS" ] \
          || [ $(( dec_ts - EXT_SCAN_TS )) -ge 60 ]; then
          EXT_SCAN_TS=$dec_ts
          EXT_SCAN_VAL=''
          # PHONESAVER_PROC_ROOT 仅用于回归测试，真机保持 /proc。
          dec_proc=${PHONESAVER_PROC_ROOT:-/proc}
          if grep -q -x 'uperf' "$dec_proc"/[0-9]*/comm 2>/dev/null; then
            EXT_SCAN_VAL=uperf
          fi
        fi
        dec_name=${EXT_SCAN_VAL:-}
      fi
      ;;
  esac
  printf '%s' "$dec_name"
}

# 对全部 policy 应用某一档位（集群差异化：小核压更狠、大核留余量）
# 小核（cpuinfo_max_freq 最低的集群）跑的后台任务最多，压它收益最大；
# 大核（最高的集群）承担前台交互，留余量避免掉帧。极限档全部压到最低。
apply_level() {
  lvl=$1
  case "$lvl" in
    light) pl=90; pm=90; pb=95 ;;
    balanced) pl=65; pm=65; pb=75 ;;
    extreme) pl=0; pm=0; pb=0 ;;
    *) log "apply_level: bad level '$lvl'"; return 1 ;;
  esac
  TARGET0=''
  TARGET0_SET=''
  PAIRS=''
  CPU_FAIL=0
  APPLY_LIMITS=''
  STRICT_HITS=0
  STRICT_DETAIL=""
  # v2.8.6：本轮被 ROM 夹住的节点（desired != effective）统一收进 CLAMP_MSG，
  # 与上一轮完全相同就不重复写日志（Ace 3 Pro 上同一组夹值每轮都刷一遍）。
  CLAMP_MSG=''
  # v2.8.1：外部 CPU 调度器接管时本轮不计算/不写入 CPU 目标，直接进入 GPU 部分。
  cpu_pols=''
  if [ -n "$EXT_CPU" ]; then
    log "cpu: external controller $EXT_CPU active; skip CPU limiting (GPU only)"
  else
    cpu_pols=$(policy_list)
  fi
  # 先收集各集群 hwmax，分出 小核/中核/大核
  hm_min='' ; hm_max=0
  for pol in $cpu_pols; do
    hm=$(node_get "$SYS_ROOT/devices/system/cpu/cpufreq/$pol/cpuinfo_max_freq")
    case "$hm" in
      ''|*[!0-9]*) continue ;;
    esac
    if [ -z "$hm_min" ] || [ "$hm" -lt "$hm_min" ] 2>/dev/null; then hm_min=$hm; fi
    [ "$hm" -gt "$hm_max" ] 2>/dev/null && hm_max=$hm
  done
  for pol in $cpu_pols; do
    pd="$SYS_ROOT/devices/system/cpu/cpufreq/$pol"
    hm=$(node_get "$pd/cpuinfo_max_freq")
    pct=$pm
    case "$hm" in
      [0-9]*)
        if [ "$hm" = "$hm_min" ]; then
          pct=$pl
        elif [ "$hm" = "$hm_max" ]; then
          pct=$pb
        fi
        ;;
    esac
    if [ "$lvl" = "extreme" ]; then
      desired=$(pick_freq "$pd" 0)
    else
      desired=$(pick_freq "$pd" "$pct")
    fi
    if [ -z "$desired" ]; then
      log "skip $pol (no usable freq info)"
      continue
    fi
    case "$desired" in
      approx:*)
        desired=${desired#approx:}
        log "freq list missing for $pol, using approx target"
        ;;
    esac

    hwmin=$(node_get "$pd/cpuinfo_min_freq")
    cur_min=$(node_get "$pd/scaling_min_freq")
    cur_max=$(node_get "$pd/scaling_max_freq")

    # 先备份原始 max，再动 min / 调度器。否则 max 备份失败时，min 已经被
    # 压低、却没有 max 备份和 state 记录，会留下半套改动。
    if ! backup_node "$pd/scaling_max_freq"; then
      log "skip $pol (scaling_max_freq backup failed)"
      continue
    fi

    # extreme：先把 min 降到硬件最低，再压 max（避免 max 低于 min 被夹）
    if [ "$lvl" = "extreme" ]; then
      case "$hwmin" in
        [0-9]*)
          if [ -n "$cur_min" ] && [ "$cur_min" -gt "$hwmin" ] 2>/dev/null; then
            if backup_node "$pd/scaling_min_freq"; then
              write_node "$pd/scaling_min_freq" "$hwmin"
              cur_min=$(node_get "$pd/scaling_min_freq")
            fi
          fi
          ;;
      esac
    fi

    # 原始目标只受硬件下限约束。ROM 的 scaling_min_freq 是动态策略值，
    # 不能拿它覆盖 desired，否则 state 会随着 ROM 调整一路棘轮。
    case "$hwmin" in
      [0-9]*) [ "$desired" -lt "$hwmin" ] 2>/dev/null && desired=$hwmin ;;
    esac

    # 实际写入值：不高于当前 max（不改高 ROM 已经压低的限制），
    # 若目标低于当前 min，则写到 min；如果当前 max 已经低于 min，
    # 保持更低的 max，绝不为了“夹到 min”反而把频率抬高。
    eff=$desired
    case "$cur_max" in
      [0-9]*) [ "$cur_max" -lt "$eff" ] 2>/dev/null && eff=$cur_max ;;
    esac
    case "$cur_min" in
      [0-9]*)
        if [ "$eff" -lt "$cur_min" ] 2>/dev/null; then
          case "$cur_max" in
            [0-9]*)
              if [ "$cur_max" -lt "$cur_min" ] 2>/dev/null; then
                eff=$cur_max
              else
                eff=$cur_min
              fi
              ;;
            *) eff=$cur_min ;;
          esac
        fi
        ;;
    esac
    if [ "$eff" != "$desired" ]; then
      # 注意：命令替换会吃掉末尾换行，这里显式拼一个换行符（dash 的 read 不处理无换行的末行）
      CLAMP_MSG="${CLAMP_MSG}target $pol: desired=$desired effective=$eff (min=$cur_min max=$cur_max)
"
      APPLY_LIMITS="$APPLY_LIMITS $pol:$eff/$desired"
    fi

    # 调度器：仅 gov_switch=1 时才切换（v2.8.4 起默认开）。切换会改变 CPU
    # 升频节奏，重负载场景（游戏/相机）若觉得卡顿可把 gov_switch 改回 0。
    ag=$(node_get "$pd/scaling_available_governors")
    gov=""
    if [ "$CFG_GOV_SWITCH" = "1" ] && [ "$GOV_FALLBACK" != "1" ]; then
      # v2.8.0：厂商自管调度器（ColorOS 的 uag、WALT、scx）存在时直接只降频。
      vgs=$(vendor_governors "$ag")
      if [ -n "$vgs" ]; then
        GOV_FALLBACK=1
        vgs=$(printf '%s' "$vgs" | sed 's/^ *//')
        GOV_HEALTH="vendor:$vgs"
        mark_gov_fallback
        log "gov: vendor governor(s) $vgs present; frequency-only mode (no switch attempt)"
      else
        gov=$(expected_governor "$lvl" "$ag")
      fi
    fi
    if [ -n "$gov" ]; then
      cur_gov=$(node_get "$pd/scaling_governor")
      if [ "$cur_gov" != "$gov" ]; then
        if backup_node "$pd/scaling_governor"; then
          if write_node "$pd/scaling_governor" "$gov"; then
            gcheck=$(node_get "$pd/scaling_governor" | tr -d ' \t\r')
            [ "$gcheck" = "$gov" ] || log "gov not applied: $pol expected=$gov actual=$gcheck"
          fi
        fi
      fi
    fi

    # 记录原始目标；实际写入值可因 ROM 当前 min/max 低/高而不同。
    # 漂移检测拿 desired 比对，才能在 ROM 放宽限制后回到原始 balanced 目标。
    if ! write_node_chmod "$pd/scaling_max_freq" "$eff"; then
      log "cpu write failed: $pol (desired=$desired effective=$eff); rolling back CPU"
      CPU_FAIL=1
      break
    fi
    [ "$WNC_USED_CHMOD" = "1" ] && log "cpu $pol max=$eff (chmod fallback)"
    PAIRS="$PAIRS$pol $desired
"

    # walt hispeed：balanced/extreme 且该 policy 仍在用 walt 时同步压低。
    # 只降不升：部分机型原厂 hispeed 本来就低于目标频率（例如小核
    # 1.34GHz、目标 1.46GHz），无条件写 target 会把 hispeed 抬高，
    # 反而让调度更积极，违背省电目标。读不到当前值时不写。
    gnow=$(node_get "$pd/scaling_governor")
    if [ "$lvl" != "light" ] && [ "$gnow" = "walt" ] && [ -e "$pd/walt/hispeed_freq" ]; then
      hcur=$(node_get "$pd/walt/hispeed_freq" | tr -d ' \t\r')
      case "$hcur" in
        [0-9]*)
          if [ "$desired" -lt "$hcur" ] 2>/dev/null; then
            if backup_node "$pd/walt/hispeed_freq"; then
              write_node "$pd/walt/hispeed_freq" "$desired"
            fi
          fi
          ;;
      esac
    fi
  done

  # CPU 是整套写入：任一集群 max 写失败，就把本轮所有 CPU 备份还原，
  # 避免只改到一半的 min/调度器一直留到省电结束。
  if [ "$CPU_FAIL" = "1" ]; then
    log "cpu atomic rollback: 某集群写入失败，已回滚本轮 CPU 改动"
    restore_all
    return 1
  fi
  APPLY_SIG=$(config_signature)

  # GPU 纳入天平（gpu_save，默认开）：devfreq 标准接口限 GPU 最高频。
  # 轻度 90% / 均衡 70% / 激进压到最低档且把 min 下探。
  # 机型无关：循环处理 gpu_dev_list 发现的全部 GPU 设备（kgsl/mali/g3d/...
  # 一视同仁，手动 gpu_devices 指定的也在这里生效），PAIRS 键带设备名；
  # 一台都没有则记日志跳过，CPU 照常。
  # GPU_N 记录"发现的设备数"：开关关闭时也只探测不写入——
  # 供 decide_and_apply 判断 gpu_save 0->1 时需要补生效（无设备机型恒 0，
  # 永不误触发）。
  GPU_N=0
  if [ "$CFG_GPU_SAVE" != "1" ]; then
    for gdir in $(gpu_dev_list); do
      GPU_N=$((GPU_N + 1))
    done
  else
    # 原子化多 GPU 限频：先算全部目标并做备份，再逐个写入；
    # 任一写入失败则回滚本批次已成功写入的 GPU，保持“全部成功或全部不变”。
    GPU_TODO=''   # "gdir target" 逐行
    GPU_BACKED='' # 已备份的 gdir 逐行（供回滚）
    for gdir in $(gpu_dev_list); do
      [ -d "$gdir" ] || continue
      gname=${gdir%/}
      gname=${gname##*/}
      case "$lvl" in
        light) gpct=90 ;;
        balanced) gpct=70 ;;
        *) gpct=0 ;;
      esac
      gtarget=$(pick_gpu_freq "$gdir" "$gpct")
      if [ -z "$gtarget" ]; then
        log "gpu $gname: no usable freq info; skip"
        continue
      fi
      case "$gtarget" in
        approx:*)
          gtarget=${gtarget#approx:}
          log "gpu $gname freq list missing, using approx target"
          ;;
      esac
      # 先备份 max_freq；失败时绝不先动 min_freq，避免留下
      # “min 已下探、max 没备份”的半套改动。
      if ! backup_node "${gdir}max_freq"; then
        log "gpu $gname: max_freq backup failed, skip"
        continue
      fi
      # KGSL 伴生节点存在时一起备份；备份失败就不动它，max_freq 仍可单独限频。
      gkg=$(gpu_kgsl_node "$gdir")
      if [ -n "$gkg" ] && ! backup_node "$gkg"; then
        log "gpu $gname: max_gpuclk backup failed, companion skipped"
        gkg=''
      fi
      # extreme：max 备份完成后，再把 min 下探到最低可用档
      # （避免 max 低于 min 被夹）。
      if [ "$lvl" = "extreme" ]; then
        glow=$(pick_gpu_freq "$gdir" 0)
        gmin_cur=$(node_get "${gdir}min_freq")
        case "$glow" in
          [0-9]*)
            case "$gmin_cur" in
              [0-9]*)
                if [ "$gmin_cur" -gt "$glow" ] 2>/dev/null; then
                  if backup_node "${gdir}min_freq"; then
                    write_node "${gdir}min_freq" "$glow" || log "gpu $gname: min_freq write failed"
                  else
                    log "gpu $gname: min_freq backup failed, max will stay above current min"
                  fi
                fi
                ;;
            esac
            ;;
        esac
      fi
      gmin_now=$(node_get "${gdir}min_freq")
      gmax_now=$(node_get "${gdir}max_freq")
      gdesired=$gtarget
      # 原始目标只受当前 GPU 最低档约束；实际写入先保证不抬高当前 max，
      # 再处理 min 高于目标的情况。state 里保存 gdesired，不保存夹后的值。
      geff=$gdesired
      case "$gmax_now" in
        [0-9]*) [ "$gmax_now" -lt "$geff" ] 2>/dev/null && geff=$gmax_now ;;
      esac
      case "$gmin_now" in
        [0-9]*)
          if [ "$geff" -lt "$gmin_now" ] 2>/dev/null; then
            case "$gmax_now" in
              [0-9]*)
                if [ "$gmax_now" -lt "$gmin_now" ] 2>/dev/null; then
                  geff=$gmax_now
                else
                  geff=$gmin_now
                fi
                ;;
              *) geff=$gmin_now ;;
            esac
          fi
          ;;
      esac
      if [ "$geff" != "$gdesired" ]; then
        CLAMP_MSG="${CLAMP_MSG}gpu $gname: desired=$gdesired effective=$geff (min=$gmin_now max=$gmax_now)
"
        APPLY_LIMITS="$APPLY_LIMITS gpu:$gname:$geff/$gdesired"
      fi
      GPU_TODO="$GPU_TODO$gdir $gdesired $geff
"
      GPU_BACKED="$GPU_BACKED$gdir
"
    done
    # 逐个写入；失败则回滚（含 extreme 先写过的 min_freq）
    GPU_FAIL=0
    GPU_OK=0
    while IFS=' ' read -r gd gwant geff; do
      [ -n "$gd" ] || continue
      gname=${gd%/}
      gname=${gname##*/}
      if write_node_chmod "${gd}max_freq" "$geff"; then
        # KGSL 联动节点一起写：只写 devfreq 时，ColorOS 从 max_gpuclk
        # 回写会连带把 max_freq 抬回 903MHz。写失败不破坏 max_freq 限频，
        # 由 5 秒快速护栏继续补写。
        gkg=$(gpu_kgsl_node "$gd")
        if [ -n "$gkg" ]; then
          if ! write_node_chmod "$gkg" "$geff"; then
            log "gpu $gname: max_gpuclk write failed (max_freq applied)"
          fi
        fi
        gpu_lock_pair "$gd"
        PAIRS="${PAIRS}gpu:$gname $gwant
"
        [ "$WNC_USED_CHMOD" = "1" ] && log "gpu $gname max=$geff (chmod fallback)"
        GPU_OK=$((GPU_OK + 1))
      else
        GPU_FAIL=1
        log "gpu write failed: $gname (desired=$gwant effective=$geff)"
        break
      fi
    done <<EOF
$GPU_TODO
EOF
    if [ "$GPU_FAIL" = "1" ]; then
      # 回滚本批次：max_freq 与 min_freq 的备份都还原；还原成功的备份删除，
      # 失败的保留（状态文件还在，条件结束后的 restore_all 会再兜底一次）。
      for gdir in $GPU_BACKED; do
        for gnode in max_freq min_freq; do
          bf="$BK/$(esc_path "${gdir}${gnode}")"
          [ -f "$bf" ] || continue
          if restore_backup_file "$bf"; then
            rm -f "$bf"
          fi
        done
        gkg=$(gpu_kgsl_node "$gdir")
        if [ -n "$gkg" ]; then
          bf="$BK/$(esc_path "$gkg")"
          [ -f "$bf" ] || continue
          if restore_backup_file "$bf"; then
            rm -f "$bf"
          fi
        fi
      done
      # state 不得保留 gpu: 行：本批次未生效，否则 WebUI 显示"已限频"、
      # 漂移检测也会拿不存在的目标比对。
      PAIRS_NOGPU=''
      while IFS= read -r pl; do
        [ -n "$pl" ] || continue
        case "$pl" in
          gpu:*) continue ;;
        esac
        PAIRS_NOGPU="$PAIRS_NOGPU$pl
"
      done <<EOF
$PAIRS
EOF
      PAIRS=$PAIRS_NOGPU
      log "gpu atomic rollback: 某 GPU 写入失败，已回滚本批次 GPU 限频"
      GPU_N=0
    else
      GPU_N=$GPU_OK
      if [ "$GPU_N" = "0" ]; then
        log "gpu: no usable GPU devfreq device; skip"
      fi
    fi
  fi
  if [ "$lvl" = "extreme" ] && [ "$CFG_CORE_OFF" = "1" ]; then
    offline_top_cores
  fi
  if [ -n "$CLAMP_MSG" ] && [ "$CLAMP_MSG" != "$LOG_LAST_CLAMP" ]; then
    printf '%s' "$CLAMP_MSG" | while IFS= read -r cll; do
      [ -n "$cll" ] && log "$cll"
    done
  fi
  LOG_LAST_CLAMP=$CLAMP_MSG
  set_state "$lvl" "$PAIRS"
  if [ "$CFG_GPU_SAVE" = "1" ] && [ "${GPU_N:-0}" -gt 0 ] 2>/dev/null; then
    FAST_GPU_ACTIVE=1
  else
    FAST_GPU_ACTIVE=0
  fi
  # gpu_applied 打实际成功写入的 GPU 数（回滚时为 0），不再只打开关值
  log "applied level=$lvl core_off=$CFG_CORE_OFF gpu_save=$CFG_GPU_SAVE gpu_applied=${GPU_N:-0} temp=${BAT_TEMP:-NA}"
  health_write "$(health_state)"
  return 0
}

# ---------- 决策 ----------
# ---------- 定时档位（v2.8.4 夜间模式；v2.8.6 增加星期/节假日） ----------
# 日期字符串校验：YYYY-MM-DD（月 1-12，日 1-31）与 MM-DD。
sched_valid_date() {
  case "$1" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
    *) return 1 ;;
  esac
  svd_m=${1#????-}; svd_d=${svd_m#??-}; svd_m=${svd_m%%-*}
  svd_m=${svd_m#0}; [ -n "$svd_m" ] || svd_m=0
  svd_d=${svd_d#0}; [ -n "$svd_d" ] || svd_d=0
  [ "$svd_m" -ge 1 ] 2>/dev/null && [ "$svd_m" -le 12 ] 2>/dev/null \
    && [ "$svd_d" -ge 1 ] 2>/dev/null && [ "$svd_d" -le 31 ] 2>/dev/null
}
sched_valid_mmdd() {
  case "$1" in
    [0-9][0-9]-[0-9][0-9]) ;;
    *) return 1 ;;
  esac
  svm_m=${1%%-*}; svm_d=${1#*-}
  svm_m=${svm_m#0}; [ -n "$svm_m" ] || svm_m=0
  svm_d=${svm_d#0}; [ -n "$svm_d" ] || svm_d=0
  [ "$svm_m" -ge 1 ] 2>/dev/null && [ "$svm_m" -le 12 ] 2>/dev/null \
    && [ "$svm_d" -ge 1 ] 2>/dev/null && [ "$svm_d" -le 31 ] 2>/dev/null
}
# 纯算术把日期换算成 YYYYMMDD 整数，用于区间比较（不依赖外部 sort/date）。
sched_date_num() {
  sdn_y=${1%%-*}; sdn_r=${1#*-}; sdn_m=${sdn_r%%-*}; sdn_d=${sdn_r#*-}
  sdn_m=${sdn_m#0}; [ -n "$sdn_m" ] || sdn_m=0
  sdn_d=${sdn_d#0}; [ -n "$sdn_d" ] || sdn_d=0
  echo $(( sdn_y * 10000 + sdn_m * 100 + sdn_d ))
}
# 昨天日期（纯算术，跨月/跨年/闰年都正确；供跨午夜时段判定“窗口开始日”）。
sched_prev_date() {
  case "$1" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
    *) echo ""; return 1 ;;
  esac
  spd_y=${1%%-*}; spd_r=${1#*-}; spd_m=${spd_r%%-*}; spd_d=${spd_r#*-}
  spd_m=${spd_m#0}; spd_d=${spd_d#0}
  spd_d=$(( spd_d - 1 ))
  if [ "$spd_d" -lt 1 ]; then
    spd_m=$(( spd_m - 1 ))
    if [ "$spd_m" -lt 1 ]; then spd_m=12; spd_y=$(( spd_y - 1 )); fi
    case "$spd_m" in
      1|3|5|7|8|10|12) spd_d=31 ;;
      4|6|9|11) spd_d=30 ;;
      2)
        if [ $(( spd_y % 4 )) -eq 0 ] && { [ $(( spd_y % 100 )) -ne 0 ] || [ $(( spd_y % 400 )) -eq 0 ]; }; then
          spd_d=29
        else
          spd_d=28
        fi ;;
    esac
  fi
  printf '%04d-%02d-%02d\n' "$spd_y" "$spd_m" "$spd_d"
}
# 当前日期与星期（1=周一 … 7=周日）；测试可固定 PHONESAVER_TODAY / PHONESAVER_DOW。
sched_today_str() {
  case "${PHONESAVER_TODAY:-}" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) echo "$PHONESAVER_TODAY"; return 0 ;;
  esac
  sts_v=$(date +%F 2>/dev/null)
  case "$sts_v" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) echo "$sts_v" ;; *) echo "" ;; esac
}
sched_dow_num() {
  case "${PHONESAVER_DOW:-}" in
    [1-7]) echo "$PHONESAVER_DOW"; return 0 ;;
  esac
  if [ -n "${PHONESAVER_TODAY:-}" ] && sched_valid_date "$PHONESAVER_TODAY"; then
    sdn_v=$(date -d "$PHONESAVER_TODAY" +%u 2>/dev/null)
    case "$sdn_v" in [1-7]) echo "$sdn_v"; return 0 ;; esac
  fi
  sdn_v=$(date +%u 2>/dev/null)
  case "$sdn_v" in [1-7]) echo "$sdn_v" ;; *) echo 1 ;; esac
}
# 判断 $1=YYYY-MM-DD 是否命中节假日列表（支持 YYYY-MM-DD、MM-DD、YYYY-MM-DD~YYYY-MM-DD）。
sched_is_holiday() {
  sih_date=$1
  [ -n "$sih_date" ] || return 1
  [ -n "${CFG_SCHED_HOLIDAYS:-}" ] || return 1
  sih_dn=$(sched_date_num "$sih_date")
  sih_md=${sih_date#????-}
  sih_old_ifs=$IFS
  IFS=','
  for sih_tok in $CFG_SCHED_HOLIDAYS; do
    case "$sih_tok" in
      *~*)
        sih_a=${sih_tok%%~*}; sih_b=${sih_tok#*~}
        case "$sih_a" in [0-9]*-[0-9]*-[0-9]*) ;; *) continue ;; esac
        sih_an=$(sched_date_num "$sih_a"); sih_bn=$(sched_date_num "$sih_b")
        if [ "$sih_dn" -ge "$sih_an" ] 2>/dev/null && [ "$sih_dn" -le "$sih_bn" ] 2>/dev/null; then
          IFS=$sih_old_ifs; return 0
        fi
        ;;
      *)
        if [ "$sih_tok" = "$sih_date" ]; then IFS=$sih_old_ifs; return 0; fi
        case "$sih_tok" in
          [0-9][0-9]-[0-9][0-9])
            if [ "$sih_md" = "$sih_tok" ]; then IFS=$sih_old_ifs; return 0; fi ;;
        esac
        ;;
    esac
  done
  IFS=$sih_old_ifs
  return 1
}
# 把 HH:MM 转成当天分钟数；非法返回 1。
sched_hm_min() {
  sh_v=$1
  case "$sh_v" in
    [0-9]:[0-5][0-9]|[0-1][0-9]:[0-5][0-9]|2[0-3]:[0-5][0-9]) ;;
    *) return 1 ;;
  esac
  sh_h=${sh_v%%:*}
  sh_m=${sh_v#*:}
  sh_h=${sh_h#0}; [ -n "$sh_h" ] || sh_h=0
  sh_m=${sh_m#0}; [ -n "$sh_m" ] || sh_m=0
  echo $(( sh_h * 60 + sh_m ))
  return 0
}

# 当前分钟数：测试可用 PHONESAVER_NOW_MIN 固定或 PHONESAVER_NOW_FILE 动态读取；
# 否则取系统本地时间。
sched_now_min() {
  case "${PHONESAVER_NOW_MIN:-}" in
    ''|*[!0-9]*) ;;
    *) echo "$PHONESAVER_NOW_MIN"; return 0 ;;
  esac
  if [ -n "${PHONESAVER_NOW_FILE:-}" ] && [ -r "$PHONESAVER_NOW_FILE" ]; then
    nm_v=$(sed -n '1p' "$PHONESAVER_NOW_FILE" 2>/dev/null | tr -d ' \t\r')
    case "$nm_v" in
      ''|*[!0-9]*) ;;
      *) echo "$nm_v"; return 0 ;;
    esac
  fi
  sched_hm_min "$(date +%H:%M)"
}

# $1=start_min $2=end_min $3=now_min；在窗口内返回 0，不在返回 1。
# 支持跨午夜（start > end），起点=终点视为关闭。
sched_in_range() {
  [ "$1" != "$2" ] || return 1
  if [ "$1" -lt "$2" ]; then
    [ "$3" -ge "$1" ] && [ "$3" -lt "$2" ]
  else
    [ "$3" -ge "$1" ] || [ "$3" -lt "$2" ]
  fi
}

# v2.8.5 多时段定时评估（v2.8.6 起支持按星期运行日与跳过节假日）：
#   SCHED_HIT    当前分钟是否落在某个已启用时段内（且当天允许运行）
#   SCHED_ON     本轮是否切入定时档位（结合 sched_off_only 息屏门控后的结果）
#   SCHED_SLOT   命中的时段序号（1/2/3，重叠时低序号优先）
#   SCHED_SKIP   时间在窗口内、但被星期/节假日规则跳过的原因（如 holiday:1）
#   SCHED_RANGE / SCHED_TARGET / SCHED_PAUSE / SCHED_SCR / SCHED_START_MIN / SCHED_END_MIN
#   SCHED_SUMMARY 写入 health 供 WebUI / 排查使用
sched_eval() {
  SCHED_HIT=0; SCHED_ON=0; SCHED_SLOT=0; SCHED_RANGE=''; SCHED_TARGET=''
  SCHED_PAUSE=''; SCHED_SCR=''; SCHED_START_MIN=0; SCHED_END_MIN=0
  SCHED_SKIP=''; SCHED_SUMMARY='off'
  [ "${CFG_ENABLED:-1}" = "1" ] || return 0
  [ "${CFG_MODE:-always}" != "off" ] || return 0
  sn_now=$(sched_now_min) || return 0
  se_today=''; se_dow=''
  for se_i in 1 2 3; do
    case "$se_i" in
      1) se_en=$CFG_SCHED; se_s=$CFG_SCHED_START; se_e=$CFG_SCHED_END; se_l=$CFG_SCHED_LEVEL; se_days=$CFG_SCHED_DAYS ;;
      2) se_en=$CFG_SCHED2; se_s=$CFG_SCHED2_START; se_e=$CFG_SCHED2_END; se_l=$CFG_SCHED2_LEVEL; se_days=$CFG_SCHED2_DAYS ;;
      *) se_en=$CFG_SCHED3; se_s=$CFG_SCHED3_START; se_e=$CFG_SCHED3_END; se_l=$CFG_SCHED3_LEVEL; se_days=$CFG_SCHED3_DAYS ;;
    esac
    [ "$se_en" = "1" ] || continue
    se_sm=$(sched_hm_min "$se_s") || continue
    se_em=$(sched_hm_min "$se_e") || continue
    if sched_in_range "$se_sm" "$se_em" "$sn_now"; then
      # 星期 / 节假日门控：只在配置了限制时读取当天日期，默认全星期且不跳过时不增加额外进程。
      if [ "$se_days" != "127" ] || [ "$CFG_SCHED_SKIP_HOLIDAYS" = "1" ]; then
        [ -n "$se_today" ] || se_today=$(sched_today_str)
        [ -n "$se_dow" ] || se_dow=$(sched_dow_num)
        se_d=$se_today
        se_w=$se_dow
        # 跨午夜窗口的后半段（凌晨）归属窗口开始日（昨天）：与“23:00 开始的那一晚”语义一致。
        if [ "$se_sm" -gt "$se_em" ] && [ "$sn_now" -lt "$se_em" ]; then
          se_w=$((se_w - 1)); [ "$se_w" -lt 1 ] && se_w=7
          se_d=$(sched_prev_date "$se_d")
        fi
        se_ok=1
        if [ "$se_days" != "127" ]; then
          case "$se_days" in ''|*[!0-9]*) se_days=127 ;; esac
          if [ $(( se_days & (1 << (se_w - 1)) )) -eq 0 ]; then
            se_ok=0
            [ -z "$SCHED_SKIP" ] && SCHED_SKIP="weekday:$se_i"
          fi
        fi
        if [ "$se_ok" = "1" ] && [ "$CFG_SCHED_SKIP_HOLIDAYS" = "1" ]; then
          if sched_is_holiday "$se_d"; then
            se_ok=0
            [ -z "$SCHED_SKIP" ] && SCHED_SKIP="holiday:$se_i"
          fi
        fi
        [ "$se_ok" = "1" ] || continue
      fi
      SCHED_HIT=1
      SCHED_SLOT=$se_i
      SCHED_RANGE="$se_s-$se_e"
      SCHED_TARGET=$se_l
      SCHED_START_MIN=$se_sm
      SCHED_END_MIN=$se_em
      break
    fi
  done
  if [ "$SCHED_HIT" != "1" ]; then
    if [ "$CFG_SCHED" = "1" ] || [ "$CFG_SCHED2" = "1" ] || [ "$CFG_SCHED3" = "1" ]; then
      if [ -n "$SCHED_SKIP" ]; then
        SCHED_SUMMARY="idle (off-only=$CFG_SCHED_OFF_ONLY, skip:$SCHED_SKIP)"
      else
        SCHED_SUMMARY="idle (off-only=$CFG_SCHED_OFF_ONLY)"
      fi
    else
      SCHED_SUMMARY="off"
    fi
    return 0
  fi
  if [ "$CFG_SCHED_OFF_ONLY" = "1" ]; then
    read_screen
    SCHED_SCR=$?
    if [ "$SCHED_SCR" = "0" ]; then
      SCHED_ON=1
      SCHED_SUMMARY="slot$SCHED_SLOT $SCHED_RANGE $SCHED_TARGET active(screen-off)"
    elif [ "$SCHED_SCR" = "1" ]; then
      SCHED_PAUSE="screen-on"
      SCHED_SUMMARY="slot$SCHED_SLOT $SCHED_RANGE paused:screen-on"
    else
      SCHED_PAUSE="screen-unknown"
      SCHED_SUMMARY="slot$SCHED_SLOT $SCHED_RANGE paused:screen-unknown"
    fi
  else
    SCHED_ON=1
    SCHED_SUMMARY="slot$SCHED_SLOT $SCHED_RANGE $SCHED_TARGET active(always-in-window)"
  fi
  return 0
}

# 分段休眠中的定时守卫（仅定时窗口内运行）：每 ~10s 检查一次屏幕与窗口，
# 一旦亮屏（定时档生效中）或再息屏（亮屏暂停中）或离开窗口就提前结束休眠。
# 挂起 deep sleep 时 nanosleep 随系统挂起，不会额外唤醒 CPU。
sched_sleep_guard() {
  [ "${SCHED_WAKE_GUARD:-0}" = "1" ] || return 0
  # 直接复用 sched_eval 评估全部 3 个时段（含优先级与息屏门控）：
  # 只有切入状态（SCHED_ON）或命中状态（SCHED_HIT）真正翻转才唤醒主循环重算，
  # 未翻转时立即继续休眠，绝不空跑主循环、不额外耗电。
  sg_old_on=${SCHED_ON:-0}
  sg_old_hit=${SCHED_HIT:-0}
  sched_eval
  if [ "$SCHED_ON" != "$sg_old_on" ] || [ "$SCHED_HIT" != "$sg_old_hit" ]; then
    return 1
  fi
  return 0
}

decide_and_apply() {
  load_config
  # 记录本次已读取的 config 时间戳：休眠中靠内建 -nt 比较，config 一改立即醒来（不等满整个 poll）。
  [ -d "$MODDIR" ] && : > "$CFG_STAMP" 2>/dev/null
  FAST_GPU_ACTIVE=0
  log_config_diag
  EXT_CPU=$(detect_external_cpu)
  GOV_FALLBACK=0
  [ -f "$STATE" ] && grep -q '^GOVFALLBACK 1$' "$STATE" 2>/dev/null && GOV_FALLBACK=1
  [ "$GOV_FALLBACK" = "1" ] && [ -z "$GOV_HEALTH" ] && GOV_HEALTH="active"
  BAT_LEVEL=''
  BAT_TEMP=''
  BAT_CHARGING=0
  THERMAL_ON=0
  BOOST_ON=0
  APPLY_FLAGS=''
  SCHED_ON=0
  SCHED_HIT=0
  SCHED_SKIP=''
  SCHED_WAKE_GUARD=0
  SCHED_SUMMARY='off'
  LIM_DETAIL=''
  dreason=''
  active=0
  # 每轮都读一次电量/充电状态：除原有电量规则外，stats 的“本次充电后”也依赖
  # BAT_CHARGING 在充电开始时清零（纯 sysfs 读取，开销可忽略）。
  read_battery || true
  saver_active && active=1
  st_sig=$(sed -n 's/^APPLY //p' "$STATE" 2>/dev/null | head -n 1)
  cur_sig=$(config_signature)
  eff_level=$CFG_LEVEL

  if [ "$CFG_ENABLED" != "1" ] || [ "$CFG_MODE" = "off" ]; then
    if [ "$active" = "1" ]; then
      log "disabled or mode=off: restoring"
      stats_tick 0 1
      restore_all
    fi
    return 0
  fi

  should=0
  case "$CFG_MODE" in
    always)
      should=1
      dreason="mode=always -> save"
      ;;
    battery)
      if [ -n "$BAT_LEVEL" ]; then
        if [ "$BAT_CHARGING" = "1" ]; then
          should=0
          dreason="battery=$BAT_LEVEL charging -> restore"
        elif [ "$BAT_LEVEL" -le "$CFG_THRESHOLD" ]; then
          should=1
          dreason="battery=$BAT_LEVEL <= threshold=$CFG_THRESHOLD -> save"
        elif [ "$BAT_LEVEL" -ge $((CFG_THRESHOLD + 5)) ]; then
          should=0
          dreason="battery=$BAT_LEVEL >= threshold+5=$((CFG_THRESHOLD + 5)) -> restore"
        else
          should=$active
          dreason="battery=$BAT_LEVEL in band -> keep (active=$active)"
        fi
        # 低电量自动加深（batt_boost，默认开）：电量 <=15% 升一档，
        # >=20% 恢复（滞回），充电时不生效
        if [ "$CFG_BATT_BOOST" = "1" ] && [ "$BAT_CHARGING" = "0" ]; then
          cur_boost=0
          grep -q '^flags.*batt' "$STATE" 2>/dev/null && cur_boost=1
          if [ "$BAT_LEVEL" -le 15 ]; then
            nboost=1
          elif [ "$BAT_LEVEL" -ge 20 ]; then
            nboost=0
          else
            nboost=$cur_boost
          fi
          if [ "$nboost" = "1" ]; then
            eff_level=$(escalate "$eff_level")
            BOOST_ON=1
            dreason="battery=$BAT_LEVEL <= 15 -> boost to $eff_level"
          fi
        fi
      else
        should=$active
        dreason="battery unreadable -> keep (active=$active)"
      fi
      ;;
  esac

  # 多时段定时：设定时间段内（默认要求息屏）强制省电并切指定档位，离开时段或亮屏即回原规则。
  sched_eval
  if [ "$SCHED_ON" = "1" ]; then
    should=1
    eff_level=$SCHED_TARGET
    if [ "$CFG_SCHED_OFF_ONLY" = "1" ]; then
      dreason="schedule $SCHED_RANGE -> $eff_level (slot$SCHED_SLOT, screen-off)"
      SCHED_WAKE_GUARD=1
    else
      dreason="schedule $SCHED_RANGE -> $eff_level"
      SCHED_WAKE_GUARD=0
    fi
  elif [ "$SCHED_HIT" = "1" ]; then
    # 时段内但亮屏暂停：不覆盖原模式的 should/eff_level（例如 always 下用回原档位 level）。
    [ -n "$SCHED_PAUSE" ] && dreason="$dreason (slot$SCHED_SLOT paused: $SCHED_PAUSE)"
    if [ "$CFG_SCHED_OFF_ONLY" = "1" ]; then SCHED_WAKE_GUARD=1; else SCHED_WAKE_GUARD=0; fi
  fi
  # v2.8.7：只有当前确实处于定时窗口内（生效或亮屏暂停）才开启 10 秒守卫。
  # 窗口外不再全天每 5 秒空转检查；进入下一个时段由主循环按 poll 节奏触发。

  # 息屏省电（可选开关）：亮屏规则之外，息屏时也应用省电（无视电量与充电）
  if [ "$should" = "0" ] && [ "$CFG_SCREEN_OFF_SAVE" = "1" ]; then
    if [ -n "$SCHED_SCR" ]; then
      sc=$SCHED_SCR
    else
      read_screen
      sc=$?
    fi
    if [ "$sc" = "0" ]; then
      should=1
      dreason="$dreason; screen off -> save (screen_off_save)"
    elif [ "$sc" = "2" ]; then
      dreason="$dreason; screen state unknown -> battery rule only"
    fi
  fi

  # 高温保护（thermal_boost，默认开）：电池温度 >=45C 时自动切到激进档
  # 压频护电池，降到 <43C 才恢复（滞回）。排除名单应用前台时不生效。
  if [ "$CFG_THERMAL" = "1" ]; then
    read_temp
    case "$BAT_TEMP" in
      [0-9]*)
        if [ "$BAT_TEMP" -ge 450 ]; then
          should=1
          eff_level=extreme
          THERMAL_ON=1
          dreason="thermal ${BAT_TEMP} >= 450 -> extreme boost"
        elif [ "$BAT_TEMP" -ge 430 ] && [ "$(saver_level)" = "extreme" ]; then
          should=1
          eff_level=extreme
          THERMAL_ON=1
          dreason="thermal ${BAT_TEMP} in band -> keep extreme"
        fi
        ;;
    esac
  fi
  # v2.8.5：一轮只汇总一条最终原因写一次日志。旧版先写 mode=... 再写 schedule ...
  # 两条交替不同导致 log_reason 去重失效，7 Pro 夜间 500 行日志全被这两行刷满。
  [ -n "$dreason" ] && log_reason "$dreason"

  # 状态标志行（供 WebUI 显示 高温/低电量 标签）
  APPLY_FLAGS='flags'
  [ "$THERMAL_ON" = "1" ] && APPLY_FLAGS="$APPLY_FLAGS thermal"
  [ "$BOOST_ON" = "1" ] && APPLY_FLAGS="$APPLY_FLAGS batt"
  [ "$SCHED_ON" = "1" ] && APPLY_FLAGS="$APPLY_FLAGS sched"
  [ "$APPLY_FLAGS" = "flags" ] && APPLY_FLAGS=''

  # 前台排除名单：排除名单里的 App 在前台时绝不应用省电；
  # 若当前已处于省电状态则立即还原，保证满性能（游戏/重负载应用友好）。
  # 例外：高温保护（thermal_boost）优先于排除名单——护电池是硬约束，
  # 游戏白名单不能在 45C+ 时把降频也一起挡掉。
  # 排除名单为空时，不调用 dumpsys activity：省掉每轮一次 binder 查询。
  if [ "$should" = "1" ] && [ -n "$CFG_EXCLUDE" ]; then
    fg=$(get_foreground_package)
    if [ -n "$fg" ] && is_excluded "$fg"; then
      if [ "$THERMAL_ON" = "1" ]; then
        log "foreground $fg excluded, but thermal boost wins; keep saving"
      else
        log "foreground $fg excluded; skip save"
        if [ "$active" = "1" ]; then
          log "excluded app in foreground; restoring for full performance"
          stats_tick 0 1
          restore_all
        fi
        return 0
      fi
    fi
  fi

  if [ "$should" = "1" ]; then
    stats_tick 1 "$active"
    # 省电中改 gpu_save 开关：GPU 需要立即对齐，走整体重套用（CPU 目标不变）。
    # 0->1：state 里曾发现过 GPU 设备（GPUN>=1）但现在没有 gpu: 行 -> 补生效；
    # 1->0：state 里有 gpu: 行 -> 立即还原。没发现过设备（GPUN=0）不触发，
    # 避免无 GPU 机型每轮空转重套用。
    gpu_mismatch=0
    st_gpun=$(sed -n 's/^GPUN //p' "$STATE" 2>/dev/null | head -n 1)
    case "$st_gpun" in
      ''|*[!0-9]*) st_gpun='' ;;
    esac
    case "$CFG_GPU_SAVE" in
      0)
        if grep -q '^gpu:' "$STATE" 2>/dev/null; then
          gpu_mismatch=1
        fi
        ;;
      1)
        if [ -n "$st_gpun" ] && [ "$st_gpun" -ge 1 ] 2>/dev/null \
          && ! grep -q '^gpu:' "$STATE" 2>/dev/null; then
          gpu_mismatch=1
        fi
        ;;
    esac
    st_ext=$(sed -n 's/^EXTCPU //p' "$STATE" 2>/dev/null | head -n 1)
    ext_mismatch=0
    if [ "$st_ext" != "$EXT_CPU" ]; then
      ext_mismatch=1
    fi
    if [ "$active" = "0" ]; then
      apply_level "$eff_level"
    elif [ "$(saver_level)" != "$eff_level" ] || [ "$gpu_mismatch" = "1" ] \
      || [ "$st_sig" != "$cur_sig" ] || [ "$ext_mismatch" = "1" ]; then
      if [ "$st_sig" != "$cur_sig" ]; then
        # 只有 gov_switch 位变化才重置 GOV_FALLBACK（st_sig/cur_sig 第 2 段是 gov_switch）
        st_govbit=${st_sig#*|}; st_govbit=${st_govbit%%|*}
        cur_govbit=${cur_sig#*|}; cur_govbit=${cur_govbit%%|*}
        if [ "$st_govbit" != "$cur_govbit" ]; then
          GOV_FALLBACK=0
          GOV_HEALTH=""
        fi
        log "apply config changed; re-applying from originals"
      elif [ "$ext_mismatch" = "1" ]; then
        GOV_FALLBACK=0
        GOV_HEALTH=""
        log "external cpu controller changed (was=${st_ext:-none} now=${EXT_CPU:-none}); re-applying from originals"
      elif [ "$(saver_level)" != "$eff_level" ]; then
        log "level changed $(saver_level) -> $eff_level; re-applying from originals"
      else
        log "config changed; re-applying from originals"
      fi
      restore_keep
      apply_level "$eff_level"
    else
      # 全量漂移检测：默认只记日志；drift_repair=1 时对“被 ROM 抬高”的
      # max_freq 做补写。只补高不补低——系统已经压得更低时不反向抬高，
      # 避免和省电目标/温控打架。
      set -- $(tail -n +3 "$STATE" 2>/dev/null)
      dmsg=''
      dstrict=''
      dkey=''
      dkey_cpu=''
      dkey_gpu=''
      dkey_gov=''
      dguard=''
      drepaired=''
      dclamped=''
      dblocked=''
      dlim=''
      GUARD_HEALTH=''
      while [ $# -ge 2 ]; do
        dpol=$1
        dtgt=$2
        shift 2
        case "$dtgt" in
          ''|*[!0-9]*) continue ;;
        esac
        case "$dpol" in
          policy[0-9]*)
            dp="$SYS_ROOT/devices/system/cpu/cpufreq/$dpol/scaling_max_freq"
            dmin=$(node_get "$SYS_ROOT/devices/system/cpu/cpufreq/$dpol/scaling_min_freq" 2>/dev/null | tr -d ' \t\r')
            dcur=$(node_get "$dp" 2>/dev/null | tr -d ' \t\r')
            ;;
          gpu:*)
            gdev=${dpol#gpu:}
            gdp="$SYS_ROOT/class/devfreq/$gdev/"
            if [ ! -r "${gdp}max_freq" ]; then
              continue
            fi
            dp="${gdp}max_freq"
            dcur=$(node_get "$dp" 2>/dev/null | tr -d ' \t\r')
            dmin=$(node_get "${gdp}min_freq" 2>/dev/null | tr -d ' \t\r')
            ;;
          *) continue ;;
        esac
        case "$dcur" in
          ''|*[!0-9]*) continue ;;
        esac
        if [ "$dcur" = "$dtgt" ]; then
          guard_clear "$dpol"
          continue
        fi
        if [ "$dcur" -gt "$dtgt" ] 2>/dev/null; then
          # ROM 把上限抬高了：先检查是否被当前 min 顶住。
          case "$dmin" in
            [0-9]*)
              if [ "$dtgt" -lt "$dmin" ] 2>/dev/null; then
                # 目标低于当前 min，已经不可达。
                guard_forget "$dpol"
                # v2.8.5 修复：如果当前 max 已经等于 min（上限早已压到 ROM 允许的最低点，
                # 如 Ace 3 Pro 定时档下 policy0 max=min=672000），这不是“模块被绕过”，
                # 不再计 cpu:limit 漂移和 blocked（旧版每 30 分钟刷 drift: sustained cpu:limit
                # 且把 health 误标为 limited）；只作为下限提示记到 dlim 供 health 展示。
                if [ "$dcur" = "$dmin" ]; then
                  case "$dpol" in
                    gpu:*) ;;
                    *) dlim="$dlim $dpol:min=$dmin>target=$dtgt;" ;;
                  esac
                  continue
                fi
                case "$dpol" in
                  gpu:*) dkey_gpu="gpu:limit" ;;
                  *) dkey_cpu="cpu:limit" ;;
                esac
                if [ "$CFG_DRIFT_REPAIR" = "1" ]; then
                  if [ "$dcur" -gt "$dmin" ] 2>/dev/null; then
                    if repair_node "$dp" "$dmin"; then
                      case "$dpol" in
                        gpu:*) gpu_lock_pair "$gdp" ;;
                      esac
                      dclamped="$dclamped $dpol:$dtgt->$dmin(min);"
                    else
                      dblocked="$dblocked $dpol:target=$dtgt<min=$dmin;"
                    fi
                  else
                    dblocked="$dblocked $dpol:target=$dtgt<min=$dmin(max=$dcur);"
                  fi
                else
                  dblocked="$dblocked $dpol:target=$dtgt<min=$dmin;"
                fi
                continue
              fi
              ;;
          esac
          # 正常“被抬高”的补写。v2.8.0 对同一节点做护栏退避：
          # 连续修复达到 10 次/20 次后，分别降为每 2 轮/4 轮补写一次，
          # 避免和厂商 performance 服务每 60~80 秒互抢；仍会在窗口内重新限住。
          case "$dpol" in
            gpu:*) dkey_gpu="gpu:limit" ;;
            *) dkey_cpu="cpu:limit" ;;
          esac
          if [ "$CFG_DRIFT_REPAIR" = "1" ]; then
            if guard_should_repair "$dpol"; then
              if repair_node "$dp" "$dtgt"; then
                guard_record "$dpol"
                case "$dpol" in
                  gpu:*) gpu_lock_pair "$gdp" ;;
                esac
                drepaired="$drepaired $dpol:$dcur->$dtgt"
              else
                guard_record "$dpol"
                dblocked="$dblocked $dpol:$dcur->$dtgt;"
              fi
            else
              dguard="$dguard $dpol"
            fi
          else
            dmsg="$dmsg $dpol max=$dcur target=$dtgt;"
          fi
        else
          # ROM/温控压得比目标更低：保持，不反向抬高。
          # v2.8.1：这种情况不是模块被绕过，只是 ROM 更严格，不再写进/出
          # drift 日志刷屏，只累计到 health 的 STRICT 摘要供 WebUI 展示。
          guard_forget "$dpol"
          dstrict="$dstrict $dpol:max=$dcur<target=$dtgt;"
        fi
      done
      # governor 漂移：部分 ROM 的 walt/性能服务会在模块写入后改回去。
      # v2.8.0 先识别厂商自管调度器（uag/walt/scx），有就本会话只降频；
      # 没有厂商调度器时再按“检测到覆盖后回退”处理，避免误导性重试日志。
      if [ -z "$EXT_CPU" ] && [ "$CFG_GOV_SWITCH" = "1" ] && [ "$eff_level" != "light" ] && [ "$GOV_FALLBACK" != "1" ]; then
        gfound=0
        for gpol in $(policy_list); do
          gpd="$SYS_ROOT/devices/system/cpu/cpufreq/$gpol"
          gag=$(node_get "$gpd/scaling_available_governors")
          vgs=$(vendor_governors "$gag")
          vgs=$(printf '%s' "$vgs" | sed 's/^ *//')
          if [ -n "$vgs" ]; then
            GOV_FALLBACK=1
            GOV_HEALTH="vendor:$vgs"
            mark_gov_fallback
            log "gov: vendor governor(s) $vgs present; frequency-only mode (no switch attempt)"
            dmsg="$dmsg gov:vendor=$vgs;"
            dkey_gov="$dkey_gov gov:fallback"
            gfound=1
            break
          fi
          gegov=$(expected_governor "$eff_level" "$gag")
          [ -n "$gegov" ] || continue
          gcur=$(node_get "$gpd/scaling_governor" | tr -d ' \t\r')
          if [ "$gcur" != "$gegov" ]; then
            # 这里只是检测到 ROM 覆盖，并没有写入；不要写成 "walt->conservative"。
            dmsg="$dmsg gov:$gpol=$gcur expected=$gegov;"
            dkey_gov="gov:fallback"
            GOV_HEALTH=${GOV_HEALTH:-override:$gcur}
            gfound=1
          fi
        done
        if [ "$gfound" = "1" ]; then
          GOV_FALLBACK=1
          mark_gov_fallback
          [ -n "$GOV_HEALTH" ] || GOV_HEALTH="override"
          log "gov: ROM override detected; frequency-only mode for this session (no repeated retry)"
          dmsg="$dmsg gov-fallback;"
          dkey_gov="$dkey_gov gov:fallback"
        fi
      fi
      if [ -n "$dstrict" ]; then
        STRICT_HITS=$((STRICT_HITS + 1))
        STRICT_DETAIL=$(printf '%s' "${dstrict%;}" | sed 's/^ //')
      else
        STRICT_HITS=0
        STRICT_DETAIL=""
      fi
      [ -n "$drepaired" ] && dmsg="$dmsg repaired:${drepaired%;};"
      [ -n "$dclamped" ] && dmsg="$dmsg clamped:${dclamped%;};"
      [ -n "$dblocked" ] && dmsg="$dmsg blocked:${dblocked%;};"
      [ -n "$dguard" ] && dmsg="$dmsg guarded:$dguard;"
      # dlim 是“已压到 ROM 下限、目标受 ROM min 约束”的提示信息，不进 drift 日志、不改 dkey，
      # 仅在 health 的 LIMIT_DETAIL 中展示，避免触发 health limited 与 drift 刷屏。
      [ -n "$dlim" ] && LIM_DETAIL=$(printf '%s' "${dlim%;}" | sed 's/^ //') || LIM_DETAIL=""
      # v2.8.0：日志聚合键只取“主条件”，避免 7 Pro 的 policy0 min 抖动、
      # Ace 的 GPU 每轮回写把同一个问题拆成多条。CPU 上限优先，其次 GPU，
      # 最后才用纯 governor；详情仍然完整保留在 dmsg 与 health。
      if [ -n "$dkey_cpu" ]; then
        dkey=$dkey_cpu
      elif [ -n "$dkey_gpu" ]; then
        dkey=$dkey_gpu
      else
        dkey=$dkey_gov
      fi
      dkey=$(printf '%s' "$dkey" | sed 's/^ *//;s/ *$//')
      if [ -n "$dmsg" ]; then
        log_drift "$dmsg" "$dkey"
      else
        log_drift "" ""
        APPLY_LIMITS=""
      fi
      health_write "$(health_state)"
    fi
  elif [ "$active" = "1" ]; then
    log "save conditions ended: restoring"
    stats_tick 0 1
    restore_all
  fi

  # 稳态 active 不重套用时，apply_level 未被调用，但 GPU 目标仍有效；
  # 打开快速护栏，在分段休眠里补写 ColorOS 在轮询间隙抬高的节点。
  if [ "$active" = "1" ] && [ "$CFG_GPU_SAVE" = "1" ] \
    && grep -q '^gpu:' "$STATE" 2>/dev/null; then
    FAST_GPU_ACTIVE=1
  fi

  # 自适应轮询：空闲（未激活）且电量远离阈值时拉长间隔，减少自身唤醒耗电；
  # 靠近阈值、已激活、电量不可读时用正常间隔，保证响应速度。
  # 开了息屏省电时不拉伸：息屏后必须按 poll 节奏尽快进入省电，
  # 拉到 3 倍会让息屏省电最多延迟 3 倍才生效。
  NEXT_SLEEP=$CFG_POLL
  if [ "$should" = "0" ] && [ "$active" = "0" ] \
    && [ "$CFG_SCREEN_OFF_SAVE" != "1" ] && [ -n "$BAT_LEVEL" ] \
    && [ "${SCHED_HIT:-0}" != "1" ] \
    && [ "${CFG_SCHED:-0}" != "1" ] && [ "${CFG_SCHED2:-0}" != "1" ] && [ "${CFG_SCHED3:-0}" != "1" ]; then
    if [ "$BAT_LEVEL" -ge $((CFG_THRESHOLD + 15)) ] 2>/dev/null; then
      NEXT_SLEEP=$(( CFG_POLL * 3 ))
      [ "$NEXT_SLEEP" -gt 3600 ] && NEXT_SLEEP=3600
    fi
  fi
  log_adaptive "adaptive sleep=$NEXT_SLEEP"
  # 周期性截断日志：原来只在启动时 trim，长期运行日志会一直涨
  trim_log
  return 0
}

# 分段 sleep：按时段守卫/GPU 护栏的实际需要选择片长，既保证响应又减少唤醒。
# 定时窗口内 10 秒一段（亮屏/息屏切换 10 秒内响应）；仅 GPU 护栏时 15 秒一段；
# 其余空闲 15 秒一段（停止信号 15 秒内触发还原）。挂起深睡时 nanosleep 随系统挂起。
# 读取包含深睡挂起时间的单调秒数（/proc/uptime 对应 CLOCK_BOOTTIME，不受手动改时钟影响）。
# 纯 shell 内建 read，不 fork 子进程；读取异常回退 date +%s。
now_mono_secs() {
  ns_v=''
  IFS='.' read -r ns_v ns_rest < /proc/uptime 2>/dev/null || true
  case "$ns_v" in
    ''|*[!0-9]*) date +%s 2>/dev/null ;;
    *) printf '%s\n' "$ns_v" ;;
  esac
}

sleep_chunked() {
  st_total=$1
  case "$st_total" in ''|*[!0-9]*) st_total=55 ;; esac
  st_slice=${PHONESAVER_SLICE_MAX:-}
  if [ -z "$st_slice" ]; then
    if [ "${SCHED_WAKE_GUARD:-0}" = "1" ]; then
      st_slice=10
    else
      # 无时段守卫时：有 GPU 护栏或空闲都降到 15 秒一段，避免全天 5 秒空醒。
      st_slice=15
    fi
  fi
  case "$st_slice" in ''|*[!0-9]*) st_slice=15 ;; esac
  [ "$st_slice" -ge 1 ] 2>/dev/null || st_slice=1
  [ "$st_slice" -le 30 ] 2>/dev/null || st_slice=30
  st_start=$(now_mono_secs)
  case "$st_start" in ''|*[!0-9]*) st_start=0 ;; esac
  st_last_guard=$st_start
  st_guard_ivl=8
  while true; do
    # config 修改后立即提前结束休眠（内建 -nt，零外部进程开销；不持唤醒锁不影响深睡）。
    if [ -r "$MODDIR/config" ] && [ "$MODDIR/config" -nt "$CFG_STAMP" ]; then
      return 0
    fi
    st_now=$(now_mono_secs)
    case "$st_now" in ''|*[!0-9]*) st_now=$st_start ;; esac
    st_done=$(( st_now - st_start ))
    # 用含挂起时间的 /proc/uptime 计算已过去墙钟时间：深睡醒来一旦超过应睡时长立即结束，
    # 不再按“累计清醒时长”补睡，避免定时结束/配置生效在深睡后被拖延十几分钟。
    [ "$st_done" -ge "$st_total" ] && break
    st_rem=$(( st_total - st_done ))
    st_chunk=$st_rem
    [ "$st_chunk" -gt "$st_slice" ] && st_chunk=$st_slice
    sleep "$st_chunk" 2>/dev/null || return 0
    # 手机处于活跃省电且已锁定 GPU 时，顺带补写被 ROM 抬高的 GPU 上限；
    # 定时窗口内每段 10 秒、仅 GPU 护栏时每段 15 秒，不再额外增加 5 秒唤醒。
    [ "$FAST_GPU_ACTIVE" = "1" ] && gpu_fast_guard
    # 仅在定时窗口内做屏幕/时段复检；窗口外由主循环按 poll 节奏重算。
    if [ "${SCHED_WAKE_GUARD:-0}" = "1" ]; then
      st_now_g=$(now_mono_secs)
      case "$st_now_g" in ''|*[!0-9]*) st_now_g=$st_last_guard ;; esac
      if [ $(( st_now_g - st_last_guard )) -ge "$st_guard_ivl" ]; then
        st_last_guard=$st_now_g
        if ! sched_sleep_guard; then
          return 0
        fi
      fi
    fi
  done
  return 0
}

# ---------- 主循环 ----------
load_config
SCHED_DESC=off
SD_PARTS=''
if [ "$CFG_SCHED" = "1" ]; then SD_PARTS="$CFG_SCHED_START-$CFG_SCHED_END:$CFG_SCHED_LEVEL"; fi
if [ "$CFG_SCHED2" = "1" ]; then [ -n "$SD_PARTS" ] && SD_PARTS="$SD_PARTS,"; SD_PARTS="$SD_PARTS$CFG_SCHED2_START-$CFG_SCHED2_END:$CFG_SCHED2_LEVEL"; fi
if [ "$CFG_SCHED3" = "1" ]; then [ -n "$SD_PARTS" ] && SD_PARTS="$SD_PARTS,"; SD_PARTS="$SD_PARTS$CFG_SCHED3_START-$CFG_SCHED3_END:$CFG_SCHED3_LEVEL"; fi
if [ -n "$SD_PARTS" ]; then
  if [ "$CFG_SCHED_OFF_ONLY" = "1" ]; then SD_GATE="off"; else SD_GATE="any"; fi
  SCHED_DESC="$SD_PARTS@$SD_GATE"
fi
log "config: mode=$CFG_MODE level=$CFG_LEVEL threshold=$CFG_THRESHOLD thermal=$CFG_THERMAL batt_boost=$CFG_BATT_BOOST screen_off_save=$CFG_SCREEN_OFF_SAVE gov_switch=$CFG_GOV_SWITCH drift_repair=$CFG_DRIFT_REPAIR gpu_save=$CFG_GPU_SAVE gpu_devices=[${CFG_GPU_DEVICES:-auto}] exclude=[${CFG_EXCLUDE:-none}] sched=[$SCHED_DESC]"
log_config_diag
# 回归/自检钩子：只跑一次 GPU 快速护栏后退出，不进入主循环。
if [ "${PHONESAVER_FAST_TICK_ONCE:-0}" = "1" ]; then
  FAST_GPU_ACTIVE=0
  if [ "$CFG_GPU_SAVE" = "1" ] && grep -q '^gpu:' "$STATE" 2>/dev/null; then
    FAST_GPU_ACTIVE=1
  fi
  gpu_fast_guard
  exit 0
fi
NEXT_SLEEP=$CFG_POLL
while [ ! -e "$MODDIR/disable" ] && [ ! -e "$MODDIR/remove" ]; do
  decide_and_apply
  conflict_check
  if [ "$PHONESAVER_ONCE" = "1" ]; then
    break
  fi
  sleep_chunked "$NEXT_SLEEP"
done
log "service loop ended"
exit 0
