# Linux 交叉编译、缓存和板端测试

在含 ci/ 的项目根目录运行下列命令。工程需要提供 CMake 默认构建目标。初次接入运行 `cppci init .`，在本仓库试用内置 C/C++ 示例时跳过初始化。

## 交叉编译

```bash
cppci doctor
CROSS_MODE=cmake CROSS_TARGET=aarch64-linux-gnu STRICT=1 cppci run cross
```

新初始化的项目默认使用这个 CMake 路径，直接构建项目的 SRC_DIR。内置 sample 保留原 Zig 多平台矩阵，可用 CROSS_MODE=cmake 选择同一条工程构建路径。默认使用 Zig 0.14.1 兼容的 cc、c++、ar、ranlib。Linux 目标支持 aarch64 和 x86_64，ABI 可用 gnu 或 musl。目标文件按架构和 Zig 版本保存在 ci/build-cross/，与主机、Sanitizer 构建隔离。cross 仅编译链接，运行项显示 skip。

需要板厂 SDK 时，设置 `CROSS_TOOLCHAIN=/absolute/path/to/toolchain.cmake`，在工具链文件中声明实际 Linux 架构、编译器、sysroot 和查找规则。CROSS_TARGET 应与工具链一致。可用 `CROSS_ARGS="-DMY_FEATURE=ON -DMY_OPTION=OFF"` 添加按空白分隔的选项。切换 SDK、编译器或移除选项时建议换新的 BUILD_DIR。Debug 为默认构建类型，保留项目断言。

## 编译缓存

主机 build 和上述工程交叉构建通过 CMake 的 C/C++ compiler launcher 使用 ccache。CACHE_MODE 可选 auto、required 或 off。required 在找不到 ccache 时失败。编译缓存与 Ninja 增量构建分开计量，无需编译时命中数可为零。支持统计日志的 ccache 将本轮计数写入 ci/reports/logs/ 下对应的 build-cache.txt、cross-cache.txt 或 board-cache.txt。用 CCACHE_DIR 指定持久化缓存目录。仅在信任边界相同的作业间共享缓存。Sanitizer、旧样例矩阵和链接步骤未接入此启动器。

## 显式执行板端测试

```bash
# 仅在获准的可信目标上执行已审查的程序。下面的测试名来自内置示例。
BOARD_HOST=my-linux-board BOARD_TESTS="test_ringbuf test_mathx" \
  CACHE_MODE=required STRICT=1 cppci run board
cppci status --json
```

- board 不随 fast、full 或 all 自动执行。只为可信代码和获准的主机调用它。目标需要已验证的 SSH 主机密钥、非交互登录、Linux、Python 3.8+，以及可执行的临时目录和兼容的动态加载器。远端使用现有普通用户权限，测试程序本身没有沙箱。
- BOARD_TESTS 是构建目录内的无参数可执行文件列表，按空白分隔。BOARD_LIBS 按相同规则列出额外共享库，例如 `BOARD_LIBS="libexample.so.1"`。可用构建目录内的符号链接提供 SONAME。上传后文件平铺，文件名不能冲突。目前不转发 CTest 参数、fixture 或数据文件。
- 每次运行先清理并重建交叉目标，保留 ccache。检查本地 ELF 架构、远程系统和机器类型，通过单次严格校验的 SSH 连接传输文件。远端在独立临时目录校验 SHA-256，依次执行并清理，默认每项 60 秒，BOARD_TIMEOUT_S 可取 1 到 3600。失败、超时、缺失产物及空用例列表均令 board 失败。
- ci/reports/board.json 的 cross 行是构建状态，余下各行才是测试。logs/board.log 包含目标架构、共享库哈希和每项尾部输出。退出码 124 表示超时或程序返回同值，负值表示信号。报告包含敏感路径时勿公开。每次 run 会覆盖上轮结果，请及时归档。
