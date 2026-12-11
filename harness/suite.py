from __future__ import annotations

import json
import subprocess
from pathlib import Path

from harness import duty_table, dual_slot, enable_report, synth_parse, wave_parse

ROOT = Path(__file__).resolve().parents[1]
RUNS = ROOT / "data" / "runs"

_NOISE = (
    "TB_PASS",
    "TB_FAIL",
    "SIM_PASS",
    "SIM_FAIL",
    "SYNTH_PASS",
    "CONJ_PASS",
    "HOOKS_PASS",
    "Yosys",
    "End of script",
    "Time spent",
    "Logfile hash",
    "CPU:",
    "MEM:",
    "$ne",
    "$not",
    "$finish called",
    "$reduce",
    "$sub",
    "opt_merge",
    "opt_expr",
    "Number of ",
    "Executing ",
    "Printing ",
    "Removed ",
    "Wire ",
    "Module ",
    "Dumping ",
    "Generating ",
)


def _run(script: str) -> tuple[bool, str]:
    path = ROOT / "scripts" / script
    RUNS.mkdir(parents=True, exist_ok=True)
    proc = subprocess.run(
        ["sh", str(path)],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        timeout=180,
    )
    text = ((proc.stdout or "") + chr(10) + (proc.stderr or "")).strip()
    return proc.returncode == 0, text


def _clean_lines(log: str, fallback: list[str]) -> list[str]:
    """只留可读短句；丢掉仿真/综合工具原文与结构包痕迹。"""
    out: list[str] = []
    for ln in (log or "").splitlines():
        s = ln.strip()
        if not s:
            continue
        if s[0] in "{[":
            continue
        if s.startswith("     $") or s.startswith("$"):
            continue
        if any(tok in s for tok in _NOISE):
            continue
        if "=" in s and any(k in s for k in ("period", "duty", "expect_")):
            # 设定行留给表格，不进正文行
            continue
        out.append(s)
    return out[-6:] if out else list(fallback)


def catalog_view() -> dict:
    names = (ROOT / "data" / "fixtures" / "scenario_names.txt").read_text(
        encoding="utf-8"
    ).splitlines()
    return {
        "title": "脉册开场",
        "summary": f"已装夹具 {len(names)} 套，覆盖占空、死区、中途改册、双路与合装",
        "lines": [
            "本册主骨是周期占空与死区，不是片选移位，也不是起止位成帧。",
            "夹具只作现象样本；通关要仿真、综合晒单与页面对拍同时站住。",
        ],
        "table": {
            "headers": ["序号", "夹具"],
            "rows": [[str(i), n] for i, n in enumerate(names, 1)],
        },
        "ok": True,
    }


def period_view() -> dict:
    return {
        "title": "周期刻度",
        "summary": "一圈从零数到期末再回绕",
        "lines": [
            "周期长度决定高低轮换的一圈有多长。",
            "改周期听边由策略空桩决定，题面不点名路径。",
        ],
        "table": {
            "headers": ["刻度", "对外观感"],
            "rows": [["回绕", "期末回到起点"], ["使能", "关掉则停在原地"]],
        },
        "ok": True,
    }


def run_duty() -> dict:
    ok, log = _run("run_duty.sh")
    return {
        "title": "占空对照",
        "summary": "占空夹具已跑通" if ok else "占空对照未过",
        "lines": _clean_lines(
            log,
            ["高电平拍数已与设定对上"] if ok else ["占空高拍数未对上设定"],
        ),
        "table": {"headers": ["设定", "说明"], "rows": duty_table.duty_rows()},
        "ok": ok,
    }


