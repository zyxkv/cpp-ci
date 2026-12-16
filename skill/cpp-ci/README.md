# cpp-ci skill + cppci 工具（DSH 插件包）

把通用 C/C++ CI 打包成 **skill（指令）+ 工具（CLI）**，安装一次，之后任何 C/C++ 任务都能直接用。

## 组成

| 文件 | 作用 |
| --- | --- |
| `SKILL.md` | 技能说明（何时用、工作流、规则、参考文档索引） |
| `bin/cppci` | CLI：doctor / init / run / status / proof / self-check |
| `install.sh` | 安装到 `~/.dsh/skills/cpp-ci`，并把模板/参考文档一起放入 |

模板与文档不在本目录重复维护：安装时从 `../../ci` 同步；插件 bundle 由 `build-bundle.sh` 从其生成。

## 安装 / 更新

```bash
bash verify-ci/skill/cpp-ci/install.sh --check
```

- 默认安装到 `~/.dsh/skills/cpp-ci`（DSH 用户级 skill 根，rank 400）；
- 软链 `~/.local/bin/cppci`（确保该目录在 PATH）；
- `--check` 会跑 `cppci doctor` 与内置 sample 的 `self-check`；
- 自定义：`DSH_HOME=... BIN_DIR=... STANDARD_DIR=... bash install.sh`。

安装后新会话会出现在 skill 目录中（本会话需重启/新会话发现）；不进 DSH 也能直接用 CLI：

```bash
cppci guide
cppci doctor
cd my-project && cppci init . && cppci run fast
```

## 在 DSH 会话里怎么用

1. 加载技能：`skill cpp-ci`（或提到 C/C++ CI 时由 skill 目录自动匹配）；
2. 按技能里的工作流调用 `cppci doctor/init/run`；
3. 证据看 `<project>/ci/reports/summary.md`。

## 验证

```bash
DSH_HOME=/tmp/dsh-test BIN_DIR=/tmp/dsh-test/bin bash install.sh --check
```
