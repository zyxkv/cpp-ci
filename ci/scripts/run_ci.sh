#!/usr/bin/env bash
# ci/scripts/run_ci.sh — 通用 C/C++ CI 调度器
#
# 档位：
#   fast  = format, build, test                     （本地开发常用，秒级）
#   full  = fast + lint, sanitize[, tsan]           （PR/合并前）
#   all   = full + coverage, compilers[, proof]     （nightly/发布）
#   proof = 只跑 Lean 形式化证明（DeepSeek 辅助）
#
# 单 lane：./scripts/run_ci.sh <lane>  （format/build/test/lint/sanitize/tsan/coverage/compilers/cross/proof）
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

TIER="${1:-full}"
shift || true

LANES_FAST="format build test"
LANES_FULL="$LANES_FAST lint sanitize"
[ "${TSAN:-0}" = "1" ] && LANES_FULL="$LANES_FULL tsan"
LANES_ALL="$LANES_FULL"
[ "${COVERAGE:-0}" = "1" ] && LANES_ALL="$LANES_ALL coverage"
LANES_ALL="$LANES_ALL compilers cross"
[ "${PROOF_ENABLED:-0}" = "1" ] && LANES_ALL="$LANES_ALL proof"

case "$TIER" in
  fast) LANES="$LANES_FAST" ;;
  full) LANES="$LANES_FULL" ;;
  all)  LANES="$LANES_ALL" ;;
  *)    LANES="$TIER" ;;
esac

# 每次运行清空上一次的 lane 产物，避免 stale reports 混进本次 summary
rm -f "$REPORTS"/*.json "$REPORTS"/cases_*.tsv

START=$(date +%s)
FAIL=0
for lane in $LANES; do
  script="$STD_ROOT/scripts/lanes/${lane}.sh"
  if [ ! -f "$script" ]; then warn "未知 lane: ${lane}（缺 ${script}）"; FAIL=1; continue; fi
  say "================ lane: $lane ================"
  bash "$script" || FAIL=1
done

say "================ 聚合门禁 ================"
REQUIRED_LANES="${REQUIRED_LANES:-$LANES}"
export STRICT REQUIRED_LANES
python3 "$STD_ROOT/scripts/aggregate.py"
RC=$?
TOTAL=$(( $(date +%s) - START ))
say "CI tier=$TIER 完成：$([ $RC -eq 0 ] && echo PASS || echo FAIL)（${TOTAL}s）"
[ "$FAIL" -ne 0 ] && RC=1
exit "$RC"
