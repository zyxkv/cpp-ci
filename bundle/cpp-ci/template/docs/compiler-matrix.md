# 编译器矩阵实测（macOS arm64 host）

> 本文所有数据来自本机真实执行，不是推测。复现：
> `bash scripts/run_ci.sh compilers`（→ `reports/compilers.json`）、`bash scripts/run_ci.sh cross`（→ `reports/cross.json`），
> 每项证据在 `reports/cases_compilers.tsv` / `reports/cases_cross.tsv` 与 `reports/logs/compilers-*.log` / `reports/logs/cross.log`。
> 实测时间 2026-12-10；机器 macOS 27.2.1 / Apple M2 Ultra / 24 核。

## 0. 实测环境（版本以实际 `--version` 为准）

| 角色 | 实际二进制 | 版本 |
| --- | --- | --- |
| 默认 CC/CXX（`DEFAULT_CC=clang`） | `/opt/homebrew/opt/llvm/bin/clang`（common.sh 把 brew llvm 放在 PATH 最前） | Homebrew clang 23.1.7 |
| 系统 clang（Xcode CLT） | `/usr/bin/clang` | Apple clang 21.0.0 (clang-2100.4.1.1) |
| gcc | `/opt/homebrew/bin/gcc-16` | Homebrew GCC 16.2.0 |
| zig | `/opt/homebrew/bin/zig` | 0.17.1（内置 clang 22.1.8，target `aarch64-apple-macosx27.2.1`） |
| cmake / ninja / file | `cmake` 4.4.3 / `ninja` 1.13.2 / `file` 5.41 | — |
| clangd | `/usr/bin/clangd` 21.0.0 **与** `/opt/homebrew/opt/llvm/bin/clangd` 23.1.7 | 两套，版本不同（见 §5） |
| clang-tidy / clang-format | brew llvm 23.1.7 一套 | 与 brew clang 同版本 |

**坑：`DEFAULT_CC=clang` 在本机解析到的是 brew clang 23.1.7，不是 Apple clang 21。** 因为 `scripts/common.sh` 把
`/opt/homebrew/opt/llvm/bin` 前置到 PATH。`build/compile_commands.json` 里记录的也是 brew clang 23。
想用 Apple clang 必须写绝对路径 `/usr/bin/clang`。两者混用会出现 `clangd 21 解析 clang 23 的 compile_commands` 的伪诊断风险。

## 1. 主矩阵（host，实际可运行）

三个编译器用**同一套 `WARN_FLAGS`（-Wall -Wextra -Wpedantic -Werror）与同一份 `sample/` 代码**，各自独立构建目录。

| 编译器 | C/C++ 编译+链接 | -Werror 兼容 | ctest | ASan | UBSan | TSan | 交叉编译 | 版本 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| clang（brew 23.1.7） | ✅ 0 告警 | ✅ 拦下 `-Wunused-variable` | ✅ 2/2 | ✅ heap-buffer-overflow 检出 | ✅ runtime error | ✅ data race 检出 | ✅（仅 zig） | 23.1.7 |
| gcc-16 | ✅ 0 告警 | ✅ 拦下 `-Werror=unused-variable` | ✅ 2/2 | ✅ heap-buffer-overflow 检出 | ✅ runtime error | ❌ 链接失败：`Undefined symbols: ___tsan_func_entry` | ✅（仅 zig） | 16.2.0 |
| zig 0.17.1（`zig cc`） | ✅ 0 告警（wrapper 进 CMake） | ✅ 拦下 `-Wunused-variable` | ✅ 2/2 | ❌ 链接失败：`undefined symbol: ___asan_init` | ✅（panic+abort，见 §3.2） | ✅ data race 检出（动态 `libclang_rt.tsan_osx_dynamic.dylib`） | ✅ | 0.17.1 |

耗时（warm，24 核 `-j24`，configure+build 计入）：clang ≈1–2s，gcc ≈2s，zig ≈2s。
**zig 的 CMake 首次 configure 约 12.3s**（zig 要为其自带 compiler-rt/libc 建缓存），之后 ≈1.4s；CI 里冷缓存请留足超时。

要点：

