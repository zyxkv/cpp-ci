# Lean 4 + DeepSeek：LLM 辅助形式化证明模块

> 位置：`ci/` · Lean 工程 `ci/proofs/lean/` · 工具 `ci/scripts/deepseek_lean.py` · lane `ci/scripts/lanes/proof.sh`
>
> 一句话：**LLM 只负责"猜证明"，Lean 内核负责"判对错"**。任何没有通过 `lake build` 且不再含 `sorry` 的结果一律不算成功，也绝不进入产物。

---

## 1. 目标与边界

本模块是通用 C/C++ CI 模板里的一个可选 lane（`scripts/lanes/proof.sh`），做三件事：

1. **门禁（check）**：`lake build` 必须通过，且源码里不允许出现 `sorry` / `admit`（"看起来对"但没证明的占位一律算失败）。
2. **补证明（prove）**：对每个 `sorry` 迭代调用 DeepSeek `/chat/completions`，把 Lean 的**真实编译错误**回灌给模型，把候选证明写回文件再跑 `lake build`；只有内核接受才落盘。
3. **离线演示（mock）**：没有 API key 时，用 `proofs/lean/mock_proofs.json` 里的证明片段走完全相同的"填充 → build → 校验 → 报告"链路，保证整条 CI 在本机/无网/无 key 时可验证。

**边界（很重要）**：本模块证明的是**抽象模型**（size 不变量、取模下标界、FIFO 顺序），不是 C 代码本身。抽象模型与 C 实现之间的 refinement（精化）关系不在 Lean 里证明，见 §8 的信任边界。

---

## 2. 架构

```mermaid
flowchart LR
    C["C 代码<br/>sample/src/ringbuf.c"] --> S["规约 / 抽象模型<br/>invariant: size ≤ cap, head/tail 取模"]
    Q["QCP 生成的 VC<br/>（可选：QCP → Lean 目标）"] --> S
    S --> T["Lean 4 定理<br/>proofs/lean/RingBuf.lean"]
    T -->|"含 sorry"| P["deepseek_lean.py prove/mock<br/>生成候选证明"]
    P --> B["lake build<br/>Lean 内核检查"]
    B -->|"失败：错误回灌"| P
    B -->|"成功且无 sorry"| A["只接受 kernel-checked 结果<br/>写回源文件（先备份）"]
    A --> R["report: reports/lean_proof.json<br/>sha256 / 尝试次数 / lean 版本"]
    A --> C2["证书归档<br/>reports/logs/lean_filled_*/"]
    B -->|"check 模式"| G["CI 门禁：有 sorry 即 fail"]
```

文字版（同一条流水线）：

```text
 C 代码 ──(手写 invariant / QCP VC)──▶ Lean 定理（可能带 sorry）
                                            │
                          ┌─────────────────┴─────────────────┐
                          │  check（门禁）                     │  prove / mock（补证明）
                          │  lake build + 扫 sorry             │  循环：候选证明 → lake build
                          │  有 sorry ⇒ fail                   │  失败信息回灌模型；成功即接受
                          └─────────────────┬─────────────────┘
                                            ▼
                              只接受 kernel-checked 结果
                          reports/lean_proof.json + sha256 + 归档
```

---

## 3. Lean 工程：`proofs/lean/`

| 文件 | 作用 |
|---|---|
| `proofs/lean/lakefile.toml` | lake 工程（`ringbuf_proofs`，目标 `RingBuf`，**零依赖，无 Mathlib**） |
| `proofs/lean/lean-toolchain` | `leanprover/lean4:v4.36.0`（elan 自动按此切换） |
| `proofs/lean/RingBuf.lean` | 抽象模型与定理；含 1 个 `sorry` 靶子 |
| `proofs/lean/mock_proofs.json` | 离线 mock：靶子 id → 证明片段 |

选 **Lean 4 core（不用 Mathlib）** 的原因：首次构建 < 1 s、无需下载几百 MB 的 Mathlib、离线可复现，且本模块需要的引理（`omega`、`simp`、列表、取模）都在 core 里。

### 3.1 定理列表（9 个，其中 1 个是靶子）

