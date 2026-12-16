#!/usr/bin/env bash
# lane: lint — clang-tidy（基于 compile_commands.json）+ 可选 cppcheck
set -uo pipefail
. "$(dirname "$0")/../common.sh"
lane=lint; start=$(date +%s); lane_init "$lane"
if [ "${LINT:-1}" != "1" ]; then lane_finish "$lane" clang-tidy skip 0 "LINT=0"; exit 0; fi
if ! have clang-tidy; then
  case_result "clang-tidy" skip "not installed"
  lane_finish "$lane" clang-tidy skip "$(( $(date +%s) - start ))" "clang-tidy missing"
  exit 0
fi
DB="$BUILD_DIR/compile_commands.json"
if [ ! -f "$DB" ]; then
  case_result "compile_commands" fail "缺 ${DB}（先跑 build lane）"
  lane_finish "$lane" clang-tidy fail "$(( $(date +%s) - start ))" "no compile db"
  exit 1
fi
LOG="$LOGS/lint.log"; : > "$LOG"
files="$(list_sources)"
bad=0
for f in $files; do
  if clang-tidy -p "$BUILD_DIR" --config-file="$STD_ROOT/.clang-tidy" --quiet "$f" >>"$LOG" 2>&1; then
    case_result "$f" pass "clang-tidy clean"
  else
    case_result "$f" fail "clang-tidy findings (见 $LOG)"
    bad=1
  fi
done
if have cppcheck; then
  if cppcheck --project="$DB" --enable=warning,performance,portability --error-exitcode=1 --inline-suppr --quiet >>"$LOG" 2>&1; then
    case_result "cppcheck" pass "clean"
  else
    case_result "cppcheck" fail "findings (见 $LOG)"
    bad=1
  fi
fi
status=pass; [ "$bad" -ne 0 ] && status=fail
lane_finish "$lane" clang-tidy "$status" "$(( $(date +%s) - start ))" "clang-tidy+cppcheck"
exit "$([ "$status" = pass ] && echo 0 || echo 1)"