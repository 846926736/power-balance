#!/system/bin/sh
# conflict_scan.sh — 冲突模块检测（安装向导 / service.sh / WebUI 共用同一份规则）
# 模块作者：酷安：一颗初心
#
# 用法：
#   sh conflict_scan.sh                  扫描 /data/adb/modules 与 modules_update
#   sh conflict_scan.sh --remove <id>    标记删除：管理器在下次重启时移除该模块
#   sh conflict_scan.sh --disable <id>   标记禁用：下次重启起不再加载
#   sh conflict_scan.sh --enable <id>    取消禁用标记
#   sh conflict_scan.sh --unremove <id>  取消删除标记（重启前有效）
#
# 扫描输出（每行一条）：
#   CONFLICT<TAB>级别<TAB>id<TAB>状态<TAB>名称<TAB>版本<TAB>原因   供 WebUI 解析
#   TEXT 级别 id | 名称 版本 | 状态 | 原因                        供安装向导直接打印
#   LOGTXT id (名称 版本) [级别]                                  供 service.sh 写日志
#   HIGH_IDS id id ...      高风险且仍在生效的模块
#   N_HIGH / N_MED / N_OFF  生效的高风险 / 需留意 / 已禁用或待删除的数量
# 级别：high = 已知会接管 CPU/GPU 调度；medium = 名称或说明涉及频率/调度，需留意。
# 状态：active 生效中；disabled 已标记禁用；removing 已标记删除。
# 退出码：扫描恒为 0；操作成功 0，参数或目标无效 1，目标不是冲突模块 3。
# 本脚本只读取 module.prop 与标记文件，不修改任何频率节点。
# v2.8.4：爱玩机工具箱（WorkSettingPro）只在真正会改频率时才提示，
#         判定见 wsp_sched_check；应用数据目录可用 PHONESAVER_WSP_DATA 改到沙箱。

