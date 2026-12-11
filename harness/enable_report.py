"""使能关断巡检日志解析：把 tb_pwm_enable 的结构化行收成五落点对账报告。

单一事实来源：
- 口径旋钮 data/fixtures/enable_policy.conf（可用环境变量 PWM_ENABLE_POLICY 覆盖）；
- 每次 scripts/run_enable.sh 跑出来的 data/runs/enable.log 记录本次实际编译/检查的口径。

终局并读灯（harness.suite.run_suite）与 /api/enable、/api/edges 都读这里。
"""

from __future__ import annotations

import os
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUNS = ROOT / "data" / "runs"
POLICY_CONF = ROOT / "data" / "fixtures" / "enable_policy.conf"

LANDINGS = ("high_mid", "low_mid", "dead_gap", "reopen", "wrap_span")
LANDING_CN = {
    "high_mid": "高段中部关断",
    "low_mid": "低段中部关断",
    "dead_gap": "死区同低空隙关断",
    "reopen": "关断后马上重开",
    "wrap_span": "关断区间跨期末回绕",
}

_LANDING_RE = re.compile(
    r"ENABLE_LANDING landing=(?P<name>\w+)\s+policy=(?P<policy>\w+)"
    r"(?:\s+found=(?P<found>\d))?"
    r"(?:\s+pre_p=(?P<pre_p>[01x])\s+pre_n=(?P<pre_n>[01x])"
    r"\s+pre_count=(?P<pre_count>\d+)"
    r"\s+post_p=(?P<post_p>[01x])\s+post_n=(?P<post_n>[01x])"
    r"\s+off_cycles=(?P<off_cycles>\d+)\s+post_high=(?P<post_high>\d+))?"
)
_RESULT_RE = re.compile(r"ENABLE_CASE_RESULT landing=(?P<name>\w+) result=(?P<res>\w+)")
_SUMMARY_RE = re.compile(
    r"ENABLE_SUMMARY policy=(?P<policy>\w+)\s+hold_param=(?P<hold>\d+)"
    r"\s+landings=(?P<landings>\d+)\s+passed=(?P<passed>\S+)\s+failed=(?P<failed>\d+)"
)
_BEAT_RE = re.compile(r"BEAT_ACCOUNT_MATCH rtl_total=(?P<rtl>\d+) tb_total=(?P<tb>\d+)")
_NEIGHBOR_RE = re.compile(
    r"NEIGHBOR_LIVE rise_before=(?P<b>\d+) rise_after=(?P<a>\d+) "
    r"delta=(?P<d>\d+) case_window_rise_sum=(?P<s>\d+)"
)


def combo_label(p: str | int | None, n: str | int | None) -> str:
    if p is None or n is None:
        return "??"
    p, n = int(p), int(n)
    return {(0, 0): "LL", (1, 0): "PH", (0, 1): "NL", (1, 1): "XX"}.get((p, n), "??")


def active_policy() -> str:
    """持久化口径：环境变量优先，否则读夹具里的唯一有效词，缺省 force_low。"""
    env = (os.environ.get("PWM_ENABLE_POLICY") or "").strip()
    if env:
        return env
    if POLICY_CONF.exists():
        for line in POLICY_CONF.read_text(encoding="utf-8").splitlines():
            s = line.strip()
            if s and not s.startswith("#"):
                return s.split()[0]
    return "force_low"