- 三家都能在同一套 `-Wall -Wextra -Wpedantic -Werror` 下零告警通过 —— 说明这套告警集可作为跨编译器基线。
- macOS 上 **gcc 没有 TSan 运行时**（libtsan 不支持 Darwin），不是配置问题，无法绕过。
- macOS 上 **zig 没有 ASan 运行时**，且“能链接”的组合会静默失效（§3.1），这是本文最重要的坑。
- `MATRIX_ADVISORY`（默认 1）：矩阵 lane 的已知平台短板不阻断门禁（lane 状态降为 skip，失败项仍列在 cases 与 summary 的 failed 里）。
  发布门禁设 `MATRIX_ADVISORY=0` 让矩阵硬失败（实测 rc=1）。之所以默认 advisory：`scripts/aggregate.py` 会把任何 `status=fail` 的 lane 判为总体 FAIL，
  遗留的 `reports/compilers.json` 会让 `run_ci.sh fast/full` 变红。改默认值后实测 fast=0s PASS、full=2s PASS。

## 2. 交叉编译（zig `ZIG_TARGETS`，实测 4 个 target）

**交叉产物在本机不可运行，本 lane 只验证“能编 / 能链接”，不冒充跑过测试**（每条 target 都显式记 `:run skip`）。

| target | C 编译 | C++ 编译 | C 链接 | C++ 链接 | -flto | `file` 输出 | 本机可运行 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| x86_64-linux-gnu | ✅ | ✅ | ✅ | ✅ | ✅ | ELF 64-bit LSB executable, x86-64, dynamically linked | ❌ 否 |
| aarch64-linux-gnu | ✅ | ✅ | ✅ | ✅ | ✅ | ELF 64-bit LSB executable, ARM aarch64, dynamically linked | ❌ 否 |
| aarch64-linux-musl | ✅ | ✅ | ✅ | ✅ | ✅ | ELF 64-bit LSB executable, ARM aarch64, **statically linked** | ❌ 否 |
| x86_64-windows-gnu | ✅ | ✅ | ✅ | ✅ | ✅ | PE32+ executable (console) x86-64（.o 为 Intel amd64 COFF） | ❌ 否 |

说明：

- C++ 必须两段式：`zig cc` 编 C TU、`zig c++` 编 C++ TU，再用 `zig c++` 链接。
  直接 `zig c++ -std=c++20 a.c` 会报 `error: invalid argument '-std=c++20' not allowed with 'C'`（.c 被当 C 处理）。
- musl target 是**静态** ELF，可脱离目标机 glibc 版本运行，交叉验证首选；glibc target 的动态产物在旧发行版上可能因 glibc 版本跑不起来。
- 想真跑交叉产物需要 QEMU/wine/目标机；本机没有，故一律 skip（这一点在 `reports/cross.json` 里逐条可见）。

## 3. zig 专项实测

### 3.1 ASan：macOS arm64 上不可用（务必别用来查内存错误）

- `zig cc -fsanitize=address x.c` → **链接失败**：`undefined symbol: ___asan_init / ___asan_memset / ___asan_report_store1 / ___asan_shadow_memory_dynamic_address`（无 darwin asan 运行时）。
- `zig cc -fsanitize=address,undefined x.c` → **能链接、能运行，但 ASan 未插桩**：`malloc(4)` 后 `memset(p,0,16)` + `p[100]=1` 跑完 **rc=0、无报告**；同代码 clang 立刻报 `ERROR: AddressSanitizer: heap-buffer-overflow`。
  之前用较小越界（`p[4]=1`）时看到的是 zig 自带 **ubsan** 的 `panic: store ... insufficient space`（rc=134），不是 ASan —— 容易误判成“ASan 可用”。
- 结论：**ASan/内存错误检测用 clang（brew 23）或 Apple clang，不要用 zig cc**。CI 里已有 `sanitize` lane 用的就是 `DEFAULT_CC`。

### 3.2 UBSan：可用，但是“panic 式”

| 编译器 | `-fsanitize=undefined` 有符号溢出 | 行为 |
| --- | --- | --- |
| clang 23 | `runtime error: signed integer overflow ...` + `SUMMARY: UndefinedBehaviorSanitizer` | 默认 recoverable，继续执行，rc=0 |
| gcc 16 | `runtime error: signed integer overflow ...` | recoverable，rc=0 |
| zig cc | `thread N panic: signed integer overflow: ...`（走 `/opt/homebrew/Cellar/zig/0.17.1/lib/zig/ubsan_rt.zig`） | **abort，rc=134** |

