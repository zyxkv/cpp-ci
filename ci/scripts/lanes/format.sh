#!/usr/bin/env bash
# lane: format — clang-format 风格检查（不改文件）
set -uo pipefail
. "$(dirname "$0")/../common.sh"
lane=format; start=$(date +%s); lane_init "$lane"
if [ "${FORMAT:-1}" != "1" ]; then lane_finish "$lane" clang-format skip 0 "FORMAT=0"; exit 0; fi
if ! have clang-format; then
  case_result "clang-format" skip "not installed"
  lane_finish "$lane" clang-format skip "$(( $(date +%s) - start ))" "clang-format missing"
  exit 0
fi
files="$(list_sources)"
if [ -z "$files" ]; then
  case_result "sources" skip "no C/C++ files"
  lane_finish "$lane" clang-format skip "$(( $(date +%s) - start ))" "no sources"
  exit 0
fi
bad=0
for f in $files; do
  if clang-format --style="file:$STD_ROOT/.clang-format" --dry-run --Werror "$f" >/dev/null 2>&1; then
    case_result "$f" pass "formatted"
  else
    case_result "$f" fail "needs clang-format -i"
    bad=1
  fi
done
status=pass; [ "$bad" -ne 0 ] && status=fail
lane_finish "$lane" clang-format "$status" "$(( $(date +%s) - start ))" "clang-format dry-run"
exit "$([ "$status" = pass ] && echo 0 || echo 1)"