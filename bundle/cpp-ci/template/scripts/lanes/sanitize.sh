#!/usr/bin/env bash
# lane: sanitize — ASan + UBSan（独立构建目录）
set -uo pipefail
. "$(dirname "$0")/../common.sh"
lane=sanitize; start=$(date +%s); lane_init "$lane"
if [ "${SANITIZE:-1}" != "1" ]; then lane_finish "$lane" clang skip 0 "SANITIZE=0"; exit 0; fi
need_tool cmake || { lane_finish "$lane" cmake skip 0 "cmake missing"; exit 0; }
SAN="-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -g"
B="$BUILD_DIR-asan"; LOG="$LOGS/sanitize.log"; : > "$LOG"
JOBS="${JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
if cmake -S "$SRC_DIR" -B "$B" -G "$CMAKE_GENERATOR" -DCMAKE_BUILD_TYPE=Debug      -DCMAKE_C_COMPILER="$DEFAULT_CC" -DCMAKE_CXX_COMPILER="$DEFAULT_CXX"      -DCMAKE_C_FLAGS="$WARN_FLAGS $SAN" -DCMAKE_CXX_FLAGS="$WARN_FLAGS $SAN"      -DCMAKE_EXE_LINKER_FLAGS="$SAN" -DCMAKE_SHARED_LINKER_FLAGS="$SAN" >>"$LOG" 2>&1    && cmake --build "$B" -j "$JOBS" >>"$LOG" 2>&1; then
  case_result "sanitize_build" pass "ASan+UBSan build"
else
  case_result "sanitize_build" fail "见 $LOG"
  lane_finish "$lane" clang fail "$(( $(date +%s) - start ))" "sanitizer build failed"
  exit 1
fi
if ( cd "$B" && run_timeout "${TEST_TIMEOUT_S:-120}" ctest --output-on-failure ) >>"$LOG" 2>&1; then
  case_result "sanitize_tests" pass "no sanitizer reports"
  status=pass
else
  case_result "sanitize_tests" fail "sanitizer report / test failure（见 ${LOG}）"
  status=fail
fi
lane_finish "$lane" clang "$status" "$(( $(date +%s) - start ))" "ASan+UBSan"
exit "$([ "$status" = pass ] && echo 0 || echo 1)"