def parse_text(text: str) -> dict:
    text = text or ""
    landings: dict[str, dict] = {}
    for m in _LANDING_RE.finditer(text):
        name = m.group("name")
        if name not in LANDINGS:
            continue
        rec: dict = {
            "landing": name,
            "label_cn": LANDING_CN.get(name, name),
            "policy": m.group("policy"),
            "found": (m.group("found") != "0") if m.group("found") is not None else True,
            "result": None,
            "pre": None,
            "post": None,
            "post_p": None,
            "post_n": None,
            "off_cycles": int(m.group("off_cycles") or 0),
            "post_high": int(m.group("post_high") or 0),
        }
        if m.group("post_p") is not None:
            rec["post_p"] = int(m.group("post_p"))
            rec["post_n"] = int(m.group("post_n"))
            rec["pre_p"] = int(m.group("pre_p"))
            rec["pre_n"] = int(m.group("pre_n"))
            rec["pre_count"] = int(m.group("pre_count"))
            rec["pre"] = combo_label(m.group("pre_p"), m.group("pre_n"))
            rec["post"] = combo_label(m.group("post_p"), m.group("post_n"))
        landings[name] = rec

    for m in _RESULT_RE.finditer(text):
        name = m.group("name")
        if name in landings:
            landings[name]["result"] = m.group("res")

    sm = _SUMMARY_RE.search(text)
    summary = None
    if sm:
        summary = {
            "policy": sm.group("policy"),
            "hold_param": int(sm.group("hold")),
            "landings": int(sm.group("landings")),
            "passed": sm.group("passed"),
            "failed": int(sm.group("failed")),
        }

    bm = _BEAT_RE.search(text)
    beat = None
    if bm:
        beat = {
            "rtl_total": int(bm.group("rtl")),
            "tb_total": int(bm.group("tb")),
            "match": bm.group("rtl") == bm.group("tb"),
        }

    nm = _NEIGHBOR_RE.search(text)
    neighbor = None
    if nm:
        neighbor = {
            "rise_delta": int(nm.group("d")),
            "window_rise_sum": int(nm.group("s")),
            "live": int(nm.group("d")) >= 3 and int(nm.group("s")) >= 4,
        }

    tb_pass = "TB_PASS" in text
    all_five = all(
        landings.get(name, {}).get("result") == "PASS" and landings.get(name, {}).get("found")
        for name in LANDINGS
    )
    # 合取：TB 总条幅 + 五落点逐条 PASS + 高拍账对账 + 邻路活性
    ok = bool(tb_pass and all_five and (beat is None or beat["match"]) and (neighbor is None or neighbor["live"]))
    log_policy = summary["policy"] if summary else None
    return {
        "tb_pass": tb_pass,
        "all_five_pass": all_five,
        "ok": ok,
        "log_policy": log_policy,
        "summary": summary,
        "landings": landings,
        "beat": beat,
        "neighbor": neighbor,
        "raw_tail": [ln.strip() for ln in text.splitlines() if ln.strip()][-8:],
    }


def status() -> dict:
    """供页面/终局并读调用：结合持久化口径与最近一次巡检日志。"""
    active = active_policy()
    log_path = RUNS / "enable.log"
    if not log_path.exists():
        return {
            "ran": False,
            "ok": False,
            "active_policy": active,
            "log_policy": None,
            "policy_aligned": False,
            "all_five_pass": False,
            "landings": {},
            "lines": ["尚未跑使能关断五落点巡检（先跑终局并读或 scripts/run_enable.sh）"],
            "table_rows": [],
        }
    rep = parse_text(log_path.read_text(encoding="utf-8", errors="replace"))
    aligned = rep["log_policy"] == active
    # 日志本身的五落点一致性是硬指标；口径是否与当前旋钮一致单独标出
    ok = rep["ok"] and aligned
    lines = [
        f"当前关断口径：{policy_cn(active)}（配置 data/fixtures/enable_policy.conf）",
        f"最近巡检实际口径：{policy_cn(rep['log_policy'] or '未知')}",
        "五落点关断后电平与高拍账已逐拍对账" if rep["all_five_pass"] else "五落点对账存在未过项",
        "RTL 高拍账与 TB 独立账一致" if (rep["beat"] or {}).get("match") else "高拍账未对上",
        "邻路始终使能，计数/上升沿未受波及" if (rep["neighbor"] or {}).get("live") else "邻路活性不足",
    ]
    rows = []
    for name in LANDINGS:
        r = rep["landings"].get(name)
        if r:
            rows.append([
                r["label_cn"],
                r.get("pre") or "-",
                r.get("post") or "-",
                str(r.get("post_high", 0)),
                "通过" if r["result"] == "PASS" else "未过",
            ])
        else:
            rows.append([LANDING_CN[name], "-", "-", "-", "缺记录"])
    return {
        "ran": True,
        "ok": ok,
        "check_ok": rep["ok"],
        "policy_aligned": aligned,
        "active_policy": active,
        "log_policy": rep["log_policy"],
        "all_five_pass": rep["all_five_pass"],
        "tb_pass": rep["tb_pass"],
        "landings": rep["landings"],
        "beat": rep["beat"],
        "neighbor": rep["neighbor"],
        "lines": lines,
        "table_rows": rows,
    }


