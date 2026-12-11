#!/bin/sh
# 使能关断五落点巡检：按 data/fixtures/enable_policy.conf 的口径（或 PWM_ENABLE_POLICY
# 环境变量覆盖）编译同一套 RTL，宏 PWM_ENABLE_HOLD 同时喂给 RTL 参数与 TB 期望。
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
if ! command -v iverilog >/dev/null 2>&1; then
  for d in /home/node/eda-env/bin "$HOME/eda-env/bin"; do
    if [ -x "$d/iverilog" ]; then PATH="$d:$PATH"; export PATH; break; fi
  done
fi

POLICY="${PWM_ENABLE_POLICY:-}"
if [ -z "$POLICY" ]; then
  POLICY="$(grep -vE '^[[:space:]]*(#|$)' "$ROOT/data/fixtures/enable_policy.conf" | head -n 1 | tr -d '[:space:]')"
fi
case "$POLICY" in
  force_low) MACRO="" ;;
  hold)      MACRO="-DPWM_ENABLE_HOLD" ;;
  "")        POLICY=force_low; MACRO="" ;;
  *)
    echo "ENABLE_FAIL unknown policy='$POLICY' (want force_low|hold)"
    exit 2
    ;;
esac

RTL="rtl/period_counter.v rtl/duty_compare.v rtl/deadtime_insert.v rtl/edge_stamp.v rtl/mid_reload.v rtl/dual_channel.v rtl/fault_sticky.v rtl/batch_pack.v rtl/enable_off.v rtl/beat_account.v rtl/pwm_shaper.v rtl/pwm_top.v"
# shellcheck disable=SC2086
iverilog -g2012 -I rtl $MACRO -o "$OUT/enable.vvp" $RTL tb/tb_pwm_enable.v
vvp "$OUT/enable.vvp" 2>&1 | tee "$OUT/enable.log"
grep -q "TB_PASS" "$OUT/enable.log"
echo "ENABLE_PASS policy=$POLICY" | tee -a "$OUT/enable.log"
