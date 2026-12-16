# cpp-ci

![cpp-ci for C/C++ — cppci run full](docs/assets/cpp-ci-banner.jpg)

A **layered, evidence-first CI for C/C++ projects**, plus a CLI, a DeepSeek Harness skill, and a DSH plugin that install it for you.

It answers four questions with unambiguous PASS/FAIL instead of "it built":

| Question | Lane | Tool |
| --- | --- | --- |
| Is the code formatted and warning-clean? | `format`, `build` | clang-format, cmake + `-Werror` |
| Does it behave correctly? | `test`, `sanitize`, `tsan` | ctest, ASan/UBSan, TSan |
| Is the code statically sound? | `lint`, `coverage` | clang-tidy, cppcheck, llvm-cov |
| Does it build and prove everywhere it must? | `compilers`, `cross`, `proof` | clang/gcc/zig, zig cross-targets, Lean 4 (+ DeepSeek-assisted proofs) |

```text
fast    format → build → test                         ~1 s   every save / commit
full    fast + lint + sanitize (+ tsan)               ~2 s   pull request
all     full + compilers + cross (+ coverage/proof)  ~17 s   nightly / release
```

## Quick start

```bash
git clone https://github.com/zyxkv/cpp-ci.git
cd cpp-ci

# 1) Check your toolchain (prints exact brew/apt hints for anything missing)
./skill/cpp-ci/bin/cppci doctor

# 2) Put the CI into your own project (CMake; creates <project>/ci)
./skill/cpp-ci/bin/cppci init /path/to/your-project

# 3) Run the gates
cd /path/to/your-project
/path/to/cpp-ci/skill/cpp-ci/bin/cppci run fast
```

Prefer a command on your `PATH`? Install it once:

```bash
bash skill/cpp-ci/install.sh --check     # installs skill + CLI, rebuilds the plugin, then self-tests
cppci run fast                            # now available anywhere
```

No CMake? `cppci init --force` still writes the files, but `ci/scripts/lanes/{build,test}.sh` must be adapted to your build system first.

## Three ways to use it

| Form | Install | Best for |
| --- | --- | --- |
| **CLI** (`cppci`) | `bash skill/cpp-ci/install.sh --no-bundle` | any terminal, CI scripts, other editors |
| **DSH skill** | same command (writes `~/.dsh/skills/cpp-ci`) | telling a coding agent *when* and *how* to run the gates |
| **DSH plugin** (`cpp_ci` tool) | Plugins → **Add plugin** → select `bundle/cpp-ci` | driving the gates from a chat session |

All three share one template (`ci/`) and one CLI, so behaviour cannot drift.

### Install the DSH plugin

```bash
bash skill/cpp-ci/build-bundle.sh        # refresh bundle payload from ci/ (already committed)
```

Then, in DeepSeek Harness: **Plugins → Add plugin → local directory → `bundle/cpp-ci`**.
No mode switch is needed; the Creator flow can also install it with `plugin_manager` `install_bundle`.
Start a **new session** and the `cpp_ci` tool appears:

```text
cpp_ci { action: "doctor" }
cpp_ci { action: "init", dir: "/path/to/project" }
cpp_ci { action: "run",  dir: "/path/to/project", tier: "fast" }
cpp_ci { action: "status", dir: "/path/to/project" }
cpp_ci { action: "proof", dir: "/path/to/project", mock: true }
```

## What lands in your project

```text
your-project/
├── .clang-format .clang-tidy     # copied on init (only if absent)
└── ci/
    ├── ci.conf                   # the single source of truth
    ├── Makefile                  # make fast / full / all / proof
    ├── scripts/
    │   ├── run_ci.sh             # tier dispatcher
    │   ├── common.sh             # config, reports, timeouts, macOS SDK fallback
    │   ├── aggregate.py          # summary.md + result.json + exit code
    │   └── lanes/*.sh            # one file per lane
    ├── sample/                   # reference CMake project (C + C++ + ctest)
    ├── proofs/lean/              # Lean 4 project (9 theorems, 1 proof target)
    └── reports/                  # evidence (git-ignored)
```

Every lane writes `reports/<lane>.json`; `aggregate.py` rolls them into `reports/summary.md` and `reports/result.json`, and returns a non-zero exit code on failure. CI gates on the exit code, humans read the table.

## Configuration

Everything is `ci/ci.conf`, and every value is `${VAR:-default}` so environment variables win:

```bash
PROOF_ENABLED=1 cppci run all          # turn the Lean proof lane on
MATRIX_ADVISORY=0 cppci run all        # make known compiler gaps hard failures
DEFAULT_CC=gcc DEFAULT_CXX=g++ cppci run full
```

| Group | Keys |
| --- | --- |
| Source / build | `SRC_DIR`, `BUILD_SYSTEM`, `BUILD_DIR`, `CMAKE_GENERATOR`, `CMAKE_EXTRA_ARGS` |
| Language | `C_STANDARD`, `CPP_STANDARD`, `WARN_FLAGS` |
| Compilers | `DEFAULT_CC`, `DEFAULT_CXX`, `MATRIX_CC_LIST`, `ZIG_TARGETS`, `MATRIX_ADVISORY` |
| Test | `TEST_CMD`, `TEST_TIMEOUT_S` |
| Switches | `FORMAT`, `LINT`, `SANITIZE`, `TSAN`, `COVERAGE`, `COVERAGE_MIN`, `PROOF_ENABLED` |
| Proof | `PROOF_DIR`, `LEAN_JOBS`, `DEEPSEEK_MODEL`, `DEEPSEEK_BASE_URL`, `DEEPSEEK_MAX_ATTEMPTS` |
| Gate | `REQUIRED_LANES`, `STRICT` |