def edges_view() -> dict:
    st = enable_report.status()
    base_lines = [
        "上升沿会记一记戳。",
        "死区空隙里高低可以同时安静。",
        "使能关断后的脚上电平与占空高拍账按同一口径对账。",
    ]
    if st.get("ran"):
        policy = enable_report.policy_cn(st.get("active_policy"))
        return {
            "title": "高低边沿",
            "summary": f"关断口径：{policy}；五落点关断后电平已与高拍账对齐"
            if st.get("ok")
            else "关断后电平与占空高拍账尚有对不上的落点",
            "lines": base_lines + st.get("lines", []),
            "table": {
                "headers": ["关断落点", "关断前组合", "关断后组合", "关断后高拍", "对账"],
                "rows": st.get("table_rows", []),
            },
            "ok": bool(st.get("ok")),
        }
    return {
        "title": "高低边沿",
        "summary": "高脚与低脚对外可核，死区时可同低",
        "lines": base_lines + ["尚未跑使能关断巡检；到「终局并读」跑一轮即可见五落点对账。"],
        "table": {
            "headers": ["边沿", "观感"],
            "rows": [["升高", "高脚亮起"], ["降低", "高脚落下"], ["空隙", "高低都安静"]],
        },
        "ok": True,
    }


def run_enable() -> dict:
    """使能关断五落点巡检（按持久化口径），返回页面可读摘要与对账表。"""
    ok, log = _run("run_enable.sh")
    st = enable_report.status()
    if not st.get("ran"):
        return {
            "title": "使能关断",
            "summary": "使能关断巡检未产出日志",
            "lines": _clean_lines(log, ["使能关断巡检未过"]),
            "ok": False,
        }
    policy = enable_report.policy_cn(st.get("active_policy"))
    banner = "TB_PASS 使能关断五落点一致" if st.get("tb_pass") else "未见到 TB_PASS 条幅"
    return {
        "title": "使能关断",
        "summary": (
            f"五落点全部复现，关断后电平与占空高拍账一致；当前口径：{policy}"
            if st.get("ok")
            else f"使能关断对账未齐（脚本={'过' if ok else '未过'}，口径={policy}）"
        ),
        "lines": st.get("lines", []) + [banner, f"脚本入口 scripts/run_enable.sh（PWM_ENABLE_POLICY 可临时换口径）"],
        "table": {
            "headers": ["关断落点", "关断前组合", "关断后组合", "关断后高拍", "对账"],
            "rows": st.get("table_rows", []),
        },
        "ok": bool(st.get("ok") and ok),
    }


def run_dead() -> dict:
    ok, log = _run("run_dead.sh")
    return {
        "title": "死区空隙",
        "summary": "死区夹具已跑通" if ok else "死区空隙未过",
        "lines": _clean_lines(
            log,
            ["高低同低的空隙拍数已核"] if ok else ["死区空隙拍数未核过"],
        ),
        "table": {"headers": ["设定", "说明"], "rows": duty_table.dead_rows()},
        "ok": ok,
    }


def run_mid() -> dict:
    ok, log = _run("run_mid.sh")
    return {
        "title": "中途改册",
        "summary": "中途改册激励已跑通" if ok else "中途改册未过",
        "lines": _clean_lines(
            log,
            ["中途改动已按激励走完一圈"] if ok else ["中途改册激励未过"],
        ),
        "ok": ok,
    }


def neighbor_view() -> dict:
    ok_n, log = _run("run_neighbor.sh")
    probe = dual_slot.probe_parallel()
    ok = ok_n and probe["ok"]
    return {
        "title": "双路旁听",
        "summary": probe["note"] if ok else "双路旁听未过",
        "lines": [
            f"甲路私有读：{' '.join(probe['a'])}",
            f"乙路私有读：{' '.join(probe['b'])}",
            *_clean_lines(
                log,
                ["双路激励已分开核对"] if ok_n else ["双路激励未过"],
            ),
        ],
        "table": {
            "headers": ["项", "结果"],
            "rows": [["激励", "通过" if ok_n else "失败"], ["私有读", "分开" if probe["ok"] else "串了"]],
        },
        "ok": ok,
    }


