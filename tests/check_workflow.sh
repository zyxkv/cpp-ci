#!/usr/bin/env bash
# Local integration test: disposable Codex install and an initialized CMake project.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
export CODEX_HOME="$sandbox/codex" BIN_DIR="$sandbox/bin" CCACHE_DIR="$sandbox/cache"
export STRICT=1 CACHE_MODE=required
cli="$BIN_DIR/cppci"
bash "$repo/codex/install.sh"
"$cli" doctor
cp -R "$repo/ci/sample" "$sandbox/project"
cd "$sandbox/project"
# An unreviewed source or local file must not enter the project template.
template="$CODEX_HOME/skills/cpp-ci/template"
touch "$template/scripts/extra.c" "$template/.env"
ln -s "$template/ci.conf" "$template/local-link"
"$cli" init .
test ! -e ci/scripts/extra.c
test ! -e ci/.env
test ! -L ci/local-link
"$cli" run fast
test -s ci/build/compile_commands.json
cmake --build ci/build --target clean
"$cli" run build
grep -Eq '^(direct_cache_hit|preprocessed_cache_hit)$' ci/reports/logs/build.ccache
CACHE_MODE=off "$cli" run build
test ! -e ci/reports/logs/build.ccache
"$cli" run cross
test -s ci/build-cross/*/test_mathx
expect_failure() {
  if "$cli" run "$@"; then echo "unexpected pass: $*" >&2; exit 1; fi
  "$cli" status --json | python3 -c 'import json,sys; assert json.load(sys.stdin)["overall"]=="fail"'
}
expect_failure cross CROSS_TARGET=invalid
expect_failure board BOARD_HOST= BOARD_TESTS=
expect_failure build REQUIRED_LANES=build,missing
sed '/^add_test/d' CMakeLists.txt > without-tests
mv without-tests CMakeLists.txt
"$cli" run build
expect_failure test
echo "Local workflow checks passed"
