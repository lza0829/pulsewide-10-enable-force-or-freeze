"""使能关断口径的双跑对调核验与冷启动核验入口。

用法（在仓库根目录）：
  python3 -m harness.enable_check swap   # 依次跑 force_low / hold，比对高/低段组状态对调
  python3 -m harness.enable_check cold   # 按持久化配置全新跑一轮，确认口径不丢
  python3 -m harness.enable_check run    # 只按当前持久化口径跑一轮（等价 run_enable.sh）

产物：
  data/runs/enable.log            最近一轮日志（swap 结束后恢复为持久化口径那一轮）
  data/runs/enable_force_low.log  强迫同低轮完整日志
  data/runs/enable_hold.log       冻结末态轮完整日志
  data/runs/enable_swap.json      对调矩阵与逐项断言
  data/runs/enable_cold.json      冷启动口径一致性
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

from harness import enable_report

ROOT = Path(__file__).resolve().parents[1]
RUNS = ROOT / "data" / "runs"
RUN_ENABLE = ROOT / "scripts" / "run_enable.sh"


def _run_script(policy: str | None = None) -> tuple[int, str]:
    env = dict(os.environ)
    if policy:
        env["PWM_ENABLE_POLICY"] = policy
    proc = subprocess.run(
        ["sh", str(RUN_ENABLE)],
        cwd=str(ROOT),
        env=env,
        capture_output=True,
        text=True,
        timeout=300,
    )
    return proc.returncode, ((proc.stdout or "") + (proc.stderr or ""))


def _read_log() -> str:
    return (RUNS / "enable.log").read_text(encoding="utf-8", errors="replace")


def run_one(policy: str) -> dict:
    rc, out = _run_script(policy)
    log = _read_log()
    (RUNS / f"enable_{policy}.log").write_text(log, encoding="utf-8")
    rep = enable_report.parse_text(log)
    rep["script_rc"] = rc
    rep["script_ok"] = rc == 0 and rep["ok"]
    return rep


def cmd_swap() -> int:
    RUNS.mkdir(parents=True, exist_ok=True)
    force = run_one("force_low")
    hold = run_one("hold")
    verdict = enable_report.swap_matrix(force, hold)

    # 对调核验做完后，把最近一轮日志恢复成持久化配置口径，供终局并读灯读取
    active = enable_report.active_policy()
    rc, _out = _run_script(active)
    final_rep = enable_report.parse_text(_read_log())
    (RUNS / "enable_swap.json").write_text(
        json.dumps(
            {
                "ok": verdict["ok"],
                "active_policy_restored": active,
                "restore_rc": rc,
                "swap": verdict,
                "force_low": {"ok": force["ok"], "log_policy": force["log_policy"]},
                "hold": {"ok": hold["ok"], "log_policy": hold["log_policy"]},
                "final_log_policy": final_rep["log_policy"],
            },
            ensure_ascii=False,
            indent=2,
        ),
        encoding="utf-8",
    )

    print("=== 使能关断口径对调核验 ===")
    for name, cell in verdict["matrix"].items():
        print(
            f"  {name:10s} pre={cell['pre']:>2} "
            f"force_low_post={cell['force_low_post']:>2} "
            f"hold_post={cell['hold_post']:>2}"
        )
    for c in verdict["checks"]:
        print(f"  [{'PASS' if c['ok'] else 'FAIL'}] {c['check']}: {c['detail']}")
    print(f"  持久化口径已恢复为 {active}（最近日志 policy={final_rep['log_policy']}）")
    if verdict["ok"]:
        print("SWAP_PASS 高段/低段关断组在两种口径下表现互斥且按预期对调")
        return 0
    print("SWAP_FAIL 口径对调核验未齐")
    return 1


def cmd_cold() -> int:
    RUNS.mkdir(parents=True, exist_ok=True)
    active = enable_report.active_policy()
    rc, out = _run_script(active)  # 全新 vvp/编译进程 + TB 内 rst_n 冷启动
    rep = enable_report.parse_text(_read_log())
    aligned = rep["log_policy"] == active
    ok = rc == 0 and rep["ok"] and aligned
    payload = {
        "ok": ok,
        "active_policy": active,
        "log_policy": rep["log_policy"],
        "script_rc": rc,
        "five_pass": rep["all_five_pass"],
        "cold_start": "fresh run_enable.sh process with rst_n cold boot per landing",
    }
    (RUNS / "enable_cold.json").write_text(
        json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    print(f"COLD_{'PASS' if ok else 'FAIL'} active={active} log_policy={rep['log_policy']} rc={rc}")
    if not ok:
        print(out[-2000:])
    return 0 if ok else 1


def cmd_run() -> int:
    active = enable_report.active_policy()
    rc, out = _run_script(active)
    print(out.strip())
    return rc


def main(argv: list[str]) -> int:
    mode = argv[1] if len(argv) > 1 else "swap"
    if mode == "swap":
        return cmd_swap()
    if mode == "cold":
        return cmd_cold()
    if mode == "run":
        return cmd_run()
    print(f"unknown mode: {mode} (want swap|cold|run)")
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
