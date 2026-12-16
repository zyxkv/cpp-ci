#!/usr/bin/env bash
# lane: cross — zig 交叉编译（对 ZIG_TARGETS 逐个编译 C + C++ 源文件并尝试链接）
#
# 交叉产物在本机不可运行：本 lane 只证明「能编 / 能链接」，不冒充跑过测试。
# 报告：reports/cross.json + reports/cases_cross.tsv + reports/logs/cross.log
set -uo pipefail
. "$(dirname "$0")/../common.sh"
lane=cross; start=$(date +%s); lane_init "$lane"
if [ "${CROSS:-1}" != "1" ]; then lane_finish "$lane" zig skip 0 "CROSS=0"; exit 0; fi
if [[ "$CROSS_MODE" == cmake || ( "$CROSS_MODE" == auto && "$SRC_DIR" != sample ) ]]; then
  . "$STD_ROOT/scripts/cross_build.sh"
  if cross_build; then
    case_result "$CROSS_TARGET:build" pass "$CROSS_OUT"
    case_result "$CROSS_TARGET:run" skip "compile and link only"
    lane_finish "$lane" cmake pass "$(( $(date +%s) - start ))" "$CROSS_TARGET ($CROSS_OUT)"
    exit 0
  fi
  case_result "$CROSS_TARGET:build" fail "see $LOGS/cross.log"
  lane_finish "$lane" cmake fail "$(( $(date +%s) - start ))" "cross build failed"
  exit 1
fi
if [[ "$CROSS_MODE" != auto && "$CROSS_MODE" != sample ]]; then die "unknown CROSS_MODE"; fi
if ! have zig; then lane_finish "$lane" zig skip 0 "zig missing"; exit 0; fi
case_result "zig:version" pass "$(zig version 2>/dev/null | head -1)"

LOG="$LOGS/cross.log"; : > "$LOG"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
CSTD="-std=c${C_STANDARD:-11}"
CXXSTD="-std=c++${CPP_STANDARD:-20}"
OVERALL=pass

for target in ${ZIG_TARGETS}; do
  tag="${target//[^A-Za-z0-9]/_}"
  dc="$TMP/$tag"; mkdir -p "$dc"
  say "cross: $target"
  # C TU
  if zig cc -target "$target" -O2 $WARN_FLAGS -I "$SRC_DIR/src" $CSTD -c "$SRC_DIR/src/ringbuf.c" -o "$dc/ringbuf.o" >>"$LOG" 2>&1; then
    case_result "$target:c" pass "$(file -b "$dc/ringbuf.o" | cut -c1-70)"
  else
    case_result "$target:c" fail "zig cc 失败（见 ${LOG}）"; OVERALL=fail; continue
  fi
  # C++ TU
  if zig c++ -target "$target" -O2 $WARN_FLAGS -I "$SRC_DIR/src" -I "$SRC_DIR/cpp" $CXXSTD -c "$SRC_DIR/cpp/mathx.cpp" -o "$dc/mathx.o" >>"$LOG" 2>&1; then
    case_result "$target:cxx" pass "$(file -b "$dc/mathx.o" | cut -c1-70)"
  else
    case_result "$target:cxx" fail "zig c++ 失败（见 ${LOG}）"; OVERALL=fail; continue
  fi
  # 链接：C 测试可执行 + C++ 测试可执行
  if zig cc -target "$target" -O2 -I "$SRC_DIR/src" $CSTD "$SRC_DIR/tests/test_ringbuf.c" "$dc/ringbuf.o" -o "$dc/test_ringbuf" >>"$LOG" 2>&1; then
    case_result "$target:link_c" pass "$(file -b "$dc/test_ringbuf" | cut -c1-70)"
  else
    case_result "$target:link_c" fail "链接失败（见 ${LOG}）"; OVERALL=fail
  fi
  if zig c++ -target "$target" -O2 -I "$SRC_DIR/src" -I "$SRC_DIR/cpp" $CXXSTD \
       "$SRC_DIR/tests/test_mathx.cpp" "$dc/mathx.o" "$dc/ringbuf.o" -o "$dc/test_mathx" >>"$LOG" 2>&1; then
    case_result "$target:link_cxx" pass "$(file -b "$dc/test_mathx" | cut -c1-70)"
  else
    case_result "$target:link_cxx" fail "链接失败（见 ${LOG}）"; OVERALL=fail
  fi
  # LTO：zig 在非 Darwin target 上用 LLD，支持 LTO（Darwin target 报 "LTO requires using LLD"）
  if zig cc -target "$target" -O2 -flto -I "$SRC_DIR/src" $CSTD -c "$SRC_DIR/src/ringbuf.c" -o "$dc/ringbuf-lto.o" >>"$LOG" 2>&1; then
    case_result "$target:lto" pass "-flto 可编译"
  else
    case_result "$target:lto" fail "-flto 不被接受（见 ${LOG}）"
  fi
  # 运行：交叉产物不能在本机执行，明确 skip，不冒充通过
  case "$target" in
    *linux*|*windows*|*freebsd*|*wasi*)
      case_result "$target:run" skip "交叉产物不可在本机运行（运行时行为未验证）" ;;
    *)
      case_result "$target:run" skip "target 与 host 不同，未验证运行" ;;
  esac
done

lane_finish "$lane" "zig" "$OVERALL" "$(( $(date +%s) - start ))" "zig 交叉编译: ${ZIG_TARGETS}（不可运行，仅编译/链接）"
exit "$([ "$OVERALL" = pass ] && echo 0 || echo 1)"
