# cpp-ci

![cpp-ci 自动化验证工具与命令 cppci run full](docs/assets/cpp-ci-banner.jpg)

面向 C/C++ 的**分层、以证据为准的 CI**，附带 CLI、DeepSeek Harness skill 与 DSH 插件——装一次，之后任何 C/C++ 项目直接可用。

它用明确的 PASS/FAIL 回答四个问题，而不是只说"能编过"：

| 问题 | lane | 工具 |
| --- | --- | --- |
| 代码是否规范、告警清零？ | `format`、`build` | clang-format、cmake + `-Werror` |
| 行为是否正确？ | `test`、`sanitize`、`tsan` | ctest、ASan/UBSan、TSan |
| 静态层面是否干净？ | `lint`、`coverage` | clang-tidy、cppcheck、llvm-cov |
| 该编过/该证的地方是否通过？ | `compilers`、`cross`、`proof` | clang/gcc/zig、zig 交叉、Lean 4（可接 DeepSeek 补证明） |

```text
fast    format → build → test                         ~1 s   每次保存/提交
full    fast + lint + sanitize (+ tsan)               ~2 s   PR
all     full + compilers + cross (+ coverage/proof)  ~17 s   nightly / 发布
```

## 快速开始

```bash
git clone https://github.com/zyxkv/cpp-ci.git
cd cpp-ci

# 1) 检查工具链（缺什么会给出 brew/apt 命令）
./skill/cpp-ci/bin/cppci doctor

# 2) 把 CI 装进你的项目（CMake；生成 <project>/ci）
./skill/cpp-ci/bin/cppci init /path/to/your-project

# 3) 跑门禁
cd /path/to/your-project
/path/to/cpp-ci/skill/cpp-ci/bin/cppci run fast
```

想直接在 PATH 上调用，安装一次即可：

```bash
bash skill/cpp-ci/install.sh --check     # 装 skill + CLI、重建插件，然后自检
cppci run fast
```

不是 CMake 项目？`cppci init --force` 仍会生成文件，但需先改 `ci/scripts/lanes/{build,test}.sh`。

## 三种用法

| 形态 | 安装 | 适用 |
| --- | --- | --- |
| **CLI**（`cppci`） | `bash skill/cpp-ci/install.sh --no-bundle` | 终端、CI 脚本、其它编辑器 |
| **DSH skill** | 同一命令（写入 `~/.dsh/skills/cpp-ci`） | 让编码 agent 知道*何时*、*如何*跑门禁 |
| **DSH 插件**（`cpp_ci` 工具） | Plugins → **Add plugin** → 选 `bundle/cpp-ci` | 在对话里直接驱动门禁 |

三者共用同一份模板（`ci/`）与同一个 CLI，行为不会漂移。

### 安装 DSH 插件

```bash
bash skill/cpp-ci/build-bundle.sh        # 从 ci/ 刷新插件随包内容（仓库里已提交）
```

在 DeepSeek Harness 里：**Plugins → Add plugin → 本地目录 → `bundle/cpp-ci`**（不需要切换模式；创造模式也可用 `plugin_manager` `install_bundle`）。**新开会话**后出现 `cpp_ci` 工具：

```text
cpp_ci { action: "doctor" }
cpp_ci { action: "init", dir: "/path/to/project" }
cpp_ci { action: "run",  dir: "/path/to/project", tier: "fast" }
cpp_ci { action: "status", dir: "/path/to/project" }
cpp_ci { action: "proof", dir: "/path/to/project", mock: true }
```

## 装进项目后长什么样

