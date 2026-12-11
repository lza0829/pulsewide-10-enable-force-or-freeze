#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
# 容器/镜像内 iverilog、yosys 在默认 PATH；本机用户态工具链则回退到 conda 环境
if ! command -v iverilog >/dev/null 2>&1; then
  for d in /home/node/eda-env/bin "$HOME/eda-env/bin"; do
    if [ -x "$d/iverilog" ]; then PATH="$d:$PATH"; export PATH; break; fi
  done
fi
RTL="rtl/period_counter.v rtl/duty_compare.v rtl/deadtime_insert.v rtl/edge_stamp.v rtl/mid_reload.v rtl/dual_channel.v rtl/fault_sticky.v rtl/batch_pack.v rtl/enable_off.v rtl/beat_account.v rtl/pwm_shaper.v rtl/pwm_top.v"
iverilog -g2012 -I rtl -o "$OUT/sim.vvp" $RTL tb/tb_pwm_basic.v
vvp "$OUT/sim.vvp" | tee "$OUT/sim.log"
grep -q "TB_PASS" "$OUT/sim.log"
echo "SIM_PASS" | tee -a "$OUT/sim.log"