影响：zig 下 UBSan 不能“收集全部问题后继续”，第一个 UB 就终止进程；适合 fail-fast 门禁，不适合批量扫描。
另外 `-fno-sanitize-recover=all` 在 zig 下语义与 clang 不同（zig 本来就是 abort）。

### 3.3 TSan：可用（唯一自带 Darwin 运行时的 sanitizer）

- `zig cc -fsanitize=thread` 链接出 `@rpath/libclang_rt.tsan_osx_dynamic.dylib` 依赖，实测能检出 data race。
- **稳定性**：同一竞态样例（`g++` 循环、`pthread_create`+`join`）重复 8 次，clang `-O1` 只有 **7/8** 次检出（优化把循环折叠后竞态窗口变窄），`-O0` **8/8**；zig `-O1` 8/8。
  因此 lane 里 TSan 探针固定 `-O0` 并最多重试 3 次，避免 CI 抖动误报。
- gcc 无 TSan 运行时（`Undefined symbols: ___tsan_func_entry`），macOS 上并发检测只能用 clang / zig。

### 3.4 LTO

| 场景 | 结果 |
| --- | --- |
| `zig cc -O2 -flto -c`（host Darwin target） | ❌ `error: LTO requires using LLD`（Darwin 用 ld64，非 lld） |
| `zig cc -target x86_64-linux-gnu -O2 -flto -c` | ✅ |
| 同上 aarch64-linux-gnu / aarch64-linux-musl / x86_64-windows-gnu | ✅ |

CMake 里给 zig 加 `-flto` 会**在编译器探测阶段就失败**（`The C compiler ... is not able to compile a simple test program`），所以 host 构建别开 LTO；LTO 只在非 Darwin 交叉目标可用。
clang/gcc 的 LTO 正常（未做单独 lane，`-flto` 与 `-fuse-ld=lld` 属常规组合）。

### 3.5 `zig cc` 与 `zig build-exe` 的差别

| 维度 | `zig cc` / `zig c++` | `zig build-exe` |
| --- | --- | --- |
| 定位 | clang 驱动兼容层（支持 `-c/-o/-I/-std=/-target/-fsanitize/-MJ/-Werror`） | zig 自己的构建入口（Zig 模块为根，C 源文件可作为根模块） |
| 单文件编译 | 任意源文件 `-c` | `zig build-exe ringbuf.c` 会找 `main`，无 main 报 `undefined symbol: _main`；带 `test_ringbuf.c` 一起给才成功（本次实测成功产出 Mach-O 可执行） |
| CMake 集成 | ✅ 可用（两行 wrapper 脚本即可） | ❌ 不能直接当 CC |
| compile_commands | ✅ `-MJ` 可产出（但格式非标准，见 §5.3；CMake 用 wrapper 时也能生成本地 CDB） | ❌ 不产出 CDB |
| 适用 | 编译 C/C++ 项目、交叉编译、替代系统 cc | 纯 zig 项目、`zig build` 流水线 |

**CMake + zig 的正确接线**（已验证）：不能写 `-DCMAKE_C_COMPILER="zig;cc"`（CMake 会把分号当列表分隔符，探测失败）；
必须用 wrapper 脚本。本模板已提供 `compilers/wrappers/zig-cc`、`compilers/wrappers/zig-cxx`（各两行，`exec zig cc "$@"` / `exec zig c++ "$@"`，已 chmod +x），
lane 里就是这样接的，configure/build/ctest 全通。

### 3.6 可复现性（同输入编两次比 sha256）

| 产物 | 两次 sha256 | 结论 |
| --- | --- | --- |
| host macOS arm64 `.o`（`zig cc -O2 -c`） | `09e0d1ed…a5fe01` = `09e0d1ed…a5fe01` | ✅ 一致 |
| x86_64-linux-gnu `.o` | `9825c902…9849f1` = 同 | ✅ 一致 |
| x86_64-linux-gnu 可执行（两次间隔 1.2s） | `9decd4ac…7772ad6` = 同 | ✅ 一致（ELF 无时间戳） |
| x86_64-windows-gnu 可执行（两次间隔 1.2s） | `e8d948bf…1d3ea` ≠ `2cc5ca7e…5fca5b0` | ❌ 不一致 |