```text
your-project/
├── .clang-format .clang-tidy     # init 时复制（仅当不存在）
└── ci/
    ├── ci.conf                   # 唯一配置源
    ├── Makefile                  # make fast / full / all / proof
    ├── scripts/
    │   ├── run_ci.sh             # 档位调度
    │   ├── common.sh             # 配置/报告/超时/macOS SDK 兜底
    │   ├── aggregate.py          # summary.md + result.json + 退出码
    │   └── lanes/*.sh            # 一 lane 一脚本
    ├── sample/                   # 参考工程（C + C++ + ctest）
    ├── proofs/lean/              # Lean 4 工程（9 定理，1 个待证目标）
    └── reports/                  # 证据（git 忽略）
```

每条 lane 写 `reports/<lane>.json`；`aggregate.py` 汇总成 `reports/summary.md` 与 `reports/result.json` 并返回退出码。CI 卡退出码，人看表格。

## 配置

全部在 `ci/ci.conf`，且每个值都是 `${VAR:-默认}`，环境变量优先：

```bash
PROOF_ENABLED=1 cppci run all          # 打开 Lean 证明 lane
MATRIX_ADVISORY=0 cppci run all        # 把已知编译器短板变成硬失败
DEFAULT_CC=gcc DEFAULT_CXX=g++ cppci run full
```

| 分组 | 键 |
| --- | --- |
| 源码/构建 | `SRC_DIR`、`BUILD_SYSTEM`、`BUILD_DIR`、`CMAKE_GENERATOR`、`CMAKE_EXTRA_ARGS` |
| 语言 | `C_STANDARD`、`CPP_STANDARD`、`WARN_FLAGS` |
| 编译器 | `DEFAULT_CC`、`DEFAULT_CXX`、`MATRIX_CC_LIST`、`ZIG_TARGETS`、`MATRIX_ADVISORY` |
| 测试 | `TEST_CMD`、`TEST_TIMEOUT_S` |
| 开关 | `FORMAT`、`LINT`、`SANITIZE`、`TSAN`、`COVERAGE`、`COVERAGE_MIN`、`PROOF_ENABLED` |
| 证明 | `PROOF_DIR`、`LEAN_JOBS`、`DEEPSEEK_MODEL`、`DEEPSEEK_BASE_URL`、`DEEPSEEK_MAX_ATTEMPTS` |
| 门禁 | `REQUIRED_LANES`、`STRICT` |

`ci/ci.conf.local`（git 忽略）可按机器覆盖。

## 编译器策略

使用 Clang 做静态分析和 Sanitizer 检查，GCC 验证可移植性，Zig 或 CMake 工具链交叉构建 Linux 目标。参见[编译器矩阵](ci/docs/compiler-matrix.md)。clangd 读取主机构建的编译数据库。

## 形式化证明（可选 lane）

`ci/proofs/lean/` 是一个不依赖 Mathlib 的 Lean 4 工程，对 sample 环形缓冲建模：9 个定理（下标界、size 不变量、push/pop 互逆、FIFO 顺序），其中 1 个故意留作 `sorry` 靶子。

```bash
cppci proof --mock     # 离线：用已知证明填充→校验→恢复靶子
cppci proof            # 有 DEEPSEEK_API_KEY：向 DeepSeek 要证明，把编译错误回灌重试
```

硬规则：**只有 `lake build` 通过且无 `sorry`/`admit` 的证明才被接受**；模型输出只是候选，内核才是裁判。信任边界见 [ci/docs/lean-deepseek.md](ci/docs/lean-deepseek.md)。

## 依赖

必需：`python3`、`cmake` ≥ 3.20、`ninja`（或 `Unix Makefiles`）、`clang`/`clang++`、`clang-format`、`clang-tidy`。
可选：`gcc`、`cppcheck`、`zig`、`llvm-cov`、Lean 4（`elan`）。

```bash
# macOS
brew install cmake ninja llvm clang-format cppcheck zig gcc
brew install elan-init && elan toolchain install stable && elan default stable   # 证明 lane 需要
# Debian/Ubuntu
sudo apt-get install -y cmake ninja-build clang clang-tidy clang-format cppcheck gcc
```

`cppci doctor` 会列出已有/缺失以及安装方式。

