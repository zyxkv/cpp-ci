#!/usr/bin/env bash
# install.sh — 安装/更新 cpp-ci skill + cppci CLI（并重建 DSH 插件 bundle）
#
# 用法：
#   bash skill/cpp-ci/install.sh              # 装 skill + CLI，并重建 bundle
#   bash skill/cpp-ci/install.sh --check      # 装完跑 doctor + self-check
#   bash skill/cpp-ci/install.sh --no-bundle  # 只装 skill/CLI
#   DSH_HOME=/tmp/dsh BIN_DIR=/tmp/bin bash skill/cpp-ci/install.sh   # 沙箱安装
#   CI_TEMPLATE=/path/to/ci bash skill/cpp-ci/install.sh              # 自定义模板来源
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
CI_TEMPLATE="${CI_TEMPLATE:-$REPO/ci}"
DSH_HOME="${DSH_HOME:-$HOME/.dsh}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
DST="$DSH_HOME/skills/cpp-ci"
CHECK=0
BUILD_BUNDLE=1
for arg in "$@"; do
  case "$arg" in
    --check) CHECK=1 ;;
    --no-bundle) BUILD_BUNDLE=0 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "install: unknown argument: $arg" >&2; exit 2 ;;
  esac
done

[ -d "$CI_TEMPLATE" ] || {
  echo "install: 找不到 CI 模板目录：$CI_TEMPLATE（用 CI_TEMPLATE=... 指定）" >&2
  exit 2
}

echo "==> 安装 cpp-ci skill"
echo "    template : $CI_TEMPLATE"
echo "    skill    : $DST"
rm -rf "$DST"
mkdir -p "$DST/bin" "$DST/references"

cp "$HERE/SKILL.md" "$DST/SKILL.md"
cp "$HERE/bin/cppci" "$DST/bin/cppci"
chmod +x "$DST/bin/cppci"

# CI 模板（排除构建/报告产物）
rsync -a --exclude 'reports/' --exclude 'build/' --exclude 'build-*/' --exclude '.cache/' \
  --exclude '__pycache__/' --exclude 'ci.conf.local' --exclude '*.o' --exclude 'a.out' --exclude '.DS_Store' \
  "$CI_TEMPLATE/" "$DST/template/"

# 参考文档
[ -f "$CI_TEMPLATE/docs/compiler-matrix.md" ] && cp "$CI_TEMPLATE/docs/compiler-matrix.md" "$DST/references/"
[ -f "$CI_TEMPLATE/docs/lean-deepseek.md" ] && cp "$CI_TEMPLATE/docs/lean-deepseek.md" "$DST/references/"
[ -f "$CI_TEMPLATE/docs/ci-flow.png" ] && cp "$CI_TEMPLATE/docs/ci-flow.png" "$DST/references/flow.png"
[ -f "$REPO/README.md" ] && cp "$REPO/README.md" "$DST/references/overview.md"

mkdir -p "$BIN_DIR"
ln -sf "$DST/bin/cppci" "$BIN_DIR/cppci"
echo "==> skill 已安装，CLI：$BIN_DIR/cppci（若该目录不在 PATH，请自行加入）"

if [ "$BUILD_BUNDLE" = "1" ] && [ -x "$HERE/build-bundle.sh" ]; then
  bash "$HERE/build-bundle.sh" >/dev/null
  echo "==> DSH 插件 bundle 已重建：$REPO/bundle/cpp-ci"
  echo "    安装：Plugins → Add plugin → 选择该目录；或创造模式用 plugin_manager install_bundle"
fi

if [ "$CHECK" = "1" ]; then
  echo "==> doctor"
  PATH="$BIN_DIR:$PATH" "$BIN_DIR/cppci" doctor
  echo "==> self-check"
  PATH="$BIN_DIR:$PATH" "$BIN_DIR/cppci" self-check
fi