def policy_cn(policy: str | None) -> str:
    return {
        "force_low": "强迫同低 force_low（关断即双侧安静同低，不累计关断后高拍）",
        "hold": "冻结末态 hold（保持关断前最后一拍组合）",
    }.get(policy or "", policy or "未知")


def swap_matrix(force: dict, hold: dict) -> dict:
    """对调核验：同一批落点在两种口径下的关断后状态矩阵与交换关系。"""
    def post(rep: dict, name: str) -> str:
        return (rep.get("landings", {}).get(name) or {}).get("post") or "??"

    def pre(rep: dict, name: str) -> str:
        return (rep.get("landings", {}).get(name) or {}).get("pre") or "??"

    matrix = {
        name: {
            "pre": pre(hold, name),  # 两口径下关断前样本相同（使能开启段规矩不变）
            "force_low_post": post(force, name),
            "hold_post": post(hold, name),
        }
        for name in LANDINGS
    }

    def swap_pins(label: str) -> str:
        return {"LL": "LL", "PH": "NL", "NL": "PH", "XX": "XX"}.get(label, "??")

    checks = []

    def add(name: str, ok: bool, detail: str) -> None:
        checks.append({"check": name, "ok": bool(ok), "detail": detail})

    add("force_low_run_green", force.get("ok", False), "强迫同低一轮 TB_PASS 且五落点全过")
    add("hold_run_green", hold.get("ok", False), "冻结末态一轮 TB_PASS 且五落点全过")
    add(
        "knob_flipped",
        force.get("log_policy") == "force_low" and hold.get("log_policy") == "hold",
        f"日志口径 force={force.get('log_policy')} hold={hold.get('log_policy')}",
    )
    add(
        "force_all_quiet_low",
        all(matrix[n]["force_low_post"] == "LL" for n in LANDINGS),
        "强迫同低下五落点关断后全部 LL",
    )
    add(
        "high_group_hold_keeps_high_side",
        matrix["high_mid"]["hold_post"] == "PH",
        f"高段中部关断：hold 后 {matrix['high_mid']['hold_post']}（高脚仍高）",
    )
    add(
        "low_group_hold_keeps_low_side",
        matrix["low_mid"]["hold_post"] == "NL",
        f"低段中部关断：hold 后 {matrix['low_mid']['hold_post']}（低脚仍高）",
    )
    add(
        "high_low_groups_exchange_pins",
        swap_pins(matrix["high_mid"]["hold_post"]) == matrix["low_mid"]["hold_post"],
        "hold 下高段组 PH 与低段组 NL 互为高低脚对调",
    )
    add(
        "same_sample_policies_exclusive",
        matrix["high_mid"]["force_low_post"] != matrix["high_mid"]["hold_post"]
        and matrix["low_mid"]["force_low_post"] != matrix["low_mid"]["hold_post"],
        "同一份高/低段关断样本，两种口径输出互斥不同",
    )
    add(
        "dead_gap_same_under_both",
        matrix["dead_gap"]["force_low_post"] == matrix["dead_gap"]["hold_post"] == "LL",
        "死区同低空隙的末态本就是 LL，两口径一致",
    )
    ok = all(c["ok"] for c in checks)
    return {"ok": ok, "matrix": matrix, "checks": checks}
