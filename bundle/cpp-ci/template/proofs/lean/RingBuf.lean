/-
  proofs/lean/RingBuf.lean — sample/src/ringbuf.{h,c} 的抽象模型与定理

  本文件不嵌入 C 语义，而是抽出 C 实现正确性所依赖的三组事实：
    1. 环形下标：`(i + 1) % cap` 一定落在 [0, cap)；
    2. 抽象 size：push 只会 +1 或不变，size ≤ cap 是不变量；
    3. 列表模型：FIFO 顺序（push 追加到尾部、pop 从头部取）与 push/pop 互逆。

  信任边界：定理只对抽象模型成立；抽象模型与 C 代码之间的对应
  （refinement）不在 Lean 里证明，见 docs/lean-deepseek.md。

  注意：`pop_push_roundtrip` 故意以 `sorry` 留空，作为 DeepSeek prover 的靶子。
  用 `python3 scripts/deepseek_lean.py check` 会因 sorry 而失败；
  `... mock` / `... prove` 会填上证明并重新用内核校验。
-/

namespace RingBuf

/-! ## 1. 环形下标运算的界引理 -/

/-- 任意下标取模都落在 [0, cap)（对应 ringbuf_push/pop 里的 `% rb->cap`）。 -/
theorem mod_lt_cap (cap i : Nat) (hcap : 0 < cap) : i % cap < cap :=
  Nat.mod_lt i hcap

/-- 头指针推进一格后仍是合法下标（对应 `next = (head + 1) % cap`）。 -/
theorem next_index_lt_cap (cap head : Nat) (hcap : 0 < cap) :
    (head + 1) % cap < cap :=
  Nat.mod_lt _ hcap

/-! ## 2. 抽象 size 模型

C 实现留一个空槽区分满/空：push 仅当 `size + 1 < cap` 时成功（`next != tail`）。 -/

/-- push 之后元素个数：成功则 +1，满则不变。 -/
def push (cap size : Nat) : Nat :=
  if size + 1 < cap then size + 1 else size

/-- pop 之后元素个数：非空则 -1，空则不变。 -/
def pop (_cap : Nat) (size : Nat) : Nat :=
  if size = 0 then size else size - 1

/-- 不变量：只要 `size ≤ cap`，push 之后仍然 `size ≤ cap`。 -/
theorem size_wf_push (cap size : Nat) (h : size ≤ cap) :
    push cap size ≤ cap := by
  unfold push
  split <;> omega

/-- push 不会让 size 变小（单调不减）。 -/
theorem size_push_mono (cap size : Nat) : size ≤ push cap size := by
  unfold push
  split <;> omega

/-- push 之后 size 要么不变，要么恰好 +1。 -/
theorem size_push_step (cap size : Nat) :
    push cap size = size ∨ push cap size = size + 1 := by
  unfold push
  split
  · exact Or.inr rfl
  · exact Or.inl rfl

/-- push 与 pop 互逆：push 成功后立刻 pop，size 回到原值。
    ——— 本定理是 prover 靶子（以 sorry 留空）。 -/
theorem pop_push_roundtrip (cap size : Nat) (h : size + 1 < cap) :
    pop cap (push cap size) = size := by
  -- PROOF_TARGET: pop_push_roundtrip
  sorry

/-! ## 3. 列表模型：FIFO 顺序与 push/pop 互逆 -/

/-- 按字节序列建模的环形缓冲：push 追加到尾部（满则丢弃）。 -/
def pushL (cap : Nat) (q : List UInt8) (b : UInt8) : List UInt8 :=
  if q.length + 1 < cap then q ++ [b] else q

/-- pop 从头部取出一个字节；空队列返回 none（对应 `head == tail` 判空）。 -/
def popL (_cap : Nat) (q : List UInt8) : Option (UInt8 × List UInt8) :=
  match q with
  | [] => none
  | x :: xs => some (x, xs)

/-- 长度不变量：`q.length ≤ cap` 在 push 之后保持。 -/
theorem pushL_length_le (cap : Nat) (q : List UInt8) (b : UInt8)
    (h : q.length ≤ cap) : (pushL cap q b).length ≤ cap := by
  unfold pushL
  split
  · have hlen : (q ++ [b]).length = q.length + 1 := by simp
    omega
  · exact h

/-- FIFO：在非空队列上 push 后立刻 pop，取出的仍是队首元素，
    队列变为 `q.tail ++ [新元素]`（顺序不被 push 打乱）。 -/
theorem popL_pushL_cons (cap : Nat) (x : UInt8) (xs : List UInt8) (b : UInt8)
    (h : xs.length + 2 < cap) :
    popL cap (pushL cap (x :: xs) b) = some (x, xs ++ [b]) := by
  have hc : xs.length + 1 + 1 < cap := by omega
  simp [pushL, popL, hc]

/-- `ringbuf_size` 的抽象：head/tail 推出的元素个数不超过 cap。 -/
def sizeOf (cap head tail : Nat) : Nat :=
  if head ≥ tail then head - tail else cap - tail + head

theorem sizeOf_le_cap (cap head tail : Nat)
    (hh : head ≤ cap) (ht : tail ≤ cap) : sizeOf cap head tail ≤ cap := by
  unfold sizeOf
  split <;> omega

end RingBuf