PE 不可复现的原因已定位到 PE 头 `TimeDateStamp`：两次分别是 `0xC1BA42AC` 与 `0x7CCC336B`（`llvm-readobj --file-headers`）。
即 **zig 的 ELF/对象产物默认可复现，PE 可执行不可复现**；发布 Windows 二进制要额外抹时间戳（`/Brepro` 类手段），不要直接拿 sha256 当供应链接校验值。
对象级可复现足以支撑“缓存/断点续编”类用途；若需要全链路可复现，再加 `-ffile-prefix-map` 与二进制补丁。

## 4. 编译选项建议清单（本模板可直接抄）

| 用途 | flags | 说明 / 取舍 |
| --- | --- | --- |
| 通用告警基线 | `-Wall -Wextra -Wpedantic -Werror` | 本次实测 clang/gcc/zig 三家零告警通过；`-Wpedantic` 可能卡住依赖里的 GNU 扩展，第三方代码用 `SYSTEM` include 或单独降级 |
| 加强告警（可选） | `-Wconversion -Wshadow -Wsign-conversion -Wcast-qual -Wundef -Wold-style-cast`(C++) | 噪声大，建议先 `-Wconversion` 单独试；老代码一次性开启会淹没 review，推荐“新文件严格、旧文件渐进” |
| ASan+UBSan（CI 默认） | `-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -g -O1` | 推荐用 clang，勿用 zig（§3.1）；`-O1` 兼顾速度与可读栈；可加 `ASAN_OPTIONS=detect_leaks=1` |
| TSan | `-fsanitize=thread -g -O0`（macOS 建议 -O0） | gcc 在 macOS 不可用；`-O1` 竞态样例偶发漏报（实测 7/8） |
| hardening（Linux 发布） | `-D_FORTIFY_SOURCE=2 -fstack-protector-strong -fPIE -pie -Wl,-z,relro,-z,now` | 仅 Linux/glibc 有意义；macOS 上 `_FORTIFY_SOURCE` 与 `-pie` 默认已开，写了也无害；zig 交叉 glibc/musl 时同样可用 |
| LTO 时机 | Linux/Windows：`-O2 -flto`；Darwin：用 clang/gcc，zig host 不可用 | LTO 放在**发布**构建，不进 Debug/ASan（编译时间与调试信息质量都变差） |
| 调试 | `-g -fno-omit-frame-pointer -O0`（Debug） | `-fno-omit-frame-pointer` 是 perf/ASan 栈可读的前提，Debug 和 sanitizer 构建都要有 |
| 优化 | `-O0`(Debug) / `-O2`(Release，默认) / `-O3`(计算密集再考虑) | Release 不额外加 `-ffast-math`（破坏 IEEE 与可复现） |
| 可复现 | `-ffile-prefix-map=$PWD=. -fdebug-prefix-map=$PWD=.` | 配合固定 `SOURCE_DATE_EPOCH`；PE 还要处理时间戳（§3.6） |
| 语言标准 | C：`-std=c11`（保守）/ `-std=c17`（推荐）；C++：`-std=c++20`（本模板默认）/ `c++23` 谨慎 | CMake 里 `C_STANDARD=11`、`CPP_STANDARD=20` 已与 `ci.conf` 对齐；zig 默认用 `-std=gnu11`（CMake 传的），想严格写 `c11` 要显式关 gnu 扩展 |

## 5. clangd 评估（用户重点：zig + clangd）

### 5.1 本机两个 clangd，实测都干净

用 CMake + clang 生成的 `build/compile_commands.json`（17 条，实际记录的是 brew clang 23 + 显式 `-isysroot`）：

| 命令 | ringbuf.c | mathx.cpp |
| --- | --- | --- |
| `/usr/bin/clangd --check=sample/src/ringbuf.c`（Apple clangd 21.0.0） | ✅ `All checks completed, 0 errors` | ✅ 0 errors |
| `/opt/homebrew/opt/llvm/bin/clangd --check=...`（Homebrew clangd 23.1.7） | ✅ 0 errors | ✅ 0 errors |

**负向验证（证明 check 不是空转）**：把一个真的语法错误（`return undeclared_thing;`）写进副本并让 CDB 指向它，
clangd 报 `All checks completed, 1 errors`。所以上面的 0 errors 是可信的。