def batch_view() -> dict:
    ok, log = _run("run_batch.sh")
    return {
        "title": "合装名册",
        "summary": "合装基线已跑" if ok else "合装名册未过",
        "lines": _clean_lines(
            log,
            ["合装名册基线已齐"] if ok else ["合装名册基线未过"],
        ),
        "ok": ok,
    }


def wave_view() -> dict:
    ok, log = _run("run_sim.sh")
    return {
        "title": "波形巡检",
        "summary": "基线波形已绿" if ok else "波形巡检未过",
        "lines": _clean_lines(
            log,
            ["基线高低轮换已能对上夹具"] if ok else ["基线波形巡检未过"],
        ),
        "table": {
            "headers": ["序号", "夹具", "状态"],
            "rows": wave_parse.scenario_rows(),
        },
        "ok": ok,
    }


def run_synth() -> dict:
    ok, log = _run("run_synth.sh")
    st = synth_parse.synth_status()
    clean = ok and not st["latch_hit"]
    return {
        "title": "综合晒单",
        "summary": "综合无锁存痕迹" if clean else "综合晒单未过或仍见锁存痕迹",
        "lines": st["lines"]
        or _clean_lines(
            log,
            ["综合晒单已干净"] if clean else ["综合晒单仍见异常"],
        ),
        "ok": clean,
    }


def run_suite() -> dict:
    ok_c, _log_c = _run("run_conj.sh")
    ok_h, _log_h = _run("run_hooks.sh")
    # run_hooks 末尾的 run_enable 已按持久化口径刷新 enable.log
    en = enable_report.status()
    ok_e = bool(en.get("ok"))
    swap_path = RUNS / "enable_swap.json"
    swap_ok = False
    if swap_path.exists():
        try:
            swap_ok = bool(json.loads(swap_path.read_text(encoding="utf-8")).get("ok"))
        except Exception:
            swap_ok = False
    ok = ok_c and ok_h and ok_e
    policy_cn = enable_report.policy_cn(en.get("active_policy")) if en.get("ran") else "尚未巡检"
    lines = [
        "波形与综合合取已齐" if ok_c else "波形与综合合取未齐",
        "中途、旁路与使能关断钩子已核" if ok_h else "中途/旁路/使能关断钩子未核",
        f"终局并读灯紧跟同一关断口径：{policy_cn}",
        "五落点关断后电平与占空高拍账一致" if ok_e else "使能关断电平与高拍账未合取",
        ("双口径对调核验留档：SWAP_PASS" if swap_ok else "双口径对调可跑 scripts/run_enable_swap.sh 留档"),
        wave_parse.sim_banner(),
    ]
    rows = [
        ["波形与综合合取", "通过" if ok_c else "失败"],
        ["中途与旁路钩子", "通过" if ok_h else "失败"],
        ["使能关断五落点-高拍账合取", "通过" if ok_e else "失败"],
        ["当前关断口径", en.get("active_policy") or "-"],
        ["双口径对调留档", "SWAP_PASS" if swap_ok else "未跑/未过"],
        ["波形条幅", wave_parse.sim_banner()],
    ]
    return {
        "title": "终局并读",
        "summary": (
            "仿真、综合、使能关断口径与双路旁听全部合取已过"
            if ok
            else "终局并读未齐（波形/综合/钩子/关断对账至少一路未过）"
        ),
        "lines": lines,
        "table": {
            "headers": ["项", "结果"],
            "rows": rows,
        },
        "ok": ok,
    }


def guide_view() -> dict:
    return {
        "title": "入门导读",
        "summary": "先看脉册夹具，再跑波形与综合，最后看终局并读",
        "lines": [
            "本观测面只给可读摘要和表格，不展示原始结构包。",
            "主骨是脉宽发生：周期、占空、死区；不要做成片选移位或起止位成帧。",
            "题面只写现象与合取终点，不点名空桩目录。",
        ],
        "ok": True,
    }
