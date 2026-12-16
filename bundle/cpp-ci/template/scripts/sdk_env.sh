#!/usr/bin/env bash
# sdk_env.sh — 选一个"当前 ld 真能链接"的 macOS SDK。
#
# 背景：macOS 27.2.1 + 旧 Command Line Tools（ld-1267）时，macOS 27.x SDK 的
# libSystem.B.tbd 含新架构 arm64e.x1-*，旧 ld 的 tapi 解析器不认识，
# 导致任何 C/C++ 程序链接失败（ld: tapi error: malformed file）。
# 升级 CLT（ld-27106.1+）后默认 SDK 即可用，本脚本会自动选到最高可用 SDK。
#
# 做法：从最高版本往下逐个做真实"编译+链接"探测，第一个成功者胜出；
# 不做缓存（一次探测 ~50ms，缓存反而会在 CLT 升级/文件替换的瞬间写进错误结果）。
#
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
probe_dir="${TMPDIR:-/tmp}"
probe_c="$probe_dir/verify-ci-sdk-probe.c"
probe_out="$probe_dir/verify-ci-sdk-probe.out"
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