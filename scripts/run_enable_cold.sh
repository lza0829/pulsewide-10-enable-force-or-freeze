#!/bin/sh
# 冷启动核验：按持久化口径全新跑一轮五落点，确认重开一轮后口径不变。
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
exec python3 -m harness.enable_check cold