`ci/ci.conf.local` (git-ignored) overrides anything per machine.

## Compiler strategy

Use Clang for static analysis and sanitizers, GCC for portability checks, and Zig or a CMake toolchain for Linux cross-builds. Check actual compiler versions and per-case results using the [matrix guide](ci/docs/compiler-matrix.md). Keep clangd on the host CMake compilation database.

## Formal proofs (optional lane)

`ci/proofs/lean/` holds a Mathlib-free Lean 4 project modelling the sample ring buffer: 9 theorems (index bounds, size invariant, push/pop round-trip, FIFO order), one intentionally left as a `sorry` target.

```bash
cppci proof --mock     # offline: fill the target from a known-good proof, verify, restore
cppci proof            # with DEEPSEEK_API_KEY: ask DeepSeek, feed compiler errors back, retry
```

Hard rules: **only a proof that passes `lake build` with no `sorry`/`admit` is accepted**; the model's output is a *candidate*, the kernel is the judge. Details and trust boundary: [`ci/docs/lean-deepseek.md`](ci/docs/lean-deepseek.md).

## Requirements

Required: `python3`, `cmake` ≥ 3.20, `ninja` (or `Unix Makefiles`), `clang`/`clang++`, `clang-format`, `clang-tidy`.
Optional: `gcc`, `cppcheck`, `zig`, `llvm-cov`, Lean 4 via `elan`.

```bash
# macOS
brew install cmake ninja llvm clang-format cppcheck zig gcc
brew install elan-init && elan toolchain install stable && elan default stable   # for the proof lane
# Debian/Ubuntu
sudo apt-get install -y cmake ninja-build clang clang-tidy clang-format cppcheck gcc
```

`cppci doctor` reports exactly what is present, missing, and how to install it.

## Build from source

There is nothing to compile for the CI itself — it is shell, Python, and Lean, invoked in place. Two build-ish steps matter:

```bash
bash skill/cpp-ci/build-bundle.sh   # regenerate bundle/cpp-ci/{bin,template,references,SKILL.md} from ci/
bash skill/cpp-ci/install.sh --check # install CLI + skill, rebuild bundle, then run doctor + self-check
```

Self-test without touching your machine's setup:

```bash
./skill/cpp-ci/bin/cppci self-check                 # tmp copy of the sample, runs the fast tier
cd ci && ./scripts/run_ci.sh all                    # full eight-lane run on the sample project
```

## Repository layout

```text
cpp-ci/
├── README.md  README.zh-CN.md  AGENTS.md  LICENSE
├── ci/                      # the CI template you copy into projects
│   ├── ci.conf  Makefile  .clang-format  .clang-tidy
│   ├── scripts/{run_ci.sh,common.sh,aggregate.py,lanes/*.sh}
│   ├── sample/  proofs/lean/  compilers/
│   └── docs/{compiler-matrix.md,lean-deepseek.md,ci-flow.png}
├── skill/cpp-ci/            # SKILL.md + cppci CLI + install/build scripts
├── bundle/cpp-ci/           # DeepSeek Harness plugin (cpp_ci tool)
└── .github/workflows/       # self-test of this repository
```

Architecture, tier rationale, and the lane-by-lane contract: [`ci/README.md`](ci/README.md) and [`ci/docs/ci-flow.png`](ci/docs/ci-flow.png).

## Design rules

1. **A lane must decide.** No "it ran" lanes; each returns PASS/FAIL against a stated criterion.
2. **Tiered cost.** Seconds on save, ~2 s before a PR, minutes nightly. Heavy or unrelated work never sits in the hot path.
3. **Evidence or it did not happen.** `summary.md`, `result.json`, per-lane JSON and logs; the exit code is the gate.
4. **Skips are visible.** A missing tool yields `skip` (loud, in the table), and `STRICT=1` turns skips into failures.
5. **Negative controls.** TSan, Infer-style and proof lanes must demonstrate they *can* fail, otherwise they are decoration.

## Limits

- Build system support is **CMake today** (C and C++). Other build systems need `lanes/build.sh` + `lanes/test.sh` adapted.
- Cross-compiled artifacts are **compile/link verified only**; the `cross` lane marks execution as skipped rather than pretending.
- `gcc` has no TSan on macOS and `zig` has no ASan runtime; both are advisory by default (see `MATRIX_ADVISORY`).
- MSVC/Windows is not covered locally — add a `windows-latest` job using the sample workflow in `ci/.github/workflows/ci.yml`.
- The proof lane proves the **Lean model**, not the C code; the model↔code refinement argument stays a human review step.

## License

MIT — see [LICENSE](LICENSE).

## Codex

Run `bash codex/install.sh` to install the Codex skill and CLI in your user profile. Invoke `$cpp-ci` for CMake development. See [the skill](codex/cpp-ci/SKILL.md). Reinstall after updates. Existing project templates stay unchanged.

## Linux targets

Use `CROSS_MODE=cmake cppci run cross` for an ARM64 Linux CMake build. Host build and project cross builds auto-detect ccache. After reviewing the tests and authorizing the SSH target, set BOARD_HOST and BOARD_TESTS for the separate `cppci run board` command. No tier invokes board automatically. See [configuration and examples](ci/docs/linux-board.md).


## Publishing results

Share only the gate status in `ci/reports/result.json`. Keep detailed logs, board identifiers, test output, compiler paths and local configuration private. The example workflows upload only that status file. Review any proof source and diagnostics before using an external provider.