MODDIR=${PHONESAVER_MODDIR:-${0%/*}}
ROOT=${PHONESAVER_MODULES_ROOT:-/data/adb/modules}
UPDATE_ROOT=${PHONESAVER_MODULES_UPDATE_ROOT:-/data/adb/modules_update}
SELF_ID=$(sed -n 's/^id=//p' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | tr -d ' \r')
[ -n "$SELF_ID" ] || SELF_ID=power-balance

NL='
'
TAB=$(printf '\t')
SO1=$(printf '\001')

SEEN=''
OUT_TAB=''
OUT_TEXT=''
OUT_LOG=''
HIGH_IDS=''
N_HIGH=0
N_MED=0
N_OFF=0

prop_get() {
  # $1 = module.prop 路径，$2 = 键名；只读文件，不起子进程
  pg_file=$1
  pg_key=$2
  [ -r "$pg_file" ] || return 0
  while IFS= read -r pg_line || [ -n "$pg_line" ]; do
    case "$pg_line" in
      "$pg_key="*)
        printf '%s' "${pg_line#*=}"
        return 0
        ;;
    esac
  done < "$pg_file"
  return 0
}

clean_field() {
  # 名称/说明里的制表符与换行改成空格，保证输出每行一条
  printf '%s' "$1" | tr '\t\n\r' '   '
}

# ---------- v2.8.4 爱玩机工具箱（WorkSettingPro）调度开关识别 ----------
# 爱玩机工具箱的“性能与调度（YC 调度设置）”是 App 内的可选功能：
# 只有用户导入调度脚本并执行/开启开机自启后，才会真的改 CPU 频率；
# 只用安装器接管、冻结等扩展功能时对频率没有影响，不应提示冲突。
# 开启调度后 App 会留下这些痕迹（root 可读）：
#   · shared_prefs/com.byyoung.setting_preferences.xml 的 lastUseYcMode
#       上次执行/选定的模式（0 省电 1 均衡 2 性能 3 费电），没开过调度时不存在该键
#   · files/YcPattern/powercfg.sh       当前调度脚本（App「性能与调度」页的当前脚本路径）
#   · <模块>/service.d/preferredPowercfg.sh   开机自启管理生成的自动套用脚本
# 三处都没有 = App 内没开过调度，不提示冲突。
WSP_DATA=${PHONESAVER_WSP_DATA:-/data/data/com.byyoung.setting}
wsp_mode_name() {
  case "$1" in
    0) printf '省电模式' ;;
    1) printf '均衡模式' ;;
    2) printf '性能模式' ;;
    3) printf '费电模式' ;;
    *) printf '模式 %s' "$1" ;;
  esac
}
# 已开启调度：打印原因并返回 0；未开启返回 1
# v2.8.4：lastUseYcMode 只代表“曾经点过某个模式”，App 关掉调度后该键仍会
# 保留，单凭它会误报（一加 7 Pro 实测）。现在只看真正会持续改频率的痕迹：
#   1) <模块>/service.d/preferredPowercfg.sh 非空 = 开机自动套用；
#   2) files/YcPattern/powercfg.sh 非空      = 已导入当前调度脚本。
# 只有 lastUseYcMode 时视为“历史记录”，不再计入冲突。
wsp_sched_reason() {
  ws_dir=$1
  ws_mode=''
  ws_pref="$WSP_DATA/shared_prefs/com.byyoung.setting_preferences.xml"
  if [ -r "$ws_pref" ]; then
    ws_mode=$(sed -n 's/.*name="lastUseYcMode"[^>]*value="\([0-9][0-9]*\)".*/\1/p' "$ws_pref" 2>/dev/null | head -n 1)
  fi
  ws_m=''
  [ -n "$ws_mode" ] && ws_m="，上次：$(wsp_mode_name "$ws_mode")"
  if [ -s "$ws_dir/service.d/preferredPowercfg.sh" ]; then
    printf '爱玩机工具箱已开启调度（开机自动套用调度配置%s）' "$ws_m"
    return 0
  fi
  if [ -s "$WSP_DATA/files/YcPattern/powercfg.sh" ]; then
    printf '爱玩机工具箱已开启调度（已导入调度脚本%s）' "$ws_m"
    return 0
  fi
  return 1
}

# 读取一个模块目录并分级，结果写入 CL_* 变量。
# CL_LEVEL 为空表示不视为冲突。
scan_one() {
  so_dir=$1
  so_id=$2
  CL_LEVEL=''
  CL_WHY=''
  CL_NAME=$(prop_get "$so_dir/module.prop" name)
  [ -n "$CL_NAME" ] || CL_NAME=$so_id
  CL_VER=$(prop_get "$so_dir/module.prop" version)
  CL_DESC=$(prop_get "$so_dir/module.prop" description)
  CL_STATUS=active
  [ -e "$so_dir/remove" ] && CL_STATUS=removing
  [ -e "$so_dir/disable" ] && CL_STATUS=disabled
  case "$so_id" in
    "$SELF_ID"|phone-saver) return 0 ;;
  esac
  [ -f "$so_dir/module.prop" ] || return 0

  # 一次 tr 把 id / 名称 / 说明转成小写并用 \x01 分隔，后面全部用 shell 模式匹配
  so_lc=$(printf '%s\001%s\001%s' "$so_id" "$CL_NAME" "$CL_DESC" | LC_ALL=C tr 'A-Z' 'a-z' | tr '\t\n\r' '   ')
  so_lid=${so_lc%%"$SO1"*}
  so_rest=${so_lc#*"$SO1"}
  so_lname=${so_rest%%"$SO1"*}
  so_ldesc=${so_rest#*"$SO1"}

  # ---- 高风险：已知会接管 CPU/GPU 调度的模块 ----
  case "$so_lid" in
    *uperf*)
      CL_LEVEL=high
      CL_WHY='Uperf 调度器接管 CPU/GPU 频率，本模块已跳过 CPU 限频'
      return 0
      ;;
  esac
  case "$so_lid $so_lname" in
    *uperf*)
      CL_LEVEL=high
      CL_WHY='Uperf 调度器接管 CPU/GPU 频率'
      return 0
      ;;
    scene|scene-*|scene_*|scene[0-9]*|*scene\ [0-9]*|*scene[0-9]*)
      CL_LEVEL=high
      CL_WHY='Scene 调度器，可能同时修改 CPU/GPU 频率'
      return 0
      ;;
    yc|yc-*|yc_*|*yc调度*|*yc\ 调度*|*yc-sched*|*yc_sched*)
      CL_LEVEL=high
      CL_WHY='YC 调度，接管 CPU 调度'
      return 0
      ;;
    *ktc*)
      CL_LEVEL=high
      CL_WHY='KTC 调度，接管 CPU 调度'
      return 0
      ;;
    fde*|*fde.ai*|*fde\ ai*|*fdeai*)
      CL_LEVEL=high
      CL_WHY='FDE.AI 性能优化，会修改 CPU/GPU 调度'
      return 0
      ;;
  esac
  case "$so_lid" in
    *sched*|*governor*|*cpufreq*|*gpufreq*|*cpu_tun*|*perf_tun*)
      CL_LEVEL=high
      CL_WHY='模块标识含调度/调频字样，可能修改 CPU/GPU 频率'
      return 0
      ;;
  esac

  # ---- 需留意：名称或说明涉及频率、调度、核心控制 ----
  # 爱玩机工具箱优先单独判断：只在 App 内开了调度才提示，没开调度时
  # 名称/说明里的“性能/调度”等字样也不参与后面的通用规则。
  case "$so_lid $so_lname" in
    *爱玩机*|*worksettingpro*)
      CL_WHY=$(wsp_sched_reason "$so_dir") || return 0
      CL_LEVEL=medium
      return 0
      ;;
  esac
  case "$so_lid $so_lname" in
    *调度*|*调频*|*降频*|*锁核*|*关核*|*性能*|*加速*|*省电*|*scheduler*|*tuner*|*tuning*|*perf*|*boost*)
      CL_LEVEL=medium
      CL_WHY='名称涉及调度/频率/性能，可能叠加修改'
      return 0
      ;;
    *affinity*|*亲和*|*线程*)
      CL_LEVEL=medium
      CL_WHY='调整线程亲和性或优先级，与降频叠加'
      return 0
      ;;
  esac
  case "$so_ldesc" in
    *scaling_max_freq*|*scaling_min_freq*|*scaling_governor*|*cpufreq*|*gpu*freq*|*schedtune*|*affinity*|*亲和*|*调度器*|*调频*|*降频*|*锁核*|*关核*)
      CL_LEVEL=medium
      CL_WHY='说明涉及频率/调度/核心控制'
      return 0
      ;;
  esac
  return 0
}

