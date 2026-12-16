#!/usr/bin/env bash
# ci/scripts/common.sh — 通用 C/C++ CI 公共库（配置 / 报告 / 超时 / 工具探测）
set -uo pipefail

STD_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$STD_ROOT"

# PATH：Homebrew / GNU make / 用户本地
export CTEST_NO_TESTS_ACTION=error
export PATH="$HOME/.local/share/cppci/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/opt/homebrew/opt/make/libexec/gnubin:/opt/homebrew/opt/llvm/bin:$HOME/.local/bin:$PATH"

# macOS SDK 兜底（CLT/OS 版本错配时自动选可用 SDK）
if [ -f "$STD_ROOT/scripts/sdk_env.sh" ] && [ "$(uname -s)" = "Darwin" ] && [ -z "${SDKROOT:-}" ]; then
  _sdk="$(bash "$STD_ROOT/scripts/sdk_env.sh" shell 2>/dev/null || true)"
  [ -n "$_sdk" ] && eval "$_sdk"
fi

# 加载配置：ci.conf.local 覆盖 ci.conf
[ -f "$STD_ROOT/ci.conf" ] && . "$STD_ROOT/ci.conf"
[ -f "$STD_ROOT/ci.conf.local" ] && . "$STD_ROOT/ci.conf.local"

REPORTS="$STD_ROOT/reports"
LOGS="$REPORTS/logs"
mkdir -p "$REPORTS" "$LOGS"

have() { command -v "$1" >/dev/null 2>&1; }
say()  { printf "[%s] %s\n" "$(date +%H:%M:%S)" "$*"; }
warn() { printf "[%s] WARN: %s\n" "$(date +%H:%M:%S)" "$*" >&2; }
die()  { printf "[%s] FATAL: %s\n" "$(date +%H:%M:%S)" "$*" >&2; exit 2; }

# 工具缺失时：STRICT=1 失败，否则 skip（带原因）
need_tool() {
  local t="$1"
  local why="${2:-}"
  if have "$t"; then return 0; fi
  if [ "${STRICT:-0}" = "1" ]; then die "缺少工具: $t ${why}"; fi
  warn "跳过：缺少工具 $t ${why}"
  return 1
}

# 带超时执行：run_timeout <secs> <cmd...>
run_timeout() {
  local secs="$1"; shift
  python3 - "$secs" "$@" <<'PY'
import subprocess, sys
secs = float(sys.argv[1]); cmd = sys.argv[2:]
try:
    p = subprocess.run(cmd, timeout=secs)
    sys.exit(p.returncode)
except subprocess.TimeoutExpired:
    sys.exit(124)
PY
}

# ---- lane 报告（每个 lane 一个 json；cases 记录细项） ----
CASE_FILE=""
lane_init() { CASE_FILE="$REPORTS/cases_$1.tsv"; : > "$CASE_FILE"; }
case_result() {
  printf "%s\t%s\t%s\n" "$1" "$2" "$3" >> "$CASE_FILE"
  if [ "$2" != "pass" ] && [ "$2" != "skip" ]; then FAILED=1; fi
}
lane_finish() {
  local lane="$1" tool="$2" status="$3" dur="$4" note="${5:-}"
  local ver=""
  case "$tool" in
    clang|gcc|zig) ver="$("$tool" --version 2>/dev/null | head -1)" ;;
    cmake) ver="$(cmake --version 2>/dev/null | head -1)" ;;
    *) ver="$tool" ;;
  esac
  python3 - "$lane" "$tool" "$ver" "$status" "$dur" "$CASE_FILE" "$note" >/dev/null <<'PY'
import json, sys
lane, tool, ver, status, dur, case_file, note = sys.argv[1:8]
cases = []
for line in open(case_file, encoding="utf-8"):
    p = line.rstrip("\n").split("\t")
    if len(p) == 3:
        cases.append({"name": p[0], "status": p[1], "detail": p[2]})
json.dump({"lane": lane, "tool": tool, "tool_version": ver, "status": status,
           "duration_s": float(dur), "notes": note, "cases": cases},
          open("reports/%s.json" % lane, "w", encoding="utf-8"), indent=1)
PY
  say "lane $lane: $status ($note)"
}
# 枚举项目源码（排除 ci 自身、构建产物、VCS/依赖目录与生成文件）
list_sources() {
  find "$SRC_DIR" -type f \( -name '*.c' -o -name '*.h' -o -name '*.cc' -o -name '*.cpp' -o -name '*.cxx' -o -name '*.hpp' -o -name '*.hh' \) \
    -not -path "$STD_ROOT/*" \
    -not -path "*/.git/*" -not -path "*/.cache/*" -not -path "*/node_modules/*" \
    -not -path "*/build/*" -not -path "*/build-*/*" -not -path "*/CMakeFiles/*" \
    -not -path "*/reports/*" \
    | sort
}

# Reconfigure both launchers explicitly so an old CMake cache cannot keep them on.
cache_args() {
  local launcher=""
  rm -f "$LOGS/$lane.ccache" "$LOGS/$lane-cache.txt"
  unset CCACHE_STATSLOG
  case "$CACHE_MODE" in
    auto|required)
      launcher="$(command -v ccache || true)"
      if [[ "$CACHE_MODE" == required && -z "$launcher" ]]; then
        warn "CACHE_MODE=required: ccache missing"; return 1
      fi ;;
    off) ;;
    *) warn "unknown CACHE_MODE: $CACHE_MODE"; return 1 ;;
  esac
  CACHE_ARGS=("-DCMAKE_C_COMPILER_LAUNCHER=$launcher" "-DCMAKE_CXX_COMPILER_LAUNCHER=$launcher")
  if [[ -n "$launcher" ]]; then
    export CCACHE_STATSLOG="$LOGS/$lane.ccache"
    : > "$CCACHE_STATSLOG"
    say "ccache: $launcher"
  fi
}
cache_report() {
  if [[ -n "${CCACHE_STATSLOG:-}" && -f "$CCACHE_STATSLOG" ]]; then
    ccache --show-log-stats > "$LOGS/$lane-cache.txt" 2>&1 || warn "ccache statistics unavailable"
  fi
}