| # | 定理 | 含义 | 状态 |
|---|---|---|---|
| 1 | `mod_lt_cap` | 任意下标 `i % cap < cap`（对应 `% rb->cap`） | ✅ 已证 |
| 2 | `next_index_lt_cap` | 头指针推进 `(head+1) % cap` 仍是合法下标 | ✅ 已证 |
| 3 | `size_wf_push` | 不变量 `size ≤ cap` 在 push 后保持 | ✅ 已证 |
| 4 | `size_push_mono` | push 不会让 size 变小 | ✅ 已证 |
| 5 | `size_push_step` | push 后 size 要么不变、要么恰好 +1 | ✅ 已证 |
| 6 | **`pop_push_roundtrip`** | push 成功后立刻 pop，size 回到原值（互逆） | 🎯 **sorry 靶子** |
| 7 | `pushL_length_le` | 列表模型下长度不变量保持 | ✅ 已证 |
| 8 | `popL_pushL_cons` | FIFO：非空队列 push 后 pop 仍取到原队首，顺序不被打乱 | ✅ 已证 |
| 9 | `sizeOf_le_cap` | `ringbuf_size` 的 head/tail 抽象不超过 cap | ✅ 已证 |

靶子的"题面"（prover 要补的就是这里）：

```lean
/-- push 与 pop 互逆：push 成功后立刻 pop，size 回到原值。
    ——— 本定理是 prover 靶子（以 sorry 留空）。 -/
theorem pop_push_roundtrip (cap size : Nat) (h : size + 1 < cap) :
    pop cap (push cap size) = size := by
  -- PROOF_TARGET: pop_push_roundtrip
  sorry
```

`-- PROOF_TARGET: <id>` 是给工具用的稳定锚点：工具优先按它取 target id，没有再回退到"最近一个 theorem/lemma 名"。

### 3.2 靶子的参考证明（mock 用的就是它）

```lean
unfold push pop
simp only [h, ↓reduceIte, Nat.succ_ne_zero, Nat.succ_sub_one]
```

思路：`h : size + 1 < cap` ⇒ push 必然走成功分支，size 变 `size + 1`；pop 时 `size + 1 ≠ 0`，故 `(size+1) - 1 = size`。

---

## 4. 工具：`scripts/deepseek_lean.py`

```text
python3 scripts/deepseek_lean.py check  [--dir proofs/lean]
python3 scripts/deepseek_lean.py prove  [--dir ...] [--restore] [--max-attempts N]
python3 scripts/deepseek_lean.py mock   [--dir ...] [--restore] [--mock-file ...]
```

配置来源：`ci.conf`（`PROOF_DIR` / `LEAN_TIMEOUT_S` / `DEEPSEEK_MODEL` / `DEEPSEEK_BASE_URL` / `DEEPSEEK_MAX_ATTEMPTS` / `STRICT`），环境变量同名优先。**API key 只从环境变量 `DEEPSEEK_API_KEY` 读，绝不写进仓库。**

### 4.1 三种模式

| 模式 | 输入 | 行为 | 成功条件 |
|---|---|---|---|
| `check` | 工程 | `lake build` + 扫描（先剥注释再找 `sorry`） | build 通过 **且** 0 处 sorry |
| `prove` | 有 `DEEPSEEK_API_KEY` | 每个靶子最多 N 次：调模型 → 写回 → build → 失败回灌 | build 通过 且 该靶子不再含 sorry |
| `mock` | `mock_proofs.json` | 与 prove 同一套校验，只是证明来自 JSON 而非模型 | 同上 |

退出码：`0` = pass 或 skip（细节看 `reports/lean_proof.json` 的 `status`），`1` = fail。**skip（缺 key / 缺工具 / 无 mock 文件）在 `STRICT=1` 时返回 1。**

### 4.2 安全规则（代码里硬编码，不靠提示词自觉）

- `lake build` 返回码非 0 ⇒ 候选证明一律丢弃（只看内核，不看模型自信程度）；
- 写回前把原文件备份到 `reports/logs/lean_backup_<stamp>/`；
- 候选片段里出现 `sorry` / `admit` / `axiom` / `native_decide` / `unsafe` / `implemented_by` ⇒ 直接拒绝（不浪费一次 build）；
- 候选片段里出现 `theorem` / `lemma` / `example` ⇒ 拒绝（只允许 tactic 片段，防止模型偷偷改题面）；
- 每个靶子替换后检查 sorry 计数必须恰好减 1（防止候选自带 sorry 或替换错位置）；
- `--restore`：验证后把源文件恢复成原始（保留靶子，便于重复演示），填充版归档到 `reports/logs/lean_filled_<stamp>/`。

