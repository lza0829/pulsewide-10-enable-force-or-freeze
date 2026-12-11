#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
if ! command -v yosys >/dev/null 2>&1; then
  for d in /home/node/eda-env/bin "$HOME/eda-env/bin"; do
    if [ -x "$d/yosys" ]; then PATH="$d:$PATH"; export PATH; break; fi
  done
fi
RTL="rtl/period_counter.v rtl/duty_compare.v rtl/deadtime_insert.v rtl/edge_stamp.v rtl/mid_reload.v rtl/dual_channel.v rtl/fault_sticky.v rtl/batch_pack.v rtl/enable_off.v rtl/beat_account.v rtl/pwm_shaper.v rtl/pwm_top.v"
yosys -Q -p "
  read_verilog -I rtl $RTL
  hierarchy -check -top pwm_top
  proc; opt; fsm; opt; memory; opt
  check -assert
  stat
" 2>&1 | tee "$OUT/synth.log"
if grep -E '\\$_DLATCH|\\$dlatch' "$OUT/synth.log" >/dev/null 2>&1; then
  echo "SYNTH_FAIL latch_markers_present" | tee -a "$OUT/synth.log"
  exit 1
fi
if grep -Ei "inferred latch|latches were inferred" "$OUT/synth.log" >/dev/null 2>&1; then
  echo "SYNTH_FAIL inferred_latch_wording" | tee -a "$OUT/synth.log"
  exit 1
fi
echo "SYNTH_PASS no_latch_markers" | tee -a "$OUT/synth.log"