## 从源码构建

CI 本身无需编译（shell + Python + Lean，就地执行）。真正需要执行的两步：

```bash
bash skill/cpp-ci/build-bundle.sh    # 由 ci/ 重建 bundle/cpp-ci/{bin,template,references,SKILL.md}
bash skill/cpp-ci/install.sh --check # 安装 CLI + skill、重建插件，然后跑 doctor + self-check
```

不动本机环境的自检：

```bash
./skill/cpp-ci/bin/cppci self-check                 # 复制 sample 到临时目录跑 fast
cd ci && ./scripts/run_ci.sh all                    # 对 sample 跑完整八 lane
```

## 仓库结构

```text
cpp-ci/
├── README.md  README.zh-CN.md  AGENTS.md  LICENSE
├── ci/                      # 拷进项目的 CI 模板
│   ├── ci.conf  Makefile  .clang-format  .clang-tidy
│   ├── scripts/{run_ci.sh,common.sh,aggregate.py,lanes/*.sh}
│   ├── sample/  proofs/lean/  compilers/
│   └── docs/{compiler-matrix.md,lean-deepseek.md,ci-flow.png}
├── skill/cpp-ci/            # SKILL.md + cppci CLI + 安装/构建脚本
├── bundle/cpp-ci/           # DeepSeek Harness 插件（cpp_ci 工具）
└── .github/workflows/       # 本仓库自测
```

架构、档位取舍与逐 lane 契约见 [ci/README.md](ci/README.md) 与 [ci/docs/ci-flow.png](ci/docs/ci-flow.png)。

## 设计规则

1. **每条 lane 必须能判定**：不接受"跑过了"，必须有明确判据。
2. **分层成本**：保存时秒级、PR 前约 2 秒、nightly 分钟级；重型/无关步骤绝不进热路径。
3. **没有证据就等于没发生**：`summary.md`、`result.json`、逐 lane JSON 与日志；退出码即门禁。
4. **跳过要可见**：缺工具记 `skip`（表格里显式），`STRICT=1` 时 skip 变失败。
5. **负例必须存在**：TSan、lint、证明等 lane 要能证明自己"会失败"，否则只是装饰。

## 限制

- 构建系统目前只支持 **CMake**（C 与 C++）；其它构建系统需改 `lanes/build.sh` 与 `lanes/test.sh`。
- 交叉产物只做**编译/链接验证**，`cross` lane 明确把"运行"标为 skip。
- macOS 上 gcc 无 TSan、zig 无 ASan 运行时，默认按 advisory 处理（见 `MATRIX_ADVISORY`）。
- 未覆盖 MSVC/Windows 本地 lane——可参考 `ci/.github/workflows/ci.yml` 加 `windows-latest` job。
- 证明 lane 证的是 **Lean 模型**，不是 C 代码本身；模型↔代码的精化关系仍需人工评审。

## 许可

MIT，见 [LICENSE](LICENSE)。

---

English: [README.md](README.md)

## Codex

运行 `bash codex/install.sh` 安装用户级技能和 CLI。在 Codex 新会话中调用 `$cpp-ci`，也可由任务自动匹配。参见[技能说明](codex/cpp-ci/SKILL.md)。升级后重新安装，已接入项目的模板保持原样。

## Linux 目标

运行 `CROSS_MODE=cmake cppci run cross` 构建 ARM64 Linux 工程。主机 build 与工程交叉构建自动检测 ccache。指定已授权的 BOARD_HOST 和 BOARD_TESTS 后，单独运行 `cppci run board`。各档位均不会自动连接设备。详见[使用说明](ci/docs/linux-board.md)。


## 公开验证结果

工作流示例只上传 `ci/reports/result.json` 中的检查状态。详细报告、板端标识、测试输出、编译路径和本地配置留在本地。使用外部证明服务前检查将发送的证明源码和诊断信息。
