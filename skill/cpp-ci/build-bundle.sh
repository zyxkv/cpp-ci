#!/usr/bin/env bash
# build-bundle.sh — 用 ci/ 模板与 skill/ 源码重建 DSH 插件 bundle 的随包内容
# 生成：bundle/cpp-ci/{bin/cppci, template/, references/, SKILL.md}
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
CI_TEMPLATE="${CI_TEMPLATE:-$REPO/ci}"
BUNDLE="$REPO/bundle/cpp-ci"

[ -d "$CI_TEMPLATE" ] || { echo "build-bundle: 找不到模板 $CI_TEMPLATE" >&2; exit 2; }
[ -d "$BUNDLE" ] || { echo "build-bundle: 找不到 bundle 目录 $BUNDLE" >&2; exit 2; }

mkdir -p "$BUNDLE/bin" "$BUNDLE/references"
cp "$HERE/bin/cppci" "$BUNDLE/bin/cppci"
chmod +x "$BUNDLE/bin/cppci"
cp "$HERE/SKILL.md" "$BUNDLE/SKILL.md"

rsync -a --delete --exclude 'reports/' --exclude 'build/' --exclude 'build-*/' --exclude '.cache/' \
  --exclude '__pycache__/' --exclude 'ci.conf.local' --exclude '*.o' --exclude 'a.out' --exclude '.DS_Store' \
  "$CI_TEMPLATE/" "$BUNDLE/template/"

[ -f "$CI_TEMPLATE/docs/compiler-matrix.md" ] && cp "$CI_TEMPLATE/docs/compiler-matrix.md" "$BUNDLE/references/"
[ -f "$CI_TEMPLATE/docs/lean-deepseek.md" ] && cp "$CI_TEMPLATE/docs/lean-deepseek.md" "$BUNDLE/references/"
[ -f "$CI_TEMPLATE/docs/ci-flow.png" ] && cp "$CI_TEMPLATE/docs/ci-flow.png" "$BUNDLE/references/flow.png"
[ -f "$REPO/README.md" ] && cp "$REPO/README.md" "$BUNDLE/references/overview.md"

echo "bundle ready: $BUNDLE"
