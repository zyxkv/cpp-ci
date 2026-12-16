---
name: cpp-ci
description: Use when working on any C or C++ codebase and you need a standard, layered verification pipeline: warnings-as-errors build, clang-format/clang-tidy/cppcheck, ASan/UBSan/TSan, ctest, coverage, compiler matrix (clang/gcc/zig), zig cross-compilation, or Lean 4 formal proofs (optionally DeepSeek-assisted). The bundled cppci CLI installs a ready project-agnostic CI (cppci init) and runs fast/full/all gates (cppci run). Prefer this skill over ad-hoc compiler commands for C/C++ build, test, sanitizer, lint, cross-compile, or formal-verification work.
---

# C/C++ CI toolkit (skill + cppci tool)

This skill bundles three things, all inside this directory:

| Path | Purpose |
| --- | --- |
| `bin/cppci` | CLI tool (also on PATH as `cppci`): doctor / init / run / status / proof / self-check |
| `template/` | project-agnostic CI: `ci.conf`, Makefile, `scripts/` (10 lanes), CMake sample, Lean project |
| `references/` | overview + compiler matrix + Lean/DeepSeek module docs |

## When to use

- Start or adopt a C/C++ project and need a standard gate set.
- User asks for CI, sanitizers, clang-tidy, coverage, cross-compile (zig), clangd setup, or formal verification (Lean/QCP).
- Debugging build/lint/sanitizer failures that should be reproducible and reported.

## Workflow (run these, don't improvise)

1. `cppci doctor` — toolchain check. Required tools missing? Show the printed `brew install` hint and stop/ask.
2. `cppci init <project>` — installs `<project>/ci`; auto-detects the CMake project name and source dir.
3. Iterate with `cppci run fast` (~1 s: format + build + test).
4. Before PR: `cppci run full` (~2 s: + lint + sanitize).
5. Release/nightly: `cppci run all` (~15 s: + compiler matrix + zig cross, optional proof).
6. Report evidence from `<project>/ci/reports/summary.md` (PASS/FAIL + per-lane JSON).

Any tier/lane can be run directly: `cppci run proof`, `cppci run compilers`, `cppci run cross`.

## Rules

- **Evidence over claims**: only report success on exit code 0 / `总体: PASS`.
- **Sanitizers require clang**: zig has no working ASan runtime on macOS and its TSan can miss races; gcc has no TSan on macOS. The matrix lane records these as advisory skips (`MATRIX_ADVISORY=0` makes them fail).
- **clangd is not a compiler**: it reads CMake-generated `compile_commands.json` (build lane). Never point clangd at `zig cc -MJ` output.
- **Cross artifacts are compile-only**: `cross` proves they build, not that they run (lane marks run as skip). Run them in QEMU/container/real target.
- **Proof module**: `cppci proof` runs Lean 4 check; with `DEEPSEEK_API_KEY` it asks DeepSeek for proofs and feeds errors back; without a key it uses offline mock. Only results that pass `lake build` with no `sorry`/`admit` are accepted. Never accept or hand-write `sorry` into artifacts.
- **Non-CMake projects**: `init --force` installs files, but the build/test lanes assume CMake; adapt `ci/scripts/lanes/{build,test}.sh` first.
- Don't loop `all` in tight iterations; use `fast`/`full`.

## Configuration and artifacts

- Config: `<project>/ci/ci.conf` (all values env-overridable: `PROOF_ENABLED=1 cppci run all`, `MATRIX_ADVISORY=0 cppci run all`, `DEFAULT_CC=gcc cppci run fast`).
- Local overrides: `<project>/ci/ci.conf.local` (kept on `init --force`).
- Reports: `<project>/ci/reports/summary.md`, `result.json`, per-lane `*.json`, logs in `reports/logs/`.

## References

- `references/overview.md` — design, tiers, flowchart, mapping to the original QCP verify-ci pipeline.
- `references/compiler-matrix.md` — measured clang/gcc/zig matrix, sanitizer support, zig cross targets, clangd guidance, compile-option recommendations.
- `references/lean-deepseek.md` — DeepSeek + Lean 4 proof module: architecture, prompt/retry strategy, safety rules, QCP integration, costs/limits.

## Limits

- Build system support is CMake today (C and C++).
- MSVC/Windows is not covered locally; the template ships a GitHub Actions example (`template/.github/workflows/ci.yml`) — add a `windows-latest` MSVC job there.
- The template's sample project is for self-check only; `cppci init` does not copy it into your project.