emit() {
  # 按级别归档，高风险排前
  [ -n "$CL_LEVEL" ] || return 0
  OUT_TAB="$OUT_TAB$NL$CL_LEVEL$TAB$1$TAB$CL_STATUS$TAB$(clean_field "$CL_NAME")$TAB$CL_VER$TAB$CL_WHY"
  case "$CL_STATUS" in
    active)
      case "$CL_LEVEL" in
        high)
          N_HIGH=$((N_HIGH + 1))
          HIGH_IDS="$HIGH_IDS $1"
          ;;
        medium) N_MED=$((N_MED + 1)) ;;
      esac
      ;;
    *) N_OFF=$((N_OFF + 1)) ;;
  esac
  st_cn=生效中
  [ "$CL_STATUS" = disabled ] && st_cn=已禁用
  [ "$CL_STATUS" = removing ] && st_cn=待删除
  lv_cn=高
  [ "$CL_LEVEL" = medium ] && lv_cn=中
  OUT_TEXT="$OUT_TEXT${NL}TEXT $lv_cn $1 | $(clean_field "$CL_NAME") $CL_VER | $st_cn | $CL_WHY"
  OUT_LOG="$OUT_LOG${NL}LOGTXT $1 ($(clean_field "$CL_NAME") $CL_VER) [$lv_cn]"
  return 0
}

scan_root() {
  sr_root=$1
  [ -d "$sr_root" ] || return 0
  for sr_d in "$sr_root"/*; do
    [ -d "$sr_d" ] || continue
    [ -f "$sr_d/module.prop" ] || continue
    sr_id=${sr_d##*/}
    case " $SEEN " in
      *" $sr_id "*) continue ;;
    esac
    SEEN="$SEEN $sr_id"
    scan_one "$sr_d" "$sr_id"
    emit "$sr_id"
  done
  return 0
}

do_scan() {
  scan_root "$ROOT"
  scan_root "$UPDATE_ROOT"
  # 高风险排在前：先输出 high 再输出 medium
  printf '%s\n' "$OUT_TAB" | while IFS= read -r ds_line; do
    case "$ds_line" in
      high$TAB*) printf 'CONFLICT%s%s\n' "$TAB" "$ds_line" ;;
    esac
  done
  printf '%s\n' "$OUT_TAB" | while IFS= read -r ds_line; do
    case "$ds_line" in
      medium$TAB*) printf 'CONFLICT%s%s\n' "$TAB" "$ds_line" ;;
    esac
  done
  printf '%s\n' "$OUT_TEXT" | while IFS= read -r ds_line; do
    case "$ds_line" in
      'TEXT '*) printf '%s\n' "$ds_line" ;;
    esac
  done
  printf '%s\n' "$OUT_LOG" | while IFS= read -r ds_line; do
    case "$ds_line" in
      'LOGTXT '*) printf '%s\n' "$ds_line" ;;
    esac
  done
  printf 'HIGH_IDS %s\n' "${HIGH_IDS# }"
  printf 'N_HIGH %s\n' "$N_HIGH"
  printf 'N_MED %s\n' "$N_MED"
  printf 'N_OFF %s\n' "$N_OFF"
  return 0
}

do_action() {
  da_act=$1
  da_id=$2
  case "$da_id" in
    ''|*[!A-Za-z0-9._-]*)
      echo "ERR bad id"
      return 1
      ;;
  esac
  case "$da_id" in
    "$SELF_ID"|phone-saver)
      echo "ERR self"
      return 1
      ;;
  esac
  da_dir=''
  for da_root in "$ROOT" "$UPDATE_ROOT"; do
    [ -d "$da_root/$da_id" ] || continue
    da_dir="$da_root/$da_id"
    break
  done
  [ -n "$da_dir" ] || {
    echo "ERR not found"
    return 1
  }
  # 只允许操作被判定为冲突的模块，防止误删其它模块
  scan_one "$da_dir" "$da_id"
  [ -n "$CL_LEVEL" ] || {
    echo "ERR not conflict"
    return 3
  }
  case "$da_act" in
    remove) touch "$da_dir/remove" ;;
    disable) touch "$da_dir/disable" ;;
    enable) rm -f "$da_dir/disable" ;;
    unremove) rm -f "$da_dir/remove" ;;
    *)
      echo "ERR bad action"
      return 1
      ;;
  esac || {
    echo "ERR write failed"
    return 1
  }
  echo "OK $da_act $da_id"
  return 0
}

case "${1:-}" in
  --remove|--disable|--enable|--unremove)
    do_action "${1#--}" "${2:-}"
    exit $?
    ;;
esac

do_scan
exit 0
