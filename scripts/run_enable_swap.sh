#!/bin/sh
# 双口径对调核验：force_low 与 hold 各跑一遍五落点，比对高段/低段关断组状态对调，
# 产物 data/runs/enable_swap.json 与 enable_<policy>.log。
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if ! command -v python3 >/dev/null 2>&1; then
  echo "SWAP_FAIL python3 missing"
  exit 2
fi
exec python3 -m harness.enable_check swap