### 4.3 产物

| 路径 | 内容 |
|---|---|
| `reports/proof.json` | lane 汇总（status / duration / cases），由 `common.sh` 的 `lane_finish` 写 |
| `reports/lean_proof.json` | 明细：mode、model、Lean/Lake 版本、每个靶子的尝试次数与是否被接受、每次尝试的 build 输出摘要、最终文件 sha256、原始 sha256 |
| `reports/logs/lean_prove.log` | 每次尝试的完整记录（候选证明原文 + lake build 输出） |
| `reports/logs/lean_lane.log` | lane 终端输出 |
| `reports/logs/lean_backup_*/` | 写回前的原始文件备份 |
| `reports/logs/lean_filled_*/` | 验证通过的填充版本（证书归档，供人工 review） |

---

## 5. 提示词模板

System：

```text
你是一个 Lean 4 定理证明器。当前项目只依赖 Lean 4 标准库（core），没有 Mathlib。
任务：把目标定理中的 sorry 替换成一个完整、能被 Lean 内核检查通过的证明。
硬性要求：
1. 只输出用于替换 sorry 的证明片段（tactic 模式；不要重复 theorem 语句，不要输出代码围栏，不要解释）。
2. 禁止 sorry / admit / axiom / native_decide / unsafe / implemented_by；禁止引入任何新公理或新假设。
3. 不要修改定理陈述、不要改动上下文里的其它定义。
4. 如果确实无法证明，只输出一行 NO_PROOF。
```

User（程序拼接，动态部分见 <...>）：

```text
环境：Lean 4（core，无 Mathlib）版本：<lean --version>
项目目录：proofs/lean
目标文件：proofs/lean/RingBuf.lean
目标定理 id：pop_push_roundtrip

目标定理陈述（sorry 保留为占位）：
<从 theorem 声明到 sorry 的片段>

当前目标状态（trace_state 输出）：
⊢ pop cap (push cap size) = size

文件当前内容（<<<SORRY>>> 是需要你补全的位置）：
<整份文件，靶子处标记 <<<SORRY>>>

上一次尝试的 Lean 编译输出（请据此修正；可能包含 unsolved goals）：
<上一次 lake build 的 error 输出，保留最后 4000 字符>

请只输出替换 <<<SORRY>>> 的证明片段（tactic 序列）。无法证明则输出 NO_PROOF。
```

（实际 prompt 里各段用三个反引号包裹，并标注 lean 语言；这里为可读性省略。）

**目标状态从哪来？** 工具先用 `trace_state` 探一次：

```lean
  trace_state
  sorry
```

把 build 输出里的 `⊢ ...` 抓出来塞进 prompt。这样模型第一轮就能看到 goal，而不是盲猜。探针是 best-effort：拿不到 goal 就不带这一段，不影响主流程。

---

## 6. 失败重试策略

| 情况 | 处理 |
|---|---|
| 候选含禁用词 / 含 theorem 声明 | 不打 build，直接拒绝，记一次失败（省时间） |
| build 失败（类型错/unsolved goals） | 把**完整错误输出**作为 `last_error` 回灌，下一轮重来；最多 `DEEPSEEK_MAX_ATTEMPTS` 次 |
| 模型输出 `NO_PROOF` | 记一次失败，换策略提示重新请求 |
| HTTP 401/429/5xx、网络错误 | 记为失败并继续（不 crash）；401 说明 key 不对，直接让全流程 fail 并给出清晰原因 |
| build 超时 | rc=124，按失败处理（`LEAN_TIMEOUT_S`） |
| 全部 N 次失败 | 该靶子**回滚**到尝试前内容（文件保持可构建），lane fail；绝不把半成品写进仓库 |

重试时 `temperature=0.2`、`max_tokens=2048`，每次把历史错误**累积**进 prompt（错误信息本身是最强信号）。真实 key 场景建议 5 次；成本敏感可降到 3。

---