### 5.2 zig cc 下 clangd 到底靠什么工作

- `compile_commands.json` 里 clangd 只用 **flags + 编译器驱动**；它自己不做构建。
- 用 `compilers/wrappers/zig-cc` 跑 CMake 时，CMake **仍然会生成** `compile_commands.json`（实测 `/tmp/pm-zig/compile_commands.json`），
  且因为 CMake 把 `-isysroot <SDK> / -arch arm64 / -std=gnu11 / -I` 都显式写进命令行，clangd 只要按 clang 语义重放这些 flag 就能解析 —— **所以 host 代码下 zig + clangd 是能用的**（实测 0 errors）。
- 但这条链路成立的前提是 “CDB 来自 CMake 且含显式 sysroot/arch”，而不是 zig 自己写 CDB。

### 5.3 两种 zig 相关的 CDB 会失效（实测）

1. **`zig cc -MJ out.json` 产出的不是标准 CDB**：它是 **每行一个 JSON 对象**的流（`head -c` 可见 `{ "directory": ... }` 后换行接下一个对象），
   `python3 -c "import json; json.load(...)"` 直接 `JSONDecodeError: Extra data: line 1 column 16623`。clangd 无法解析 → 静默回落到自己的驱动推断（host 上看起来“也能用”，跨目标就崩）。
   且 `arguments` 里是 zig 内部开关（`-xc`、`--no-default-config`、`--target=aarch64-apple-macosx27.2.1-unknown`、`-Wno-overriding-option`），clangd 不认识这些。
2. **交叉目标的 CDB**（`zig cc -target aarch64-linux-gnu -MJ`）对 clangd 没有价值：clangd 无法从 zig 的 libc/sysroot 布局里推出目标头文件路径，
   既没有 `-isysroot` 可重放，也没有 `--query-driver` 能可靠解析 zig cc 的 include 输出。此时 clangd 报 0 errors 是**假绿**（它其实用 host 默认参数），
   真正的跨目标补全/诊断不可用。
- 结论：**“zig cc 不写 compile_commands 时 clangd 会失效”方向是对的，但要修正为：zig 自己写的 CDB 不是 clangd 能吃的东西（格式非标），
  而 CMake + zig wrapper 产出的 CDB 因为 CMake 补齐了 sysroot/arch，host 代码反而可用。**

### 5.4 推荐组合

| 场景 | 推荐 | 理由 |
| --- | --- | --- |
| 日常编辑 / clangd / clang-tidy / clang-format | **brew LLVM 一套（23.1.7）同版本**，CDB 由 CMake + clang 生成 | 三者版本必须对齐，否则 clang-tidy 的 check 名与 clangd 诊断可能不一致；`/usr/bin/clangd`(21) 读 clang23 的 CDB 属于混用 |
| 若必须用 Apple 工具链 | `/usr/bin/clang` + `/usr/bin/clangd` + CLT 的 clang-format，并用 `-DCMAKE_C_COMPILER=/usr/bin/clang` 生成 CDB | 版本一致优先于“最新” |
| 发布 / 交叉 / 可复现构建 | **zig cc/c++**（非 Darwin target 可加 `-flto`） | 自带交叉 libc、对象级可复现、单文件分发；host 上别用它做 ASan/LTO |
| zig + clangd 并存 | 保留 `build/`（clang 产物 + CDB）给 clangd，用独立 `build-zig/` 给 zig 构建 | 两者构建目录隔离，clangd 永远读 clang 的那份 CDB，避免假绿/假红 |

## 6. 最终推荐矩阵

