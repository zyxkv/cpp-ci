# ci — 通用 C/C++ 项目标准 CI 模板

> 一套可直接复制的 C/C++ CI 模板：**格式/构建/测试/静态分析/内存安全/并发/覆盖率/编译器矩阵/交叉编译/形式化证明**，
> 全部通过 `ci.conf` 配置，不绑定具体项目。设计原则：**只保留能给出明确 PASS/FAIL、与改动相关、单条秒级的检查**（见仓库根 README 与 docs/compiler-matrix.md）。

## 1. 快速开始（3 步）

```bash
# 1) 拷到你的仓库根（或作为子目录）
cp -R ci/ /path/to/your-repo/ci

# 2) 改配置：只改 ci.conf（源码目录、构建系统、标准、警告、开关）
cd /path/to/your-repo/ci
$EDITOR ci.conf          # 例如 SRC_DIR="src"、BUILD_SYSTEM="cmake"、TEST_CMD="ctest --output-on-failure"

# 3) 跑
./scripts/run_ci.sh fast    # 开发档：format + build + test（秒级）
./scripts/run_ci.sh full    # PR 档：+ lint + sanitize（+ tsan）
./scripts/run_ci.sh all     # nightly/发布：+ coverage + compilers + cross（+ proof）
```

结果：`reports/summary.md`、`reports/result.json`；退出码 0/1 可直接做门禁。

## 2. 档位与 lane

| 档 | 命令 | lane | 说明 |
| --- | --- | --- | --- |
| fast | `./scripts/run_ci.sh fast` | format → build → test | 本地保存/提交前，秒级 |
| full | `./scripts/run_ci.sh full` | fast + lint + sanitize（+ tsan） | PR / 合并前 |
| all | `./scripts/run_ci.sh all` | full + coverage + compilers + cross（+ proof） | nightly / 发布 |
| 单 lane | `./scripts/run_ci.sh <lane>` | 任意 | 排障/局部验证 |

> 环境变量可覆盖 `ci.conf` 任意项：`PROOF_ENABLED=1 ./scripts/run_ci.sh all`、`MATRIX_ADVISORY=0 make all`、`DEFAULT_CC=gcc ./scripts/run_ci.sh fast`。

| lane | 工具 | 检查什么 |
| --- | --- | --- |
| format | clang-format | 风格一致（`--dry-run --Werror`，不改文件） |
| build | cmake + 默认 CC/CXX | 编译通过、`-Werror` 无告警、产出 compile_commands.json |
| test | ctest | 功能测试（超时可配） |
| lint | clang-tidy + cppcheck | 静态缺陷（编译数据库驱动，告警即失败） |
| sanitize | ASan + UBSan | 运行期越界/溢出/UB |
| tsan | ThreadSanitizer | 数据竞争（`TSAN=1` 启用） |
| coverage | llvm-cov | 行覆盖率下限（`COVERAGE=1`） |
| compilers | clang / gcc / zig | 编译器矩阵一致性（见 `docs/compiler-matrix.md`）；默认 **advisory**：已知短板（如 macOS 上 gcc 无 TSan、zig 无 ASan）记为 skip 不阻断，`MATRIX_ADVISORY=0` 时硬失败 |
| cross | zig cc | 交叉编译目标（Linux/Windows/musl，见 `docs/compiler-matrix.md`） |
| proof | Lean 4 + DeepSeek | 形式化证明生成与内核校验（见 `docs/lean-deepseek.md`） |

## 3. 配置（`ci.conf`）

| 分类 | 变量 | 说明 |
| --- | --- | --- |
| 项目 | `PROJECT_NAME` `SRC_DIR` `BUILD_SYSTEM` `BUILD_DIR` | 源码目录与构建系统（cmake/make） |
| 语言 | `C_STANDARD` `CPP_STANDARD` `WARN_FLAGS` | C/C++ 标准与告警集（默认 `-Wall -Wextra -Wpedantic -Werror`） |
| 编译器 | `DEFAULT_CC` `DEFAULT_CXX` `MATRIX_CC_LIST` `ZIG_TARGETS` | 默认编译器与矩阵/交叉目标 |
| 测试 | `TEST_CMD` `TEST_TIMEOUT_S` | 测试命令（默认 ctest） |
| 开关 | `FORMAT` `LINT` `SANITIZE` `TSAN` `COVERAGE` `PROOF_ENABLED` | 1=启用，0=跳过（skip ≠ pass） |
| 覆盖率 | `COVERAGE_MIN` | 行覆盖率下限（%） |
| 证明 | `PROOF_DIR` `LEAN_JOBS` `DEEPSEEK_MODEL` `DEEPSEEK_BASE_URL` `DEEPSEEK_MAX_ATTEMPTS` | Lean 项目与 DeepSeek 参数 |
| 门禁 | `REQUIRED_LANES` `STRICT` | 必需 lane 与“缺工具即失败” |

本地覆盖：`ci.conf.local`（不入库）可覆盖任意变量，如 `DEFAULT_CC=clang-18`。

## 4. 编译器策略（结论）