## 7. 防幻觉规则（"看起来对"不算对）

1. **只信内核**：验收标准是 `lake build` rc=0 且 sorry 计数归零，不是模型说"证明如下"。
2. **不许 sorry/admit 换皮**：候选与最终文件都做 token 级扫描（注释先剥掉，避免注释里的示例文字误报）。
3. **不许改题**：只允许替换 `sorry` 这一个 token；候选里出现 theorem/lemma 声明即拒绝。
4. **不许新公理**：`axiom` / `native_decide` / `unsafe` / `implemented_by` 一律拒绝（`native_decide` 会把正确性押在编译器的 native 求值上）。
5. **失败即回滚**：任何未通过内核的候选都不落盘；原文件有备份，`--restore` 可完全还原。
6. **证书可审计**：每次尝试的候选证明 + build 输出 + 最终 sha256 全部留档，人工能复查"到底证明了什么"。

---

## 8. 与 QCP 的关系

- QCP 的后端本身支持 Rocq/Lean（仓库 `QCP/repo/Lean` 有 Lean 侧库/基础设施），它的主要产物是 **VC（验证条件）**。
- 本模块是"**LLM 补证明**"的通用外壳：它不关心目标是手写 invariant 还是 QCP 生成的 Lean 目标，只要目标在 Lean 工程里、`lake build` 能跑，就能：
  1. 直接把 QCP 导出的 Lean 目标文件放进 `proofs/lean/`（或 `PROOF_DIR` 指向的目录）；
  2. 用 `check` 当门禁，用 `prove` 尝试自动补 `sorry`。
- 目前 `proofs/lean/` 里是**独立形式化**（ringbuf 的抽象模型），不依赖 QCP 运行；这样 CI 不引入 QCP 依赖，QCP 侧产物可以按需叠加。
- 如果要接 QCP 的 Lean 目标：把 QCP 输出的 `.lean` 文件和它的 import 路径放进工程、在 `lakefile.toml` 里加 `require`（或 `LEAN_PATH`），然后把 `PROOF_DIR` 指过去即可。注意 QCP 若依赖 Mathlib，首次构建会慢很多（分钟级），`LEAN_TIMEOUT_S` 要相应调大。

---

## 9. 成本 / 延迟 / 准确率预期与局限

**成本/延迟（经验值，deepseek-chat 级别模型）**

| 项 | 量级 |
|---|---|
| 单次 `lake build`（本工程） | 0.2–0.5 s（冷启动首次 ~1 s） |
| 单次 chat 请求（~2k prompt + ≤2k 输出） | 1–5 s，按 token 计费；一个目标通常 1–3 次 |
| 一个靶子端到端 | 秒级~十几秒；mock 模式 < 1 s |
| 一次 CI lane | mock/check 秒级；prove 视靶子数量线性增长 |

**准确率预期**：简单引理（`omega`/`simp` 类，如本仓库靶子）一次通过率高；带归纳/构造性证明的目标要靠重试和错误回灌；复杂的不变量（涉及列表递归、位运算）可能需要人工介入。**不要指望"零人工"**——LLM 的产出只是候选，内核是唯一裁判。

**局限与信任边界**

1. **信任边界在抽象模型**：Lean 证明的是 `push/pop/size` 的数学模型，不是 C 代码的可执行语义。C 与模型之间的对应（refinement）要么人工 review，要么用 QCP 之类的工具生成 VC 后再证。
2. **模型可能给出错误证明**：会被 `lake build` 拒绝（这正是本设计的意义）；但**内核通过 ≠ 定理有意义**——题面写错（例如 invariant 太弱）时，证明再漂亮也没用。所以 `RingBuf.lean` 的定理陈述要人工评审。
3. **axiom / native_decide 是后门**：本工具在候选层面拒绝它们，但若人工提交的源码里出现，`check` 目前只查 sorry/admit；建议扩展到 `axiom`（可作为后续增强）。
4. **9 个定理 ≠ C 代码正确**：本模块是"LLM 补证明"链路的**能力演示 + 门禁**，不是 ringbuf 的完整功能正确性证明（没有证明 `ringbuf_push` 真的写入 `data[head]`、`memcpy` 行为等）。

---

## 10. 如何接真实项目

