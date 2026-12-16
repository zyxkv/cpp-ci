# C/C++ CI toolkit

一站式 C/C++ 标准 CI：把一个分层门禁装进任意 CMake 项目，并提供 `cpp_ci` 工具在对话里驱动它。

## 能做什么

| 档位 | 内容 | 典型耗时 |
| --- | --- | --- |
| `fast` | clang-format 风格检查 → cmake 构建（`-Werror`）→ ctest | ~1 s |
| `full` | fast + clang-tidy/cppcheck + ASan/UBSan（可选 TSan） | ~2 s |
| `all` | full + 编译器矩阵（clang/gcc/zig）+ zig 交叉编译（+ 覆盖率/Lean 证明，按配置） | ~15 s |

## 工具 `cpp_ci`

参数：

- `action`：`doctor` / `init` / `run` / `status` / `proof` / `self-check` / `guide` / `lanes`
- `dir`：项目目录（`init` 必填；`run/status/proof` 用作工作目录）
- `tier`：`run` 的档位（`fast`/`full`/`all`/单 lane）
- `mock`：`proof` 在无 `DEEPSEEK_API_KEY` 时用离线 mock
- `json`：doctor/status/proof 的机器可读输出

典型调用：

```text
cpp_ci { action: "doctor" }
cpp_ci { action: "init", dir: "/path/to/project" }
cpp_ci { action: "run", dir: "/path/to/project", tier: "fast" }
cpp_ci { action: "status", dir: "/path/to/project" }
cpp_ci { action: "proof", dir: "/path/to/project", mock: true }
```

## 安装后

- 项目里出现 `<project>/ci/`：`ci.conf`（唯一配置）、`scripts/`（10 条 lane）、`Makefile`、Lean 工程；
- 运行结果：`<project>/ci/reports/summary.md` 与 `result.json`（退出码即门禁）；
- 也可脱离本插件直接用命令行：安装件内 `bin/cppci`，或配套 skill `cpp-ci` 提供的 `cppci`。

## 限制

- 构建系统目前只支持 **CMake**；其它构建系统需改 `ci/scripts/lanes/build.sh`。
- 交叉编译只验证“能编译/链接”，产物不在本机运行（lane 会如实标 skip）。
- sanitizer 用 clang；macOS 的 gcc 无 TSan、zig 无 ASan 运行时（lane 记为 advisory）。
- Lean 证明需要 `elan`；真实 DeepSeek 需 `DEEPSEEK_API_KEY`，只接受内核检查通过且无 `sorry` 的结果。
- MSVC/Windows 未包含本地 lane；模板的 GitHub Actions 示例可加 `windows-latest`。
