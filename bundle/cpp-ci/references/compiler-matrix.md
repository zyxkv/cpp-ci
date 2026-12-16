# 编译器矩阵与验证方法

## 复现

在已初始化的工程根目录运行以下命令。每次运行会刷新 reports，保留需要的本地报告后再运行下一项。

```bash
cppci doctor
MATRIX_CC_LIST="clang gcc zig" MATRIX_ADVISORY=0 STRICT=1 cppci run compilers
cppci status --json
CROSS_MODE=cmake CROSS_TARGET=aarch64-linux-gnu STRICT=1 cppci run cross
```

## 主机构建

矩阵分别配置和构建各编译器，运行 CTest，并用小型探针检查告警和 Sanitizer。查看本地 `ci/reports/cases_compilers.tsv` 中的版本与每项结果。在部分系统上 gcc 命令可能解析为 Clang。只有实际使用不同的编译器才能提供独立验证。

| 检查 | 如何判断 |
| --- | --- |
| 严格告警 | 含故意未使用变量的探针应被拒绝 |
| ASan | 检查越界访问的诊断，单纯链接成功不足以证明插桩生效 |
| UBSan | 检查溢出诊断，运行时可能恢复或终止 |
| TSan | 检查竞态报告，调度差异可能影响复现 |
| 矩阵 | 默认 MATRIX_ADVISORY=1 时部分失败会降为 skip，检查每项记录 |

运行时可用性随平台和工具链变化。主机 sanitizer 使用 Clang。将编译数据库指向主机 build 生成的 `compile_commands.json`，保持 clangd、clang-tidy 和 Clang 的 LLVM 主版本一致。Zig 的 `-MJ` 输出可能是带私有选项的 JSON 流，不直接交给 clangd。

## 交叉构建

内置样例使用 ZIG_TARGETS 分别验证 C 与 C++ 编译、链接和 LTO 编译，并将执行项标为 skip。C 源文件使用 zig cc，C++ 源文件和混合链接使用 zig c++。新初始化的工程使用 CMake 构建实际目标。交叉构建通过后还需检查动态加载器、ABI 和运行时依赖。参见[Linux 目标与板端测试](linux-board.md)。

## 编译选项参考

| 用途 | flags | 说明 / 取舍 |
| --- | --- | --- |
| 通用告警基线 | `-Wall -Wextra -Wpedantic -Werror` | `-Wpedantic` 可能卡住依赖里的 GNU 扩展，第三方代码用 `SYSTEM` include 或单独降级 |
| 加强告警（可选） | `-Wconversion -Wshadow -Wsign-conversion -Wcast-qual -Wundef -Wold-style-cast`(C++) | 噪声大，建议先 `-Wconversion` 单独试；老代码一次性开启会淹没 review，推荐“新文件严格、旧文件渐进” |
| ASan+UBSan（CI 默认） | `-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -g -O1` | 推荐用 clang，勿用 zig；`-O1` 兼顾速度与可读栈；可加 `ASAN_OPTIONS=detect_leaks=1` |
| TSan | `-fsanitize=thread -g -O0`（macOS 建议 -O0） | gcc 在 macOS 不可用；`-O1` 竞态样例偶发漏报 |
| hardening（Linux 发布） | `-D_FORTIFY_SOURCE=2 -fstack-protector-strong -fPIE -pie -Wl,-z,relro,-z,now` | 仅 Linux/glibc 有意义；macOS 上 `_FORTIFY_SOURCE` 与 `-pie` 默认已开，写了也无害；zig 交叉 glibc/musl 时同样可用 |
| LTO 时机 | Linux/Windows：`-O2 -flto`；Darwin：用 clang/gcc，zig host 不可用 | LTO 放在**发布**构建，不进 Debug/ASan（编译时间与调试信息质量都变差） |
| 调试 | `-g -fno-omit-frame-pointer -O0`（Debug） | `-fno-omit-frame-pointer` 是 perf/ASan 栈可读的前提，Debug 和 sanitizer 构建都要有 |
| 优化 | `-O0`(Debug) / `-O2`(Release，默认) / `-O3`(计算密集再考虑) | Release 不额外加 `-ffast-math`（破坏 IEEE 与可复现） |
| 可复现 | `-ffile-prefix-map=$PWD=. -fdebug-prefix-map=$PWD=.` | 配合固定 `SOURCE_DATE_EPOCH`；PE 还要处理时间戳 |
| 语言标准 | C：`-std=c11`（保守）/ `-std=c17`（推荐）；C++：`-std=c++20`（本模板默认）/ `c++23` 谨慎 | CMake 里 `C_STANDARD=11`、`CPP_STANDARD=20` 已与 `ci.conf` 对齐；zig 默认用 `-std=gnu11`（CMake 传的），想严格写 `c11` 要显式关 gnu 扩展 |
