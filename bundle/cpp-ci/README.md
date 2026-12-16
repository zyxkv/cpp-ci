# cpp-ci — DeepSeek Harness plugin

Exposes the C/C++ verification gates of this repository as one model tool, `cpp_ci`.

## Install

Two equivalent paths — **no mode switch required**:

1. **DeepSeek Harness → Plugins → Add plugin → local directory → this folder** (`bundle/cpp-ci`);
2. In the Creator flow, ask the agent to install this directory with `plugin_manager` `install_bundle`.

Start a **new session** afterwards; the `cpp_ci` tool appears. The plugin page renders `docs/DETAIL.md`.

> Replacing an older install? Remove the previous `cpp-ci` row in Plugins first, so two bundles do not register the same tool name.

## Tool

```text
cpp_ci { action: "doctor" }                                  # toolchain check
cpp_ci { action: "init",   dir: "/path/to/project" }         # install <project>/ci
cpp_ci { action: "run",    dir: "/path/to/project", tier: "fast" | "full" | "all" | "<lane>" }
cpp_ci { action: "status", dir: "/path/to/project" }         # last summary
cpp_ci { action: "proof",  dir: "/path/to/project", mock: true }
cpp_ci { action: "self-check" | "guide" | "lanes" }
```

Returns `{ ok, action, exitCode, output }`; `output` is the CLI's stdout/stderr, truncated at 16 KB.

## What is generated

`bin/`, `template/`, `references/` and `SKILL.md` are produced from `ci/` and `skill/cpp-ci/`:

```bash
bash skill/cpp-ci/build-bundle.sh
```

Do not hand-edit them; CI fails when the payload is out of sync. `lib/`, `locale/`, `icon.svg`, `docs/` and `package.json` are source files.

## Notes

- `lib/index.js` is deliberately **dependency-free**: an installed bundle is linked from the checkout, so bare imports such as `@deepseek-ai/dsh-tools` would not resolve. It registers a plain registry-ready tool definition instead.
- Requires `python3` on `PATH` (the tool shells out to the bundled CLI).
- Full documentation: [`../../README.md`](../../README.md), [`../../AGENTS.md`](../../AGENTS.md).
