#!/usr/bin/env bash
# lane: coverage — LLVM 覆盖率（clang + llvm-cov）
set -uo pipefail
. "$(dirname "$0")/../common.sh"
lane=coverage; start=$(date +%s); lane_init "$lane"
if [ "${COVERAGE:-0}" != "1" ]; then lane_finish "$lane" llvm-cov skip 0 "COVERAGE=0"; exit 0; fi
LLVM_BIN="${LLVM_BIN:-/opt/homebrew/opt/llvm/bin}"
export PATH="$LLVM_BIN:$PATH"
need_tool llvm-cov || { lane_finish "$lane" llvm-cov skip 0 "llvm-cov missing"; exit 0; }
need_tool llvm-profdata || { lane_finish "$lane" llvm-profdata skip 0 "llvm-profdata missing"; exit 0; }
COV="-fprofile-instr-generate -fcoverage-mapping"
B="$BUILD_DIR-cov"; LOG="$LOGS/coverage.log"; : > "$LOG"
JOBS="${JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
if ! cmake -S "$SRC_DIR" -B "$B" -G "$CMAKE_GENERATOR" -DCMAKE_BUILD_TYPE=Debug      -DCMAKE_C_COMPILER="$DEFAULT_CC" -DCMAKE_CXX_COMPILER="$DEFAULT_CXX"      -DCMAKE_C_FLAGS="$WARN_FLAGS $COV" -DCMAKE_CXX_FLAGS="$WARN_FLAGS $COV"      -DCMAKE_EXE_LINKER_FLAGS="$COV" >>"$LOG" 2>&1; then
  case_result "coverage_build" fail "configure failed（见 ${LOG}）"
  lane_finish "$lane" llvm-cov fail "$(( $(date +%s) - start ))" "configure failed"
  exit 1
fi
if ! cmake --build "$B" -j "$JOBS" >>"$LOG" 2>&1; then
  case_result "coverage_build" fail "build failed（见 ${LOG}）"
  lane_finish "$lane" llvm-cov fail "$(( $(date +%s) - start ))" "build failed"
  exit 1
fi
( cd "$B" && LLVM_PROFILE_FILE="cov-%p.profraw" run_timeout "${TEST_TIMEOUT_S:-120}" ctest --output-on-failure ) >>"$LOG" 2>&1 || true
if ! ( cd "$B" && llvm-profdata merge -sparse ./*.profraw -o cov.profdata ) >>"$LOG" 2>&1; then
  case_result "profdata" skip "no profile data"
  lane_finish "$lane" llvm-cov skip "$(( $(date +%s) - start ))" "no profile"
  exit 0
fi
BIN="$(find "$B" -maxdepth 2 -type f -perm -111 -name 'test_*' | head -1)"
if [ -z "$BIN" ]; then
  case_result "coverage" fail "找不到测试二进制"
  lane_finish "$lane" llvm-cov fail "$(( $(date +%s) - start ))" "no test binary"
  exit 1
fi
( cd "$B" && llvm-cov report "$(basename "$BIN")" -instr-profile=cov.profdata ) > "$LOGS/coverage_report.txt" 2>>"$LOG"
TOTAL="$(grep -E '^TOTAL' "$LOGS/coverage_report.txt" | tail -1)"
LINE_PCT="$(echo "$TOTAL" | awk '{print $(NF-3)}' | tr -d '%')"
[ -z "$LINE_PCT" ] && LINE_PCT=0
if awk -v p="$LINE_PCT" -v m="${COVERAGE_MIN:-0}" 'BEGIN{exit !(p+0 >= m+0)}'; then
  case_result "line_coverage" pass "$LINE_PCT% >= ${COVERAGE_MIN:-0}%"
  status=pass
else
  case_result "line_coverage" fail "$LINE_PCT% < ${COVERAGE_MIN:-0}%"
  status=fail
fi
lane_finish "$lane" llvm-cov "$status" "$(( $(date +%s) - start ))" "line coverage $LINE_PCT%"
exit "$([ "$status" = pass ] && echo 0 || echo 1)"
