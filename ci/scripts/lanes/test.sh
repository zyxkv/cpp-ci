#!/usr/bin/env bash
# lane: test — ctest（超时可配）
set -uo pipefail
. "$(dirname "$0")/../common.sh"
lane=test; start=$(date +%s); lane_init "$lane"
if [ ! -d "$BUILD_DIR" ]; then
  case_result "build_dir" fail "缺 ${BUILD_DIR}（先跑 build lane）"
  lane_finish "$lane" ctest fail "$(( $(date +%s) - start ))" "no build dir"
  exit 1
fi
LOG="$LOGS/test.log"; : > "$LOG"
( cd "$BUILD_DIR" && run_timeout "${TEST_TIMEOUT_S:-120}" ctest --output-on-failure ) >>"$LOG" 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then
  case_result "ctest" pass "all tests passed"
  status=pass
else
  case_result "ctest" fail "rc=${rc}（124=超时），见 $LOG"
  status=fail
fi
lane_finish "$lane" ctest "$status" "$(( $(date +%s) - start ))" "ctest"
exit "$([ "$status" = pass ] && echo 0 || echo 1)"