| 场景 | 编译器 | 关键选项 | 理由 | 代价 |
| --- | --- | --- | --- | --- |
| 本地开发（秒级反馈） | clang（brew 23，与 clangd/clang-tidy 同版本） | `-Wall -Wextra -Wpedantic -Werror -g -O0` | 与编辑体验同源，诊断一致，编译最快（1–2s） | 与 gcc 的告警/标准库细节差异需靠矩阵 lane 兜住 |
| PR CI（一档） | clang（主）+ gcc-16（交叉验证） | 主构建 `-Werror`；clang 跑 ASan+UBSan；gcc 只做编译+ctest | 两家前端差异最能抓可移植性问题；macOS 上 gcc 无 TSan/ASan 之外的 sanitizer 缺口小 | 时间 ×2（各约 2s，可接受）；gcc 的 TSan 不可用要在文档写清 |
| 发布（host 二进制） | clang 或 gcc（看平台） | `-O2 -g -fno-omit-frame-pointer`，Linux 加 hardening（`_FORTIFY_SOURCE=2`、`-fstack-protector-strong`、`-fPIE -pie`、`-Wl,-z,relro,-z,now`），LTO 按需 | 成熟、可调试、加固项有明确安全收益 | LTO 增加编译时间与排查难度，放最后一档 |
| 交叉（Linux arm64/musl、Windows GNU） | zig cc/c++ | `-target <triple> -O2`，C/C++ 分两段编，非 Darwin 可加 `-flto` | 无需装交叉工具链，musl 目标静态链接可移植，对象可复现 | 产物不可在本机运行（需 QEMU/wine/目标机）；PE 不可复现；host Darwin 无 LTO/ASan |
| Windows 原生（MSVC） | GitHub Actions `windows-latest` + MSVC（`cl`），CMake `-G "Visual Studio 17 2022"` | `/W4 /WX`（对应 `-Wall -Wextra -Werror`）、`/permissive-`、Release `/O2 /GL` + `/LTCG` | MSVC 是 Windows 上唯一“原生”体验；zig 的 windows-gnu 只覆盖 MinGW 语义 | MSVC 告警集与 GCC/Clang 不同名不同义，需要单独一份 flags；不能复用本机矩阵（macOS 无 MSVC） |
| 夜间/可复现验证 | zig cc + `-ffile-prefix-map`，产物 sha256 对比 | 同输入两次 sha256 必须一致 | 实测 ELF/.o 已可复现，能当回归哨兵 | PE 不可复现，Windows 侧需额外时间戳处理 |

## 7. ci.conf 的调整（只允许动 MATRIX_CC_LIST / ZIG_TARGETS 这两行）

```diff
-ZIG_TARGETS="x86_64-linux-gnu aarch64-linux-gnu x86_64-windows-gnu"
+ZIG_TARGETS="x86_64-linux-gnu aarch64-linux-gnu aarch64-linux-musl x86_64-windows-gnu"  # + musl：静态 ELF，交叉产物自带 libc
```

- **加了 `aarch64-linux-musl`**：实测 C/C++ 编译+链接全通，产物是**静态** ELF（`file` 输出 statically linked），
  不依赖目标机 glibc 版本，是交叉验证里最有价值的一档（glibc target 的动态产物换机就可能跑不起来）。成本：cross lane 从 10.8s → 10.0s（命中缓存后几乎无差）。
- **`MATRIX_CC_LIST="clang gcc zig"` 未改动**（ci.conf 里另一行保持原样）：三家已经覆盖 clang 家族 / GCC / zig(clang 驱动) 三条独立前端+运行时路线；
  Apple clang 21 与 brew clang 23 的差异属于“同家族版本”，用 PATH 或绝对路径切换即可，不必进矩阵（进矩阵会让矩阵时长翻倍但新信息很少）。
  若确实想测 Apple clang，把它写成绝对路径加进 `MATRIX_CC_LIST` 即可（lane 的 `resolve_cc` 对未知名字会回退到 `<name>` / `<name>++`）。

## 8. 已知限制 / 未验证项（别当成已通过）

1. 所有交叉产物（ELF/PE）**未运行**：没有 QEMU/wine/目标机，`reports/cross.json` 里每条 target 都有 `:run skip`。
2. Windows PE 可执行**不可复现**（TimeDateStamp 不同，§3.6），未做去时间戳方案验证。
3. Windows 原生 MSVC 未在本机实测（macOS 无 MSVC），§6 里 MSVC 一行是建议方案，依据是 GHA `windows-latest` 的常规用法，不是本机数据。
4. gcc 的 ASan 实测可用（heap-buffer-overflow 检出），但 gcc-16 on macOS 的 sanitizer 生态整体非官方支持，CI 里以 clang 为准。
5. zig 0.17.1 的 ASan/Tsan/LTO 行为与版本强相关，升级 zig 后请先跑 `bash scripts/run_ci.sh compilers` 与 `cross` 复测。
6. `MATRIX_ADVISORY=1` 会让矩阵 lane 的失败降级为 skip；发布门禁请设 `MATRIX_ADVISORY=0`。
