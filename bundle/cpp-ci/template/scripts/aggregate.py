#!/usr/bin/env python3
"""ci/scripts/aggregate.py — 收集 reports/*.json，输出 summary.md / result.json 并给门禁退出码。"""
import json, os, sys, glob

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPORTS = os.path.join(ROOT, "reports")
LANE_ORDER = ["format", "build", "test", "lint", "sanitize", "tsan", "coverage", "compilers", "cross", "board", "proof"]
DEFAULT_REQUIRED = "format,build,test"


def main():
    req = [x.strip() for x in os.environ.get("REQUIRED_LANES", DEFAULT_REQUIRED).replace(",", " ").split() if x.strip()]
    strict = os.environ.get("STRICT", "0") == "1"
    reps = {}
    for p in glob.glob(os.path.join(REPORTS, "*.json")):
        if os.path.basename(p) == "result.json":
            continue
        try:
            d = json.load(open(p, encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as e:
            print("WARN: cannot read %s: %s" % (p, e), file=sys.stderr)
            continue
        if d.get("lane"):
            reps[d["lane"]] = d

    lanes = [l for l in LANE_ORDER if l in reps] + sorted(set(reps) - set(LANE_ORDER))
    rows, failed = [], False
    for lane in lanes:
        r = reps[lane]
        status = r.get("status", "skip")
        cases = r.get("cases", [])
        np_ = sum(1 for c in cases if c.get("status") == "pass")
        nf = sum(1 for c in cases if c.get("status") == "fail")
        ns = sum(1 for c in cases if c.get("status") == "skip")
        detail = r.get("notes", "")
        if nf:
            detail += ("; " if detail else "") + "failed: " + ", ".join(c["name"] for c in cases if c.get("status") == "fail")
        rows.append((lane, status, np_, nf, ns, r.get("tool", ""), detail))
        if status == "fail":
            failed = True
        if strict and lane in req and status != "pass":
            failed = True

    missing = [l for l in req if l not in reps]
    if strict and missing:
        failed = True

    lines = ["# 通用 C/C++ CI 汇总", "", "生成时间: %s" % __import__("datetime").datetime.now().isoformat(timespec="seconds"), ""]
    lines += ["| lane | status | pass | fail | skip | tool | detail |", "| --- | --- | --- | --- | --- | --- | --- |"]
    for lane, status, np_, nf, ns, tool, detail in rows:
        lines.append("| %s | %s | %d | %d | %d | %s | %s |" % (lane, status, np_, nf, ns, tool, (detail or "").replace("|", "/")))
    if missing:
        lines += ["", "缺失的必需 lane: " + ", ".join(missing)]
    lines += ["", "总体: **%s**" % ("FAIL" if failed else "PASS"), ""]

    summary = "\n".join(lines)
    open(os.path.join(REPORTS, "summary.md"), "w", encoding="utf-8").write(summary)
    json.dump({"overall": "fail" if failed else "pass", "required": req, "missing": missing,
               "lanes": [{"lane": x[0], "status": x[1]} for x in rows]},
              open(os.path.join(REPORTS, "result.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print(summary)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