**契约 → 定理的映射建议**

| C 侧 | Lean 侧 |
|---|---|
| 结构体不变量注释（`size ≤ cap`） | `theorem ..._wf / ..._inv`（本仓库 #3） |
| 函数前后条件（pre/post） | 带 `h : pre` 假设、结论为 post 的定理（本仓库 #6） |
| "操作后长度变化" | `_mono` / `_step`（#4 #5） |
| 数组下标/取模安全 | `_lt_cap` 类界引理（#1 #2 #9） |
| 顺序语义（FIFO/LIFO） | 列表/序列模型上的等式（#7 #8） |

**落地步骤**

1. 把 C 的 invariant 写成 Lean 里 `structure + def` 的抽象状态（不要一上来就嵌入 C 语义）；
2. 先写**能编译的**定理陈述（题面），证明留 `sorry`，并打 `-- PROOF_TARGET: id` 标签；
3. 跑 `check` 拿到门禁基线（此时应当 fail，证明"靶子确实存在"）；
4. 跑 `prove`（有 key）或 `mock`（离线），把通过内核的证明落盘；
5. 人工 review 归档的 `lean_filled_*`，确认题面没写弱 / 没写错；
6. 把 `proofs/lean` 纳入版本管理，`PROOF_ENABLED=1` 进 nightly 档。

**证明维护成本**：定理一旦证明完成，只要抽象模型和定理陈述不变，`lake build` 会持续用内核重新校验（这就是回归测试）；代价是新 toolchain 升级可能带来 deprecation/API 变化（本工程已避开 `if_pos`/`if_neg` 这类易变 lemma，改用的 `simp only [...]` 更稳）。建议 toolchain 固定在 `lean-toolchain` 里（本工程固定 `v4.36.0`）。

---

## 11. 使用方式

### 11.1 离线（本机，无 key）—— 已验证

```bash
cd standard

# 门禁：有 sorry 就 fail
python3 scripts/deepseek_lean.py check          # 预期 exit 1（靶子还在）

# lane：无 key 自动走 mock，填充后 build 校验，再恢复靶子
PROOF_ENABLED=1 PROOF_RESTORE=1 bash scripts/lanes/proof.sh   # 预期 pass
```

说明：`ci.conf` 里 `PROOF_ENABLED=0`（默认关）。本 lane 支持用环境变量强制开启（`ci.conf` 头部约定"环境变量同名可覆盖"，`proof.sh` 在 source `common.sh` 之后恢复了调用者显式给的值）：

```bash
PROOF_ENABLED=1 bash scripts/lanes/proof.sh                    # 填充后保留证明
PROOF_ENABLED=1 PROOF_RESTORE=1 bash scripts/lanes/proof.sh    # 验证后恢复靶子（可重复演示）
```

### 11.2 真实 key

```bash
export DEEPSEEK_API_KEY=sk-...
cd standard && PROOF_ENABLED=1 bash scripts/lanes/proof.sh
# 有 key ⇒ 自动走 prove 模式；模型输出只作为候选，lake build 通过才接受
```

`ci.conf` 里可调 `DEEPSEEK_MODEL`（默认 `deepseek-chat`）、`DEEPSEEK_MAX_ATTEMPTS`（默认 5）、`LEAN_TIMEOUT_S`（默认 300）。

### 11.3 接入 `make proof` / `make all`

`run_ci.sh` 的 `all` 档在 `PROOF_ENABLED=1` 时会带上 proof lane。本机因为 `ci.conf` 里是 0，需要 `ci.conf.local`（`common.sh` 支持）或直接调 lane；本仓库未改动 `ci.conf`。

---

## 12. 实测证据（2026-12-10，macOS arm64）

### 12.1 工具链安装

```text
$ elan toolchain install stable
info: downloading https://releases.lean-lang.org/lean4/v4.36.0/lean-4.36.0-darwin_aarch64.tar.zst
info: installing ~/.elan/toolchains/leanprover--lean4---v4.36.0
leanprover/lean4:v4.36.0 installed - Lean (version 4.36.0, arm64-apple-darwin24.6.0, commit 611c117bfaf7b7ae1cfcf246ce6fba31e8f509e9, Release)

$ elan default leanprover/lean4:v4.36.0
info: default toolchain set to 'leanprover/lean4:v4.36.0'
```

