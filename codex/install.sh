#!/usr/bin/env bash
# Install only the Codex skill and its CLI. Reinstall to refresh the snapshot.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
skills="${CODEX_HOME:-$HOME/.codex}/skills"
dest="$skills/cpp-ci"
bin="${BIN_DIR:-$HOME/.local/bin}"
mkdir -p "$skills" "$bin"
if [[ -L "$dest" || ( -e "$dest" && ! -f "$dest/.cppci-managed" ) ]]; then
    echo "Unmanaged skill exists: $dest" >&2; exit 2
fi
if [[ -e "$bin/cppci" || -L "$bin/cppci" ]]; then
    [[ "$(readlink "$bin/cppci" || true)" == "$dest/bin/cppci" ]] ||
        { echo "Unmanaged command exists: $bin/cppci" >&2; exit 2; }
fi
stage=$(mktemp -d "$skills/.cppci.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/bin" "$stage/template"
mkdir -p "$stage/agents"
cp "$repo/codex/cpp-ci/SKILL.md" "$stage/"
cp "$repo/codex/cpp-ci/agents/openai.yaml" "$stage/agents/"
cp "$repo/skill/cpp-ci/bin/cppci" "$stage/bin/"
rsync -a --no-links --files-from="$repo/ci/template.files" "$repo/ci/" "$stage/template/"
touch "$stage/.cppci-managed"
"$stage/bin/cppci" --version
mkdir -p "$dest"
rsync -a --delete "$stage/" "$dest/"
if [[ ! -L "$bin/cppci" ]]; then ln -s "$dest/bin/cppci" "$bin/cppci"; fi
echo "$dest"
echo "$bin/cppci"
