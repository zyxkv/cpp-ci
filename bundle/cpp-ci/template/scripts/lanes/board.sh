#!/usr/bin/env bash
set -uo pipefail
. "$(dirname "$0")/../common.sh"
. "$STD_ROOT/scripts/cross_build.sh"
lane=board; start=$(date +%s); lane_init "$lane"
status=fail
: > "$LOGS/board.log"
if [[ -z "$BOARD_HOST" || -z "$BOARD_TESTS" ]]; then
  case_result config fail "Set BOARD_HOST and BOARD_TESTS explicitly"
elif ! cross_build --clean-first; then
  case_result cross fail "See $LOGS/board.log"
else
  case_result cross pass "$CROSS_TARGET $CROSS_OUT"
  if python3 "$STD_ROOT/scripts/board.py" "$CROSS_OUT" "$CROSS_TARGET" \
      "$BOARD_HOST" "$BOARD_TESTS" "$BOARD_LIBS" "$BOARD_TIMEOUT_S" \
      >> "$CASE_FILE" 2>> "$LOGS/board.log"; then
    status=pass
  elif [[ $(wc -l < "$CASE_FILE") -eq 1 ]]; then
    case_result execution fail "See $LOGS/board.log"
  fi
fi
lane_finish "$lane" ssh "$status" "$(( $(date +%s) - start ))" "Linux target tests ($CROSS_TARGET)"
[[ "$status" == pass ]]