```text
$ cd proofs/lean && elan toolchain list
leanprover/lean4:v4.36.0

$ lean --version
Lean (version 4.36.0, arm64-apple-darwin24.6.0, commit 611c117bfaf7b7ae1cfcf246ce6fba31e8f509e9, Release)

$ lake --version
Lake version 5.0.0-src+611c117 (Lean version 4.36.0)
```

### 12.2 `lake build`（原始状态，含 sorry 靶子——build 成功但警告 sorry）

```text
$ cd proofs/lean && lake build
⚠ [2/4] Built RingBuf (246ms)
warning: RingBuf.lean:63:8: declaration uses 'sorry'
Build completed successfully (4 jobs).
```

注意：Lean 允许 `sorry` 通过 build（只给 warning），**所以门禁必须自己扫 sorry**，这正是 `check` 模式存在的原因。

### 12.3 `check` 门禁（靶子存在 ⇒ fail，符合预期）

```text
$ python3 scripts/deepseek_lean.py check
[deepseek_lean] FAIL: lake build OK 但发现 1 处未证明目标（sorry/admit）：pop_push_roundtrip(proofs/lean/RingBuf.lean:66)
[deepseek_lean] 写入 reports/lean_proof.json（status=fail，0.29s）
exit 1
```

### 12.4 lane `mock` 模式（无 key，端到端 pass）

```text
$ PROOF_ENABLED=1 PROOF_RESTORE=1 bash scripts/lanes/proof.sh
[00:38:26] proof: mode=mock dir=proofs/lean model=deepseek-chat restore=1
[deepseek_lean] PASS: pop_push_roundtrip 已由 mock 证明填充并通过 lake build
[deepseek_lean] PASS: mock 填充 1 个目标并通过 lake build + 无 sorry
[deepseek_lean] RESTORE: 已把 1 个文件恢复为原始（含 sorry 靶子）；填充版本归档在 reports/logs/lean_filled_20261210_003826/
[deepseek_lean] 写入 reports/lean_proof.json（status=pass，1.08s）
[00:38:27] proof: PASS（mock 填充 1 个目标并通过 lake build + 无 sorry）
[00:38:27] lane proof: pass (mode=mock model=deepseek-chat)
exit 0
```

填充后的目标（归档在 `reports/logs/lean_filled_20261210_003826/RingBuf.lean`）：

```lean
theorem pop_push_roundtrip (cap size : Nat) (h : size + 1 < cap) :
    pop cap (push cap size) = size := by
  -- PROOF_TARGET: pop_push_roundtrip
  unfold push pop
  simp only [h, ↓reduceIte, Nat.succ_ne_zero, Nat.succ_sub_one]
```

### 12.5 lane `check` 模式（临时移走 mock 文件，验证门禁 fail 路径）

```text
$ PROOF_ENABLED=1 bash scripts/lanes/proof.sh     # 此时无 mock 文件 ⇒ 自动 check
[00:38:07] proof: mode=check dir=proofs/lean model=deepseek-chat restore=0
[deepseek_lean] FAIL: lake build OK 但发现 1 处未证明目标（sorry/admit）：pop_push_roundtrip(proofs/lean/RingBuf.lean:66)
[00:38:08] lane proof: fail (mode=check 未通过: ...)
exit 1
```

### 12.6 跳过 / STRICT 语义

```text
$ bash scripts/lanes/proof.sh                    # ci.conf 里 PROOF_ENABLED=0
[00:38:08] lane proof: skip (PROOF_ENABLED=0)    # exit 0，skip ≠ pass

$ STRICT=1 python3 scripts/deepseek_lean.py prove
[deepseek_lean] SKIP: 未设置 DEEPSEEK_API_KEY，跳过真实证明（可用 mock 模式离线验证整条链路）
[deepseek_lean] FAIL: STRICT=1 要求真实 key
exit 1
```

### 12.7 真实 API 路径（用无效 key 验证链路确实打到 `api.deepseek.com`）

