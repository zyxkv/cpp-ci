# AGENTS.md

Instructions for AI coding agents (DeepSeek Harness, Codex, Cursor, Claude Code, …) working in **this repository** or **using it as a CI toolkit in another project**.

---

## 1. What this repository is

`cpp-ci` provides a **layered verification gate for C/C++ projects** and three delivery forms over one shared template:

| Path | Role |
| --- | --- |
| `ci/` | The CI template copied into a target project. Self-contained; never imports from `skill/` or `bundle/`. |
| `skill/cpp-ci/` | `SKILL.md` (when/how to run the gates) + `bin/cppci` (CLI) + `install.sh` / `build-bundle.sh`. |
| `bundle/cpp-ci/` | DeepSeek Harness plugin exposing the `cpp_ci` tool. **Generated payload** (`bin/`, `template/`, `references/`, `SKILL.md`) comes from `skill/` + `ci/`; do not hand-edit those. |

Only distribute reviewed template files listed in `ci/template.files`. Keep project fixtures, machine-specific config and run evidence out of the public tree.

Single source of truth: **`ci/`**. If you change a lane, a config key, or the sample, run `bash skill/cpp-ci/build-bundle.sh` afterwards so the plugin payload matches.

---

## 2. Use the gates — do not invent commands

Prefer the CLI over ad-hoc compiler invocations. Any of these is equivalent:

```bash
./skill/cpp-ci/bin/cppci <cmd>       # repo checkout
cppci <cmd>                          # after bash skill/cpp-ci/install.sh --no-bundle
```

| Goal | Command | Cost |
| --- | --- | --- |
| Check toolchain | `cppci doctor [--json]` | instant |
| Put CI into a project | `cppci init <dir>` (CMake; adds `<dir>/ci`, copies `.clang-format`/`.clang-tidy` if absent) | instant |
| Iterate while editing | `cppci run fast` | ~1 s |
| Before a PR | `cppci run full` | ~2 s |
| Release / nightly | `cppci run all` | ~17 s |
| One lane only | `cppci run <format\|build\|test\|lint\|sanitize\|tsan\|coverage\|compilers\|cross\|proof>` | varies |
| Read evidence | `cppci status [--json]` | instant |
| Verify the toolkit itself | `cppci self-check` | ~2 s |

`run`/`status`/`proof` operate on the current directory or an explicit `--ci <dir>`; `cppci init` then `cppci run fast` from inside the project is the normal flow.

---

## 3. Non-negotiable rules

1. **Report only observed outcomes.** Success means exit code 0 and `总体: PASS` / `overall: pass`. Never claim a lane passed because the command "looked fine".
2. **Never silence a failure.** Do not delete assertions, add `sorry`, relax `WARN_FLAGS`, or flip a lane to `0` to make the table green. Fix the code or report the failure.
3. **Skips are not passes.** A missing tool produces `skip`; say so explicitly, and prefer `STRICT=1` when validating.
4. **Sanitizers require clang.** macOS gcc has no TSan; zig has no working ASan runtime on macOS. Do not "fix" those lanes by switching compilers — they are advisory on purpose (`MATRIX_ADVISORY=0` makes gaps hard failures when you really need that).
5. **Never point `clangd` at zig output.** It consumes `<build>/compile_commands.json` produced by the `build` lane (CMake + clang). `zig cc -MJ` emits a JSON stream with zig-private flags and will mislead it.
6. **Cross artifacts are compile-only.** The `cross` lane proves they build; it marks execution skipped. Do not describe cross output as "verified to run".
7. **Proofs: kernel or nothing.** The `proof` lane accepts a result only when `lake build` succeeds with no `sorry`/`admit`. `DEEPSEEK_API_KEY` usage is optional; without it the lane runs `mock`/`check`. Never hand-edit a proof to `Admitted` and call it done.
8. **Prove the model is real only by review.** The Lean theorems describe an abstract model, not C semantics; state that boundary when reporting.

---

## 4. Working on the toolkit itself

