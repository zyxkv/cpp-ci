---
name: cpp-ci
description: 在 C/C++ 工程开发、修复与交付时，用 cppci 执行 CMake 增量构建、CTest、Clang 静态分析和 Sanitizer 检查。也用于接入 C/C++ CI、ccache、Linux ARM64 交叉编译和授权的板端测试。
---

# C/C++ 开发验证

使用 PATH 中的 `cppci` 或本技能目录的 `bin/cppci`。运行 `cppci doctor` 核对工具，先检查项目的 CMakePresets、测试名和现有 CI。命令在目标工程根目录执行。

- 已接入的工程查看 `ci/ci.conf` 和本地覆盖项。模板独立于安装的 CLI，更新 CLI 后确认工程脚本支持要用的选项。
- 普通开发任务保留现有构建流程。用户要求接入时才用 `cppci init .`，已有 ci 目录先比较，避免用会删目录的 `--force`。只做评估时用临时副本。非 CMake 工程沿用其原生构建与测试。
- 小改动先增量构建相关目标，再执行 `ctest --test-dir ci/build --no-tests=error -R '^用例名$' --output-on-failure`。单独 run test 不会重编译。修改公共头文件或共享库后扩大回归范围。
- 完成一次改动执行 `STRICT=1 cppci run fast`。测试独立时设 `CTEST_PARALLEL_LEVEL=4`。交付前执行 `STRICT=1 REQUIRED_LANES=format,build,test,lint,sanitize cppci run full`，并发代码加 `TSAN=1` 并将 tsan 加入必需列表。数值敏感工程另跑 Release。clangd 使用主机构建的 compile_commands.json。
- 用 `cppci status --json`、`ci/reports/summary.md` 和 `ci/reports/logs/` 定位失败。每次 run 会覆盖报告，在本地分别归档。对外只分享经检查的 result.json，不发送详细日志、测试源码或设备信息。核对退出码、overall、用例数和 skip，保留原始断言及告警级别。说明实测范围、遗留失败和未测平台。
- 仅在需要时执行 all。交叉编译成功只证明构建。板端运行要求已授权的主机、可信 SSH 身份和确认可执行的测试。不要为验证擅自访问硬件接口、重启或更改 SSH 信任配置。

## Linux 交叉编译与执行

- 先读 [目标配置](template/docs/linux-board.md)。`CACHE_MODE=required CROSS_MODE=cmake cppci run cross` 构建 Linux ARM64，其他 ABI 设置 CROSS_TARGET，厂商 SDK 通过 CROSS_TOOLCHAIN 指定。主机 build、Linux cross 与 board 默认自动使用 ccache，按本轮 logs/*-cache.txt 判断是否命中。
- 用户已指定可运行测试的可信设备时，显式设置 BOARD_HOST、BOARD_TESTS 和所需 BOARD_LIBS，再单独执行 `cppci run board`。这一步重建、上传并执行指定文件。检查 board.json 和 logs/board.log 中的目标架构、哈希、输出和退出码。区分通用 ARM64 主机验证与具体开发板实测。
