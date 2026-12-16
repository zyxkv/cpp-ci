#!/usr/bin/env bash
# lane: proof — Lean 4 形式化证明（DeepSeek 辅助生成 + Lean 内核校验）
#
# 模式选择（读 ci.conf）：
#   PROOF_ENABLED=0              → skip
#   缺 lean/lake 或 elan 无 toolchain → skip（STRICT=1 时 fail）
#   有 DEEPSEEK_API_KEY          → prove：真实调用 DeepSeek 补 sorry，内核校验后才接受
#   无 key 但有 mock_proofs.json  → mock ：离线填充靶子并做同样的 lake build 校验
#   无 key 也无 mock 文件         → check：只做门禁（lake build + 扫 sorry/admit）
#
# 产物：reports/proof.json（本 lane 汇总）、reports/lean_proof.json（明细）、
#       reports/logs/lean_prove.log（每次尝试）、reports/logs/lean_lane.log（本脚本输出）
# 环境变量：PROOF_RESTORE=1 → 验证后把源文件恢复为原始（保留 sorry 靶子，便于重复演示）
set -uo pipefail

# ci.conf 头部约定「环境变量同名可覆盖」，但 common.sh 会用 ci.conf 的值覆盖同名环境变量。
# 这里先记住调用者显式给出的值，source 之后再恢复，从而支持：
#   PROOF_ENABLED=1 bash scripts/lanes/proof.sh
_ENV_PROOF_ENABLED="${PROOF_ENABLED-}"
_ENV_STRICT="${STRICT-}"
_ENV_PROOF_DIR="${PROOF_DIR-}"

. "$(dirname "$0")/../common.sh"

[ -n "$_ENV_PROOF_ENABLED" ] && PROOF_ENABLED="$_ENV_PROOF_ENABLED"
[ -n "$_ENV_STRICT" ] && STRICT="$_ENV_STRICT"
[ -n "$_ENV_PROOF_DIR" ] && PROOF_DIR="$_ENV_PROOF_DIR"

lane=proof; start=$(date +%s); lane_init "$lane"
PROOF_ENABLED="${PROOF_ENABLED:-0}"
PROOF_DIR="${PROOF_DIR:-proofs/lean}"
LOG="$LOGS/lean_lane.log"; : > "$LOG"
export DEEPSEEK_API_KEY="${DEEPSEEK_API_KEY:-}"
export STRICT="${STRICT:-0}"
export LEAN_TIMEOUT_S="${LEAN_TIMEOUT_S:-300}"

skip_lane() { # reason
  case_result "proof" skip "$1"
  lane_finish "$lane" "${LEAN_TOOL:-lean}" skip "$(( $(date +%s) - start ))" "$1"
  exit 0
}
fail_lane() { # reason
  case_result "proof" fail "$1"
  lane_finish "$lane" "${LEAN_TOOL:-lean}" fail "$(( $(date +%s) - start ))" "$1"
  exit 1
}

[ "$PROOF_ENABLED" = "1" ] || skip_lane "PROOF_ENABLED=0"

# ---- 工具探测 ----
# lean/lake 是 elan shim；必须真的能报版本，否则说明还没装 toolchain。
if ! have lean || ! have lake; then
  [ "$STRICT" = "1" ] && fail_lane "缺 lean/lake（STRICT=1）"
  skip_lane "缺 lean/lake（需要 elan + toolchain）"
fi
if [ ! -d "$PROOF_DIR" ]; then
  [ "$STRICT" = "1" ] && fail_lane "缺 Lean 工程目录 ${PROOF_DIR}（STRICT=1）"
  skip_lane "缺 Lean 工程目录 $PROOF_DIR"
fi
LEAN_VER="$(cd "$PROOF_DIR" && lean --version 2>/dev/null | head -1)"
if [ -z "$LEAN_VER" ]; then
  [ "$STRICT" = "1" ] && fail_lane "elan 无可用的 Lean toolchain（STRICT=1）"
  skip_lane "elan 无可用的 Lean toolchain（先 elan toolchain install stable && elan default stable）"
fi
LEAN_NUM="$(printf '%s' "$LEAN_VER" | sed -E 's/.*version ([0-9.]+).*/\1/')"
LEAN_TOOL="lean4@${LEAN_NUM}"

# ---- 选模式 ----
RESTORE=()
[ "${PROOF_RESTORE:-0}" = "1" ] && RESTORE=(--restore)
if [ "${CPPCI_OFFLINE:-0}" != 1 ] && [ -n "$DEEPSEEK_API_KEY" ]; then
  MODE=prove
elif [ -f "$PROOF_DIR/mock_proofs.json" ]; then
  MODE=mock
else
  MODE=check
fi
say "proof: mode=$MODE dir=$PROOF_DIR model=${DEEPSEEK_MODEL:-?} restore=${PROOF_RESTORE:-0}"

# ---- 执行（python 负责 build/填充/校验/明细 json） ----
python3 scripts/deepseek_lean.py "$MODE" --dir "$PROOF_DIR" ${RESTORE[@]+"${RESTORE[@]}"} 2>&1 | tee -a "$LOG"
RC=${PIPESTATUS[0]}
STATUS="$(python3 - <<'PY'
import json
try:
    print(json.load(open("reports/lean_proof.json", encoding="utf-8")).get("status", "fail"))
except Exception:
    print("fail")
PY
)"
NOTES="$(python3 - <<'PY'
import json
try:
    print(json.load(open("reports/lean_proof.json", encoding="utf-8")).get("notes", ""))
except Exception:
    print("")
PY
)"

# 把每个靶子的结果写进 cases（aggregate 会汇总到 proof.json）
python3 - "$CASE_FILE" <<'PY' 2>/dev/null
import json, sys
case_file = sys.argv[1]
try:
    data = json.load(open("reports/lean_proof.json", encoding="utf-8"))
except Exception:
    sys.exit(0)
with open(case_file, "a", encoding="utf-8") as fh:
    for t in data.get("targets", []):
        st = "pass" if t.get("accepted") else "fail"
        fh.write("%s\t%s\t%s\n" % (t.get("id", "target"), st,
                 "attempts=%s source=%s" % (t.get("attempts", 0), t.get("source", "?"))))
    for fs in data.get("final_files", []):
        fh.write("file:%s\tpass\tsha256=%s\n" % (fs.get("path", "?"), (fs.get("sha256") or "")[:16]))
PY

if [ "$RC" -eq 0 ] && [ "$STATUS" = "pass" ]; then
  say "proof: PASS（${NOTES}）"
  lane_finish "$lane" "$LEAN_TOOL" pass "$(( $(date +%s) - start ))" "mode=$MODE model=${DEEPSEEK_MODEL:-?}"
  exit 0
elif [ "$STATUS" = "skip" ]; then
  [ "$STRICT" = "1" ] && fail_lane "mode=$MODE skip（STRICT=1）: $NOTES"
  skip_lane "mode=$MODE skip: $NOTES"
else
  fail_lane "mode=$MODE 未通过: $NOTES"
fi