> 验证方法与选项清单见 [docs/compiler-matrix.md](docs/compiler-matrix.md)。

| 用途 | 推荐 | 原因 |
| --- | --- | --- |
| 本地开发 / ITM | **clang + clangd + clang-tidy + clang-format**（同 LLVM 大版本） | compile_commands.json 由 clang 生成，clangd/clang-tidy 解析最准 |
| PR 门禁 | clang（含 ASan/UBSan/TSan）+ gcc（告警/标准一致性） | 两个前端互相抓对方漏掉的洞 |
| 发布 / 交叉编译 | **zig cc / zig c++** | 自带 libc/链接器，交叉到 Linux/Windows 一条命令；可复现 |
| Windows | MSVC（GitHub Actions `windows-latest`） | ABI/告警与 Linux/macOS 不同，必须单独跑 |

关键点：**clangd 不是编译器**，它依赖 compile_commands.json；zig 负责“编译与交叉”，clang 负责“sanitizer/分析/IDE 数据”，两者组合而不是互相替代。

## 5. 形式化证明模块（可选）

```bash
# 校验现有 Lean 证明（无 sorry）
python3 scripts/deepseek_lean.py check

# 让 DeepSeek 尝试补全 sorry（需要 DEEPSEEK_API_KEY）
# 通过环境中的凭据管理器注入 DEEPSEEK_API_KEY
PROOF_ENABLED=1 ./scripts/run_ci.sh proof

# 无 key / 离线演示（mock）
CPPCI_OFFLINE=1 PROOF_ENABLED=1 PROOF_RESTORE=1 bash scripts/lanes/proof.sh
```

规则：**只接受 Lean 内核检查通过的证明**；含 `sorry`/`admit` 一律失败；每次尝试与最终证书存 `reports/`。详见 [docs/lean-deepseek.md](docs/lean-deepseek.md)。

## 6. 目录

```
ci/
├── ci.conf                  ← 唯一配置入口
├── Makefile                 ← make fast/full/all/proof/...
├── .clang-format .clang-tidy
├── scripts/
│   ├── common.sh            ← 公共库（配置/报告/超时/SDK）
│   ├── sdk_env.sh           ← macOS SDK 兜底
│   ├── run_ci.sh            ← 调度器（档位）
│   ├── aggregate.py         ← summary.md / result.json / 门禁退出码
│   └── lanes/*.sh           ← 每 lane 一个脚本
├── compilers/               ← 编译器矩阵辅助（wrapper、矩阵配置）
├── proofs/lean/             ← Lean 4 项目（定理 + mock 证明）
├── sample/                  ← 参考工程（C 库 + C++ 封装 + ctest）
├── docs/
│   ├── compiler-matrix.md   ← 编译器矩阵与选项建议
│   └── lean-deepseek.md     ← 形式化证明模块
└── reports/                 ← 产物（不入库）
```

## 7. 依赖

必需：cmake ≥ 3.20、ninja（或 make）、clang/clang++、clang-format、clang-tidy、python3。
可选：gcc（矩阵）、zig（交叉/发布）、Lean 4（`elan`）、cppcheck、llvm-cov。
macOS：`brew install cmake ninja llvm clang-format cppcheck zig gcc`（llvm 是 keg-only，脚本已把 `/opt/homebrew/opt/llvm/bin` 放进 PATH）。

## 8. 接 GitHub Actions（示例）

```yaml
jobs:
  fast:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - run: sudo apt-get update && sudo apt-get install -y cmake ninja-build clang clang-tidy clang-format
      - run: cd ci && ./scripts/run_ci.sh fast > /dev/null 2>&1
      - uses: actions/upload-artifact@v4
        if: always()
        with: { name: reports, path: ci/reports/result.json }
  full:
    if: github.event_name != 'pull_request'
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - run: sudo apt-get update && sudo apt-get install -y cmake ninja-build clang clang-tidy clang-format cppcheck gcc
      - run: cd ci && STRICT=1 ./scripts/run_ci.sh full > /dev/null 2>&1
      - uses: actions/upload-artifact@v4
        if: always()
        with: { name: reports-full, path: ci/reports/result.json }
```

## 9. 设计规则（新增 lane 前先读）

1. 有明确 PASS/FAIL，不是“跑过了”；
2. 与开发者改动相关（不是验证外部库）；
3. 单条秒级（重型步骤放 `all` 或离线）；
4. 必须有负例（证明检测本身有效）；
5. 缺工具时默认 skip，`STRICT=1` 时失败——skip 不等于 pass。
```

严格模式下默认要求本次所选的检查项全部通过，可用 REQUIRED_LANES 传入逗号或空格分隔的必需项。主机构建自动导出 compile_commands.json。

## Linux 目标

`CROSS_MODE=cmake cppci run cross` 交叉编译当前 CMake 工程。主机 build 和工程交叉构建自动检测 ccache。使用 `cppci run board` 显式执行获准的 SSH 测试，单项失败或超时即失败。详见 [Linux 交叉编译、缓存和板端测试](docs/linux-board.md)。