```bash
# 1) edit ci/ (lanes, ci.conf, sample, proofs, docs)
# 2) verify on the sample project (never on a user's project)
cd ci && ./scripts/run_ci.sh fast
cd ci && ./scripts/run_ci.sh full
cd ci && PROOF_ENABLED=1 ./scripts/run_ci.sh all      # needs elan/Lean; mock proof otherwise
# 3) regenerate the plugin payload
bash skill/cpp-ci/build-bundle.sh
# 4) validate the bundle
cd bundle/cpp-ci && node --check lib/index.js
python3 -c "import json;[json.load(open(p)) for p in ('package.json','locale/en.json','locale/zh.json')]"
node --input-type=module -e "import('cpp-ci').then(m=>console.log(Object.keys(m)))"   # from a profile dir
# 5) full self-test incl. install into a sandbox home
DSH_HOME=/tmp/dsh-test BIN_DIR=/tmp/dsh-test/bin bash skill/cpp-ci/install.sh --check
```

Conventions:

- **Shell lanes** start with `set -uo pipefail`, source `scripts/common.sh`, and end with `lane_init` → `case_result` × N → `lane_finish`. A lane must exit non-zero on failure.
- **Report shape** is fixed: `reports/<lane>.json` with `lane, tool, tool_version, status, duration_s, notes, cases[]`; `cases[].status` ∈ `pass|fail|skip`.
- **New lane checklist**: clear PASS/FAIL criterion → relevant to the developer's change → seconds-scale → has a negative control → appears in `ci.conf` → documented in `ci/README.md`.
- **Config** keys are always `NAME="${NAME:-default}"` so environment overrides work. Local overrides go in `ci/ci.conf.local` (git-ignored).
- **Docs to update together**: `README.md`, `README.zh-CN.md`, `ci/README.md`, and `ci/docs/*` when a measured claim changes.
- **Don't commit** `reports/`, `build*/`, `.cache/`, `ci.conf.local`, or `*.o`.

---

## 5. Applying the toolkit to another repository

1. `cppci doctor` — if required tools are missing, show the printed install hint and stop.
2. `cppci init <project>` — for non-CMake projects use `--force` and adapt `ci/scripts/lanes/build.sh` / `test.sh` first.
3. Run `cppci run fast`; fix real findings rather than editing the config.
4. Escalate: `full` before handing work back; `all` only when the change touches compilers, cross-targets, coverage, or proofs.
5. CI wiring: copy `ci/.github/workflows/ci.yml` and keep the tier split — PR → `fast`, main → `full` with `STRICT=1`, nightly → `all`.

---

## 6. Troubleshooting map

| Symptom | Likely cause | Action |
| --- | --- | --- |
| `format` fails only in CI | local files not run through the template style | `clang-format -i -style="file:.clang-format" <files>` |
| `lint` reports "no checks enabled" | `.clang-tidy` not found next to sources | lanes pass `--config-file`; keep the file at project root (init copies it) |
| `build` can't find headers | `SRC_DIR` points at the wrong place | fix `ci/ci.conf`, or re-run `cppci init --force` |
| link error about missing SDK arch (macOS) | CLT/OS version mismatch | `source ci/scripts/sdk_env.sh` (lanes do it) or update CLT |
| `compilers` shows `gcc:tsan`/`zig:asan` failed | platform reality, see rule 4 | leave advisory, or `MATRIX_ADVISORY=0` to gate hard |
| `proof` skips | `PROOF_ENABLED=0` or no Lean | enable + `elan toolchain install stable` |
| Plugin shows "failed to enable" | bundle payload stale or bare import added | `bash skill/cpp-ci/build-bundle.sh`; keep `lib/index.js` dependency-free and run `node --check` |

---

## 7. Reporting format

When you finish a task, report:

- the exact command(s) run and the **observed** result (PASS/FAIL, per-lane table excerpt),
- what changed and where (files, lane names),
- anything still unverified (skipped lanes, cross artifacts not executed, proofs of the model rather than the code),
- the evidence paths (`<project>/ci/reports/summary.md`, `result.json`).

The board lane is explicit only. Use it with a trusted, authorized SSH alias and reviewed test executables. See ci/docs/linux-board.md. Validate the Codex install separately from DSH with bash codex/install.sh in an isolated CODEX_HOME and BIN_DIR.
