#!/usr/bin/env bash
# lane: build — 默认编译器编译（-Werror），产出 compile_commands.json
set -uo pipefail
. "$(dirname "$0")/../common.sh"
lane=build; start=$(date +%s); lane_init "$lane"
need_tool cmake || { lane_finish "$lane" cmake skip 0 "cmake missing"; exit 0; }
JOBS="${JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
LOG="$LOGS/build.log"; : > "$LOG"
EXTRA=()
[ -n "$CMAKE_EXTRA_ARGS" ] && EXTRA=($CMAKE_EXTRA_ARGS)
if cache_args && cmake "${CACHE_ARGS[@]}" -S "$SRC_DIR" -B "$BUILD_DIR" -G "$CMAKE_GENERATOR" -DCMAKE_BUILD_TYPE=Debug -DCMAKE_EXPORT_COMPILE_COMMANDS=ON -DCMAKE_C_COMPILER="$DEFAULT_CC" -DCMAKE_CXX_COMPILER="$DEFAULT_CXX" -DCMAKE_C_FLAGS="$WARN_FLAGS" -DCMAKE_CXX_FLAGS="$WARN_FLAGS" ${EXTRA[@]+"${EXTRA[@]}"} >>"$LOG" 2>&1 && cmake --build "$BUILD_DIR" -j "$JOBS" >>"$LOG" 2>&1; then
  case_result "build" pass "$DEFAULT_CC/$DEFAULT_CXX -Werror"
  status=pass
else
  case_result "build" fail "见 $LOG"
  status=fail
fi
cache_report
lane_finish "$lane" "$DEFAULT_CC" "$status" "$(( $(date +%s) - start ))" "cmake build ($DEFAULT_CC)"
exit "$([ "$status" = pass ] && echo 0 || echo 1)"