```text
$ DEEPSEEK_API_KEY=sk-REDACTED-NOT-A-KEY python3 scripts/deepseek_lean.py prove --max-attempts 1
[deepseek_lean]   attempt 1/1: API 错误: HTTP 401 Authorization Required:
  {"error":{"message":"Authentication Fails, Your api key: ****ting is invalid (request_id: ...)","type":"authentication_error",...}}
[deepseek_lean] FAIL: pop_push_roundtrip 在 1 次尝试后仍未证明
[deepseek_lean] FAIL: 未证明目标: pop_push_roundtrip
exit 1
FILE_UNCHANGED                                    # 失败不落盘，源文件字节不变
```

这次运行同时验证了 **goal 探针**有效（`reports/logs/lean_prove.log`）：

```text
[goal-probe] ident=pop_push_roundtrip rc=0
⊢ pop cap (push cap size) = size
```

### 12.8 错误证明会被内核拒绝（安全性验证）

把 mock 换成一个错误的证明（`omega`，无法证明该等式）：

```text
$ python3 scripts/deepseek_lean.py mock --mock-file /tmp/bad_mock.json
[deepseek_lean] FAIL: pop_push_roundtrip mock 证明未通过内核检查
[deepseek_lean] FAIL: mock 未覆盖或未通过的目标: pop_push_roundtrip
exit 1
FILE_UNCHANGED                                    # 未通过内核的证明不会被写入
```

### 12.9 `reports/proof.json`（lane 汇总，最终状态）

```json
{
 "lane": "proof",
 "tool": "lean4@4.36.0",
 "status": "pass",
 "duration_s": 1.0,
 "notes": "mode=mock model=deepseek-chat",
 "cases": [
  {"name": "pop_push_roundtrip", "status": "pass", "detail": "attempts=1 source=mock"},
  {"name": "file:proofs/lean/RingBuf.lean", "status": "pass", "detail": "sha256=b798a652a61c1789"}
 ]
}
```

### 12.10 `reports/lean_proof.json`（明细，节选）

```json
{
 "lane": "proof", "mode": "mock", "status": "pass",
 "notes": "mock 填充 1 个目标并通过 lake build + 无 sorry",
 "project": "proofs/lean", "model": "deepseek-chat",
 "base_url": "https://api.deepseek.com", "max_attempts": 5,
 "lean_version": "Lean (version 4.36.0, arm64-apple-darwin24.6.0, ... Release)",
 "lake_version": "Lake version 5.0.0-src+611c117 (Lean version 4.36.0)",
 "duration_s": 1.08, "restored_original": true,
 "targets": [{"id": "pop_push_roundtrip", "file": "proofs/lean/RingBuf.lean",
              "line": 66, "accepted": true, "attempts": 1, "source": "mock"}],
 "attempts": [{"target": "pop_push_roundtrip", "attempt": 1, "source": "mock",
               "accepted": true, "build_rc": 0,
               "build_output_excerpt": "✔ [2/4] Built RingBuf (248ms)\nBuild completed successfully (4 jobs).\n",
               "snippet": "unfold push pop\nsimp only [h, ↓reduceIte, Nat.succ_ne_zero, Nat.succ_sub_one]"}],
 "final_files": [{"path": "proofs/lean/RingBuf.lean",
                  "sha256": "b798a652a61c178953da80a388fb3142564f0e7aa36a4454f2297bbe4661755a",
                  "original_sha256": "1bff64aca9bc95718a51ed3d7ddd0a4e527068c50a09c368de130d92d92299bb"}],
 "log": "reports/logs/lean_prove.log"
}
```

---

## 13. 已知限制 / 后续可做

- `check` 目前只查 `sorry`/`admit`；可扩展查 `axiom`、`native_decide`、`implemented_by`。
- 替换按行号定位；多个靶子时每次替换后重新扫描，但**同一行多个靶子**不支持（极少见；用 `PROOF_TARGET` 标签 + 单靶子一行即可）。
- 模型调用没有并发；靶子多时可并行化（每个靶子独立文件时安全）。
- 未做 lake 增量缓存优化；真实项目（带 Mathlib）首次构建会慢，需调大 `LEAN_TIMEOUT_S`。`LEAN_JOBS` 目前未映射到 `lake build`（lake 自己按 CPU 并行），配置项保留供未来使用。
- 证书归档目前是"最终 .lean + json 报告"；可加签名/时间戳服务做不可篡改归档。
