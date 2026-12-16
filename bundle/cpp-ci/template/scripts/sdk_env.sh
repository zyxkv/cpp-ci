#!/usr/bin/env bash
# sdk_env.sh — 选一个"当前 ld 真能链接"的 macOS SDK。
#
# 不同版本的 SDK 和链接器可能不兼容，逐一探测可用的组合。
# 用法：
#   bash scripts/sdk_env.sh shell     # 输出 export 语句，供 eval 使用（lib.sh 用）
#   bash scripts/sdk_env.sh sdkroot   # 只打印 SDK 路径
#   bash scripts/sdk_env.sh target    # 只打印 MACOSX_DEPLOYMENT_TARGET
set -u
mode="${1:-shell}"

if [ "$(uname -s)" != "Darwin" ]; then
  exit 0
fi

sdk_root="/Library/Developer/CommandLineTools/SDKs"
os_ver="$(sw_vers -productVersion 2>/dev/null || echo 0)"
os_major="${os_ver%%.*}"

chosen=""
probe_dir="$(mktemp -d)" || exit 1
trap 'rm -rf "$probe_dir"' EXIT
probe_c="$probe_dir/probe.c"
probe_out="$probe_dir/probe.out"
if printf "int main(void){return 0;}\n" > "$probe_c" 2>/dev/null; then
  for d in $(ls -d "$sdk_root"/MacOSX*.sdk 2>/dev/null | sort -r); do
    if clang -isysroot "$d" "$probe_c" -o "$probe_out" >/dev/null 2>&1; then
      chosen="$d"
      break
    fi
  done
fi

case "$mode" in
  sdkroot) [ -n "$chosen" ] && printf "%s\n" "$chosen" ;;
  target)  printf "%s.0\n" "$os_major" ;;
  shell|*)
    if [ -n "$chosen" ]; then
      printf "export SDKROOT=%s\n" "$chosen"
      printf "export MACOSX_DEPLOYMENT_TARGET=%s.0\n" "$os_major"
    fi
    ;;
esac
exit 0