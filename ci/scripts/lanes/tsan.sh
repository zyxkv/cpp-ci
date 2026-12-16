#!/usr/bin/env bash
# lane: tsan — ThreadSanitizer（默认关闭；并发项目置 TSAN=1）
set -uo pipefail
. "$(dirname "$0")/../common.sh"
lane=tsan; start=$(date +%s); lane_init "$lane"
if [ "${TSAN:-0}" != "1" ]; then
  lane_finish "$lane" clang skip 0 "TSAN=0（无并发/未启用）"
  exit 0
fi
need_tool cmake || { lane_finish "$lane" cmake skip 0 "cmake missing"; exit 0; }
SAN="-fsanitize=thread -g"
B="$BUILD_DIR-tsan"; LOG="$LOGS/tsan.log"; : > "$LOG"
JOBS="${JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
if cmake -S "$SRC_DIR" -B "$B" -G "$CMAKE_GENERATOR" -DCMAKE_BUILD_TYPE=Debug      -DCMAKE_C_COMPILER="$DEFAULT_CC" -DCMAKE_CXX_COMPILER="$DEFAULT_CXX"      -DCMAKE_C_FLAGS="$WARN_FLAGS $SAN" -DCMAKE_CXX_FLAGS="$WARN_FLAGS $SAN"      -DCMAKE_EXE_LINKER_FLAGS="$SAN" >>"$LOG" 2>&1    && cmake --build "$B" -j "$JOBS" >>"$LOG" 2>&1    && ( cd "$B" && run_timeout "${TEST_TIMEOUT_S:-120}" ctest --output-on-failure ) >>"$LOG" 2>&1; then
  case_result "tsan" pass "no data race"
  status=pass
else
  case_result "tsan" fail "race/test failure（见 ${LOG}）"
  status=fail
fi
lane_finish "$lane" clang "$status" "$(( $(date +%s) - start ))" "ThreadSanitizer"
exit "$([ "$status" = pass ] && echo 0 || echo 1)"
