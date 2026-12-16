#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""scripts/deepseek_lean.py — Lean 4 证明自动化（DeepSeek 生成候选 + Lean 内核校验）

三个模式：
  check  : lake build + 扫描源码 sorry/admit；有 sorry 则失败（CI 门禁）
  prove  : 对每个 sorry 迭代调用 DeepSeek（chat/completions），把 Lean 编译错误
           反馈给模型，写回候选证明后重新 lake build；只有 build 成功且目标不再
           含 sorry 才接受。最多 DEEPSEEK_MAX_ATTEMPTS 次。
  mock   : 离线模式，从 proofs/lean/mock_proofs.json 取证明片段填入并验证；
           本机无 key 演示与 CI 无 key 场景使用（片段同样要过 lake build）。

安全规则：
  * 绝不把未通过 lake build 的结果当成功；只有 build rc==0 且无 sorry 才接受；
  * 写回前备份原文件；
  * 拒绝包含 sorry/admit/axiom/native_decide/unsafe/implemented_by 的候选片段；
  * 每次尝试都写 reports/logs/lean_prove.log；结果写 reports/lean_proof.json。

退出码：0=pass 或 skip（skip 的细节看 lean_proof.json 的 status），1=fail。
STRICT=1 时 skip 也返回 1（缺 key / 缺工具 / 无 mock 文件）。

用法：
  python3 scripts/deepseek_lean.py check
  python3 scripts/deepseek_lean.py mock   [--restore]
  python3 scripts/deepseek_lean.py prove  [--restore] [--max-attempts 5]
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import textwrap
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent          # standard/
CONF_FILE = ROOT / "ci.conf"
REPORTS = ROOT / "reports"
LOGS = REPORTS / "logs"
PROOF_LOG = LOGS / "lean_prove.log"
RESULT_JSON = REPORTS / "lean_proof.json"

FENCE = "```"
FORBIDDEN = re.compile(r"\b(sorry|admit|axiom|native_decide|unsafe|implemented_by)\b")
SORRY_RE = re.compile(r"\b(sorry|admit)\b")
DECL_RE = re.compile(r"\b(theorem|lemma|example)\s+([A-Za-z_][A-Za-z0-9_'.]*)")
TAG_RE = re.compile(r"PROOF_TARGET\s*[:=]\s*([A-Za-z_][A-Za-z0-9_'.]*)")

SYSTEM_PROMPT = (
    "你是一个 Lean 4 定理证明器。当前项目只依赖 Lean 4 标准库（core），没有 Mathlib。\n"
    "任务：把目标定理中的 sorry 替换成一个完整、能被 Lean 内核检查通过的证明。\n"
    "硬性要求：\n"
    "1. 只输出用于替换 sorry 的证明片段（tactic 模式；不要重复 theorem 语句，不要输出代码围栏，不要解释）。\n"
    "2. 禁止 sorry / admit / axiom / native_decide / unsafe / implemented_by；禁止引入任何新公理或新假设。\n"
    "3. 不要修改定理陈述、不要改动上下文里的其它定义。\n"
    "4. 如果确实无法证明，只输出一行 NO_PROOF。\n"
)

# ---------------------------------------------------------------------------
# 配置 / 工具
# ---------------------------------------------------------------------------


def load_conf() -> dict:
    """解析 ci.conf（key=value），环境变量同名优先。"""
    conf = {}
    if CONF_FILE.is_file():
        for raw in CONF_FILE.read_text(encoding="utf-8", errors="replace").splitlines():
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, val = line.split("=", 1)
            key, val = key.strip(), val.strip()
            if len(val) >= 2 and val[0] == val[-1] and val[0] in "\"'":
                val = val[1:-1]
            conf[key] = val
    return conf


class Cfg:
    def __init__(self):
        conf = load_conf()

        def get(key, default=""):
            return os.environ.get(key, conf.get(key, default))

        self.proof_dir = Path(get("PROOF_DIR", "proofs/lean"))
        if not self.proof_dir.is_absolute():
            self.proof_dir = ROOT / self.proof_dir
        self.model = get("DEEPSEEK_MODEL", "deepseek-chat")
        self.base_url = get("DEEPSEEK_BASE_URL", "https://api.deepseek.com").rstrip("/")
        try:
            self.max_attempts = int(get("DEEPSEEK_MAX_ATTEMPTS", "5") or "5")
        except ValueError:
            self.max_attempts = 5
        try:
            self.timeout = float(get("LEAN_TIMEOUT_S", "300") or "300")
        except ValueError:
            self.timeout = 300.0
        self.strict = get("STRICT", "0").strip() == "1"
        self.key = os.environ.get("DEEPSEEK_API_KEY", "").strip()


def say(msg: str) -> None:
    print("[deepseek_lean] %s" % msg, flush=True)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def rel(path: Path) -> str:
    try:
        return str(path.resolve().relative_to(ROOT))
    except ValueError:
        return str(path)


def now_iso():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


# ---------------------------------------------------------------------------
# Lean 源码扫描（去掉注释再找 sorry，避免注释里的示例文字误报）
# ---------------------------------------------------------------------------


def mask_comments(text: str) -> str:
    """把 Lean 注释替换成空格（保持偏移与行号）；字符串字面量原样保留。"""
    out = []
    i, n, depth = 0, len(text), 0
    while i < n:
        if depth == 0:
            if text.startswith("/-", i):
                depth = 1
                out.append("  ")
                i += 2
                continue
            if text.startswith("--", i):
                j = text.find("\n", i)
                if j < 0:
                    j = n
                out.append(" " * (j - i))
                i = j
                continue
            if text[i] == '"':
                out.append(text[i])
                i += 1
                while i < n:
                    if text[i] == "\\" and i + 1 < n:
                        out.append(text[i : i + 2])
                        i += 2
                        continue
                    out.append(text[i])
                    ch = text[i]
                    i += 1
                    if ch == '"':
                        break
                continue
            out.append(text[i])
            i += 1
        else:
            if text.startswith("/-", i):
                depth += 1
                out.append("  ")
                i += 2
                continue
            if text.startswith("-/", i):
                depth -= 1
                out.append("  ")
                i += 2
                continue
            out.append("\n" if text[i] == "\n" else " ")
            i += 1
    return "".join(out)


def count_sorries(text: str):
    masked = mask_comments(text)
    return [(m.start(), m.group(0)) for m in SORRY_RE.finditer(masked)]


def offset_to_line_col(text: str, off: int):
    line = text.count("\n", 0, off) + 1
    col = off - (text.rfind("\n", 0, off) + 1)
    return line, col


class Target:
    __slots__ = ("file", "line", "col", "kind", "ident")

    def __init__(self, file, line, col, kind, ident):
        self.file = file        # Path
        self.line = line        # 1-based
        self.col = col          # 0-based
        self.kind = kind        # "sorry" | "admit"
        self.ident = ident

    def key(self):
        return "%s:%d:%d" % (rel(self.file), self.line, self.col)

    def as_dict(self):
        return {"id": self.ident, "file": rel(self.file), "line": self.line}


def lean_files(project: Path):
    files = []
    for p in sorted(project.rglob("*.lean")):
        parts = set(p.relative_to(project).parts)
        if ".lake" in parts or "lake-packages" in parts:
            continue
        files.append(p)
    return files


def find_targets(project: Path):
    targets = []
    for f in lean_files(project):
        try:
            text = f.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        masked = mask_comments(text)
        decls = [(m.start(), m.group(2)) for m in DECL_RE.finditer(masked)]
        lines = text.split("\n")
        for m in SORRY_RE.finditer(masked):
            pos = m.start()
            line, col = offset_to_line_col(text, pos)
            ident = None
            # 1) 优先使用 -- PROOF_TARGET: id 标注（在 sorry 上方 6 行内）
            for back in range(1, 7):
                li = line - 1 - back
                if li < 0:
                    break
                mm = TAG_RE.search(lines[li])
                if mm:
                    ident = mm.group(1)
                    break
            # 2) 否则用最近的 theorem/lemma 名字
            if not ident:
                prev = [name for (p, name) in decls if p < pos]
                ident = prev[-1] if prev else "anonymous_%s_%d" % (f.stem, line)
            targets.append(Target(f, line, col, m.group(0), ident))
    targets.sort(key=lambda t: (str(t.file), t.line, t.col))
    return targets


def apply_snippet(file_text: str, target: Target, snippet_lines):
    """把 target 位置的 sorry 替换成 snippet（后续片段行按该行缩进对齐）。"""
    lines = file_text.split("\n")
    li = target.line - 1
    if li < 0 or li >= len(lines):
        raise ValueError("target line out of range")
    old = lines[li]
    idx = old.find(target.kind, target.col)
    if idx < 0:
        idx = old.find(target.kind)
    if idx < 0:
        raise ValueError("sorry token not found at reported position")
    indent = old[: len(old) - len(old.lstrip())]
    rest = old[idx + len(target.kind) :]
    new_block = [old[:idx] + snippet_lines[0] + rest]
    for extra in snippet_lines[1:]:
        new_block.append(indent + extra)
    lines[li : li + 1] = new_block
    return "\n".join(lines)


def normalize_snippet(raw: str):
    """清洗模型输出：去代码围栏、去前导 by、统一缩进。"""
    s = (raw or "").strip()
    if not s:
        return []
    s = re.sub(r"^" + FENCE + r"[A-Za-z0-9_+.-]*\s*", "", s)
    s = re.sub(r"\s*" + FENCE + r"\s*$", "", s)
    s = s.strip()
    if s.startswith(":= by"):
        s = s[len(":= by") :]
    elif re.match(r"^by\b", s):
        s = re.sub(r"^by\b", "", s, count=1)
    s = textwrap.dedent(s).strip("\n")
    lines = [ln.rstrip() for ln in s.split("\n")]
    while lines and not lines[0].strip():
        lines.pop(0)
    while lines and not lines[-1].strip():
        lines.pop()
    return lines


# ---------------------------------------------------------------------------
# Lean 构建 / 版本
# ---------------------------------------------------------------------------


def which_tool(name: str):
    return shutil.which(name)


def lean_version(project: Path):
    try:
        p = subprocess.run(["lean", "--version"], cwd=str(project), capture_output=True, text=True, timeout=60)
        if p.returncode == 0 and p.stdout.strip():
            return p.stdout.strip().splitlines()[0]
    except (OSError, subprocess.SubprocessError):
        pass
    return ""


def lake_version(project: Path):
    try:
        p = subprocess.run(["lake", "--version"], cwd=str(project), capture_output=True, text=True, timeout=60)
        if p.returncode == 0 and p.stdout.strip():
            return p.stdout.strip().splitlines()[0]
    except (OSError, subprocess.SubprocessError):
        pass
    return ""


def lake_build(project: Path, timeout: float):
    """返回 (rc, output, seconds)。超时 rc=124，缺 lake rc=127。"""
    t0 = time.time()
    try:
        p = subprocess.run(
            ["lake", "build"],
            cwd=str(project),
            capture_output=True,
            text=True,
            timeout=timeout,
        )
        out = (p.stdout or "") + (p.stderr or "")
        return p.returncode, out, time.time() - t0
    except subprocess.TimeoutExpired as exc:
        partial = ""
        for attr in ("stdout", "stderr"):
            val = getattr(exc, attr, None)
            if isinstance(val, bytes):
                partial += val.decode("utf-8", "replace")
            elif isinstance(val, str):
                partial += val
        return 124, partial + "\n[timeout after %ss]" % timeout, time.time() - t0
    except FileNotFoundError:
        return 127, "lake: command not found (需要 elan/lake)", time.time() - t0


class AttemptLog:
    def __init__(self, mode: str):
        LOGS.mkdir(parents=True, exist_ok=True)
        self.mode = mode
        self.fh = open(PROOF_LOG, "a", encoding="utf-8")
        self.write("=" * 78)
        self.write("run mode=%s at %s (cwd=%s)" % (mode, now_iso(), os.getcwd()))

    def write(self, msg: str):
        self.fh.write(msg + "\n")
        self.fh.flush()

    def close(self):
        try:
            self.fh.close()
        except Exception:
            pass


# ---------------------------------------------------------------------------
# DeepSeek 调用
# ---------------------------------------------------------------------------


class ApiError(Exception):
    pass


def call_deepseek(cfg: Cfg, messages, timeout=180.0) -> str:
    url = cfg.base_url + "/chat/completions"
    payload = json.dumps(
        {
            "model": cfg.model,
            "messages": messages,
            "temperature": 0.2,
            "max_tokens": 2048,
            "stream": False,
        }
    ).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=payload,
        headers={"Content-Type": "application/json", "Authorization": "Bearer " + cfg.key},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            body = resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as exc:
        detail = ""
        try:
            detail = exc.read().decode("utf-8", "replace")[:800]
        except Exception:
            pass
        raise ApiError("HTTP %s %s: %s" % (exc.code, exc.reason, detail))
    except urllib.error.URLError as exc:
        raise ApiError("网络错误: %s" % exc.reason)
    try:
        data = json.loads(body)
        return data["choices"][0]["message"]["content"]
    except (ValueError, KeyError, IndexError) as exc:
        raise ApiError("响应解析失败(%s): %s" % (exc, body[:400]))


# ---------------------------------------------------------------------------
# 提示词
# ---------------------------------------------------------------------------


def statement_of(text: str, target: Target, max_lines: int = 40) -> str:
    lines = text.split("\n")
    start = target.line - 1
    for i in range(target.line - 1, -1, -1):
        if DECL_RE.search(mask_comments(lines[i])):
            start = i
            break
    block = lines[start : target.line]
    if block:
        block[-1] = block[-1].replace(target.kind, "sorry")
    if len(block) > max_lines:
        block = block[-max_lines:]
    return "\n".join(block)


def marked_file(text: str, target: Target) -> str:
    lines = text.split("\n")
    li = target.line - 1
    if 0 <= li < len(lines):
        lines[li] = lines[li].replace(target.kind, "<<<SORRY>>>", 1)
    return "\n".join(lines)


def build_prompt(cfg: Cfg, text: str, target: Target, goal: str, last_error: str, lean_ver: str) -> list:
    user = [
        "环境：Lean 4（core，无 Mathlib）版本：%s" % (lean_ver or "unknown"),
        "项目目录：%s" % rel(cfg.proof_dir),
        "目标文件：%s" % rel(target.file),
        "目标定理 id：%s" % target.ident,
        "",
        "目标定理陈述（sorry 保留为占位）：",
        FENCE + "lean",
        statement_of(text, target),
        FENCE,
        "",
    ]
    if goal:
        user += ["当前目标状态（trace_state 输出）：", FENCE + "lean", goal, FENCE, ""]
    user += [
        "文件当前内容（<<<SORRY>>> 是需要你补全的位置）：",
        FENCE + "lean",
        marked_file(text, target),
        FENCE,
        "",
    ]
    if last_error:
        user += [
            "上一次尝试的 Lean 编译输出（请据此修正；可能包含 unsolved goals）：",
            FENCE,
            last_error[-4000:],
            FENCE,
            "",
        ]
    user += ["请只输出替换 <<<SORRY>>> 的证明片段（tactic 序列）。无法证明则输出 NO_PROOF。"]
    return [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": "\n".join(user)},
    ]


def probe_goal(project: Path, timeout: float, path: Path, original: str, target: Target, log: AttemptLog):
    """用 trace_state 探一次目标状态（best-effort，失败不影响主流程）。"""
    try:
        cand = apply_snippet(original, target, ["trace_state", "sorry"])
    except ValueError:
        return ""
    try:
        path.write_text(cand, encoding="utf-8")
        rc, out, _ = lake_build(project, timeout)
    except (OSError, subprocess.SubprocessError):
        rc, out = 1, ""
    finally:
        path.write_text(original, encoding="utf-8")
    keep = []
    for line in out.splitlines():
        low = line.lower()
        if "⊢" in line or "unsolved goals" in low or "error" in low or "trace" in low:
            keep.append(line.strip())
    log.write("[goal-probe] ident=%s rc=%s\n%s" % (target.ident, rc, "\n".join(keep[:40])))
    if rc == 0 and not any("⊢" in k for k in keep):
        return ""
    return "\n".join(keep[:40])


# ---------------------------------------------------------------------------
# 文件备份 / 归档
# ---------------------------------------------------------------------------


def backup_file(path: Path, stamp: str) -> Path:
    dest_dir = LOGS / ("lean_backup_%s" % stamp)
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest = dest_dir / path.name
    shutil.copy2(str(path), str(dest))
    return dest


def archive_filled(path: Path, stamp: str) -> Path:
    dest_dir = LOGS / ("lean_filled_%s" % stamp)
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest = dest_dir / path.name
    shutil.copy2(str(path), str(dest))
    return dest


def file_sha(path: Path) -> str:
    try:
        return sha256_bytes(path.read_bytes())
    except OSError:
        return ""


# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------


class Run:
    def __init__(self, mode: str, cfg: Cfg):
        self.mode = mode
        self.cfg = cfg
        self.stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
        self.started = time.time()
        self.log = AttemptLog(mode)
        self.status = "fail"
        self.note = ""
        self.attempts = []
        self.targets = []
        self.final_files = []
        self.originals = {}
        self.restore = False
        self.lean_ver = ""
        self.lake_ver = ""

    # -- 公共 --
    def guard_tools(self):
        if not which_tool("lake") or not which_tool("lean"):
            self.status = "skip"
            self.note = "lean/lake 不在 PATH（需要 elan + toolchain）"
            say("SKIP: " + self.note)
            return False
        self.lean_ver = lean_version(self.cfg.proof_dir)
        self.lake_ver = lake_version(self.cfg.proof_dir)
        if not self.lean_ver:
            self.status = "skip"
            self.note = "lean --version 失败（elan 尚未安装 toolchain？试 elan toolchain install stable && elan default stable）"
            say("SKIP: " + self.note)
            return False
        return True

    def snapshot_original(self, path: Path):
        key = str(path)
        if key not in self.originals:
            self.originals[key] = path.read_text(encoding="utf-8")
            self.log.write("[backup] %s -> %s" % (rel(path), backup_file(path, self.stamp)))

    def record_attempt(self, target, attempt_no, source, snippet, rc, out, accepted, extra=""):
        entry = {
            "target": target.ident,
            "attempt": attempt_no,
            "source": source,
            "accepted": accepted,
            "build_rc": rc,
            "build_output_excerpt": (out or "")[-1200:],
            "snippet": "\n".join(snippet) if snippet else "",
            "ts": now_iso(),
        }
        if extra:
            entry["note"] = extra
        self.attempts.append(entry)
        return entry

    def verify_build(self):
        rc, out, secs = lake_build(self.cfg.proof_dir, self.cfg.timeout)
        self.log.write("[lake build] rc=%s %.2fs\n%s" % (rc, secs, out[-3000:]))
        return rc, out, secs

    # -- check --
    def do_check(self):
        if not self.guard_tools():
            return
        rc, out, secs = self.verify_build()
        if rc != 0:
            self.status = "fail"
            self.note = "lake build 失败（rc=%s）" % rc
            say("FAIL: " + self.note)
            for line in out.strip().splitlines()[:12]:
                say("  " + line)
        else:
            targets = find_targets(self.cfg.proof_dir)
            if targets:
                self.status = "fail"
                self.note = "lake build OK 但发现 %d 处未证明目标（sorry/admit）：%s" % (
                    len(targets),
                    ", ".join("%s(%s:%d)" % (t.ident, rel(t.file), t.line) for t in targets),
                )
                say("FAIL: " + self.note)
            else:
                self.status = "pass"
                self.note = "lake build OK，无 sorry/admit"
                say("PASS: " + self.note)
            self.targets = [dict(t.as_dict(), accepted=False, attempts=0, source="scan") for t in targets]
        for f in lean_files(self.cfg.proof_dir):
            self.final_files.append(
                {
                    "path": rel(f),
                    "sha256": file_sha(f),
                    "original_sha256": sha256_bytes(self.originals[str(f)].encode("utf-8"))
                    if str(f) in self.originals
                    else None,
                }
            )

    # -- mock / prove 共用：验证单个候选 --
    def try_candidate(self, target, snippet, source, attempt_no, base_text):
        if not snippet:
            return False, base_text, "空候选"
        bad = sorted(set(FORBIDDEN.findall("\n".join(snippet))))
        if bad:
            return False, base_text, "候选含禁用词: %s" % ",".join(bad)
        if re.search(r"\b(theorem|lemma|example)\b", "\n".join(snippet)):
            return False, base_text, "候选包含定理声明（只允许 tactic 片段）"
        try:
            cand = apply_snippet(base_text, target, snippet)
        except ValueError as exc:
            return False, base_text, "插入失败: %s" % exc
        path = target.file
        path.write_text(cand, encoding="utf-8")
        rc, out, secs = self.verify_build()
        remaining = len(count_sorries(cand))
        total_before = len(count_sorries(base_text))
        accepted = rc == 0 and remaining == total_before - 1
        extra = ""
        if rc == 0 and not accepted:
            extra = "build 成功但 sorry 计数异常（%d -> %d）" % (total_before, remaining)
        self.record_attempt(target, attempt_no, source, snippet, rc, out, accepted, extra)
        self.log.write(
            "[attempt] mode=%s ident=%s n=%d source=%s build_rc=%s accepted=%s %.2fs\n%s\n"
            % (self.mode, target.ident, attempt_no, source, rc, accepted, secs,
               "\n".join("    " + l for l in snippet))
        )
        if accepted:
            self.log.write("[attempt] accepted proof:\n%s\n" % "\n".join("    " + l for l in snippet))
            return True, cand, ""
        return False, base_text, (extra + "\n" + out).strip()

    def finish_files(self):
        for f in lean_files(self.cfg.proof_dir):
            self.final_files.append(
                {
                    "path": rel(f),
                    "sha256": file_sha(f),
                    "original_sha256": sha256_bytes(self.originals[str(f)].encode("utf-8"))
                    if str(f) in self.originals
                    else None,
                }
            )

    # -- mock --
    def do_mock(self, mock_file: Path, restore: bool):
        if not self.guard_tools():
            return
        if not mock_file.is_file():
            self.status = "skip"
            self.note = "mock 文件不存在: %s" % rel(mock_file)
            say("SKIP: " + self.note)
            return
        try:
            data = json.loads(mock_file.read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            self.status = "fail"
            self.note = "mock 文件解析失败: %s" % exc
            say("FAIL: " + self.note)
            return
        table = data.get("targets", data) if isinstance(data, dict) else {}
        if not isinstance(table, dict):
            self.status = "fail"
            self.note = "mock 文件格式错误（需要 {targets: {id: {proof: ...}}}）"
            say("FAIL: " + self.note)
            return

        rc, out, _ = self.verify_build()
        if rc != 0:
            self.status = "fail"
            self.note = "lake build 基线失败，无法在该工程上继续"
            say("FAIL: " + self.note)
            for line in out.strip().splitlines()[:12]:
                say("  " + line)
            return

        done, failed = set(), set()
        while True:
            targets = [t for t in find_targets(self.cfg.proof_dir)
                       if t.key() not in done and t.ident not in failed]
            if not targets:
                break
            target = targets[0]
            entry = table.get(target.ident)
            if entry is None:
                entry = table.get(rel(target.file) + ":" + target.ident)
            if entry is None:
                failed.add(target.ident)
                self.log.write("[mock] 无 mock 证明: %s (%s:%d)" % (target.ident, rel(target.file), target.line))
                say("FAIL: mock_proofs.json 缺少目标 %s" % target.ident)
                self.targets.append(dict(target.as_dict(), accepted=False, attempts=0,
                                         source="mock", note="mock 中无此目标"))
                continue
            proof = entry.get("proof", entry) if isinstance(entry, dict) else entry
            if isinstance(proof, list):
                snippet = [str(x) for x in proof]
            else:
                snippet = normalize_snippet(str(proof))
            self.snapshot_original(target.file)
            base = target.file.read_text(encoding="utf-8")
            ok, newtext, err = self.try_candidate(target, snippet, "mock", 1, base)
            if ok:
                done.add(target.key())
                self.targets.append(dict(target.as_dict(), accepted=True, attempts=1, source="mock"))
                say("PASS: %s 已由 mock 证明填充并通过 lake build" % target.ident)
            else:
                target.file.write_text(base, encoding="utf-8")
                failed.add(target.ident)
                self.targets.append(dict(target.as_dict(), accepted=False, attempts=1,
                                         source="mock", note=err[-400:]))
                say("FAIL: %s mock 证明未通过内核检查" % target.ident)

        if failed:
            self.status = "fail"
            self.note = "mock 未覆盖或未通过的目标: %s" % ", ".join(sorted(failed))
            say("FAIL: " + self.note)
        else:
            self.status = "pass"
            if not self.targets:
                self.note = "没有 sorry 目标（已全部证明），lake build 通过"
            else:
                self.note = "mock 填充 %d 个目标并通过 lake build + 无 sorry" % len(self.targets)
            say("PASS: " + self.note)
        self.finish_files()
        self.maybe_restore(restore)

    # -- prove --
    def do_prove(self, restore: bool, goal_probe: bool):
        if not self.cfg.key:
            self.status = "skip"
            self.note = "未设置 DEEPSEEK_API_KEY，跳过真实证明（可用 mock 模式离线验证整条链路）"
            say("SKIP: " + self.note)
            if self.cfg.strict:
                self.status = "fail"
                self.note += "；STRICT=1 视为失败"
                say("FAIL: STRICT=1 要求真实 key")
            return
        if not self.guard_tools():
            return
        rc, out, _ = self.verify_build()
        if rc != 0:
            self.status = "fail"
            self.note = "lake build 基线失败；先修复工程再让模型补证明"
            say("FAIL: " + self.note)
            for line in out.strip().splitlines()[:12]:
                say("  " + line)
            return

        done, failed = set(), set()
        while True:
            targets = [t for t in find_targets(self.cfg.proof_dir)
                       if t.key() not in done and t.ident not in failed]
            if not targets:
                break
            target = targets[0]
            self.snapshot_original(target.file)
            base = target.file.read_text(encoding="utf-8")
            goal = probe_goal(self.cfg.proof_dir, self.cfg.timeout, target.file, base, target, self.log) if goal_probe else ""
            last_err = ""
            accepted = False
            attempt = 0
            for attempt in range(1, self.cfg.max_attempts + 1):
                messages = build_prompt(self.cfg, base, target, goal, last_err, self.lean_ver)
                try:
                    content = call_deepseek(self.cfg, messages)
                except ApiError as exc:
                    self.log.write("[api-error] ident=%s n=%d %s" % (target.ident, attempt, exc))
                    say("  attempt %d/%d: API 错误: %s" % (attempt, self.cfg.max_attempts, exc))
                    last_err = "上一条 API 调用失败: %s" % exc
                    self.record_attempt(target, attempt, "deepseek", [], 127, last_err, False)
                    continue
                snippet = normalize_snippet(content)
                if not snippet or "NO_PROOF" in content:
                    self.log.write("[no-proof] ident=%s n=%d raw=%r" % (target.ident, attempt, content[:500]))
                    say("  attempt %d/%d: 模型返回 NO_PROOF" % (attempt, self.cfg.max_attempts))
                    last_err = "模型返回 NO_PROOF，请换一种策略"
                    self.record_attempt(target, attempt, "deepseek", [], 1, last_err, False)
                    continue
                ok, newtext, err = self.try_candidate(target, snippet, "deepseek", attempt, base)
                if ok:
                    base = newtext
                    accepted = True
                    say("  attempt %d/%d: 通过内核检查，接受证明" % (attempt, self.cfg.max_attempts))
                    break
                first_line = (err or "").splitlines()[0][:140] if err else "?"
                say("  attempt %d/%d: 未通过（%s）" % (attempt, self.cfg.max_attempts, first_line))
                last_err = err
            if accepted:
                done.add(target.key())
                self.targets.append(dict(target.as_dict(), accepted=True, attempts=attempt, source="deepseek"))
            else:
                failed.add(target.ident)
                target.file.write_text(base, encoding="utf-8")
                self.targets.append(dict(target.as_dict(), accepted=False,
                                         attempts=self.cfg.max_attempts, source="deepseek",
                                         note="%d 次尝试均未通过内核检查" % self.cfg.max_attempts))
                say("FAIL: %s 在 %d 次尝试后仍未证明" % (target.ident, self.cfg.max_attempts))
        if failed:
            self.status = "fail"
            self.note = "未证明目标: %s" % ", ".join(sorted(failed))
            say("FAIL: " + self.note)
        else:
            self.status = "pass"
            self.note = ("prove 完成：全部 sorry 已由 DeepSeek 补全并通过 lake build"
                         if self.targets else "没有 sorry 目标")
            say("PASS: " + self.note)
        self.finish_files()
        self.maybe_restore(restore)

    # -- 恢复原始文件（靶子保留，便于重复演示） --
    def maybe_restore(self, restore: bool):
        if restore:
            for path_str, original in self.originals.items():
                p = Path(path_str)
                archive_filled(p, self.stamp)
                p.write_text(original, encoding="utf-8")
                self.log.write("[restore] %s（已验证的填充版本归档到 reports/logs/lean_filled_%s/）"
                               % (rel(p), self.stamp))
            self.restore = True
            if self.originals:
                say("RESTORE: 已把 %d 个文件恢复为原始（含 sorry 靶子）；填充版本归档在 "
                    "reports/logs/lean_filled_%s/" % (len(self.originals), self.stamp))

    # -- 输出 json --
    def write_json(self, extra=None):
        dur = round(time.time() - self.started, 2)
        payload = {
            "lane": "proof",
            "mode": self.mode,
            "status": self.status,
            "notes": self.note,
            "project": rel(self.cfg.proof_dir),
            "model": self.cfg.model,
            "base_url": self.cfg.base_url,
            "max_attempts": self.cfg.max_attempts,
            "lean_version": self.lean_ver,
            "lake_version": self.lake_ver,
            "duration_s": dur,
            "strict": self.cfg.strict,
            "restored_original": self.restore,
            "targets": self.targets,
            "attempts": self.attempts,
            "final_files": self.final_files,
            "log": rel(PROOF_LOG),
            "generated_at": now_iso(),
        }
        if extra:
            payload.update(extra)
        REPORTS.mkdir(parents=True, exist_ok=True)
        RESULT_JSON.write_text(json.dumps(payload, ensure_ascii=False, indent=1), encoding="utf-8")
        self.log.write("[result] status=%s mode=%s %.2fs note=%s" % (self.status, self.mode, dur, self.note))
        say("写入 %s（status=%s，%.2fs）" % (rel(RESULT_JSON), self.status, dur))

    def rc(self):
        if self.status == "pass":
            return 0
        if self.status == "skip":
            return 1 if self.cfg.strict else 0
        return 1


def main(argv=None):
    ap = argparse.ArgumentParser(description="Lean 4 证明自动化（DeepSeek + 内核校验）")
    ap.add_argument("mode", choices=["check", "prove", "mock"], help="运行模式")
    ap.add_argument("--dir", default=None, help="Lean 工程目录（默认取 ci.conf 的 PROOF_DIR）")
    ap.add_argument("--mock-file", default=None, help="mock 证明文件（默认 <dir>/mock_proofs.json）")
    ap.add_argument("--max-attempts", type=int, default=None, help="覆盖 DEEPSEEK_MAX_ATTEMPTS")
    ap.add_argument("--restore", action="store_true",
                    help="验证后把源文件恢复为原始（保留靶子，便于重复演示）")
    ap.add_argument("--no-goal-probe", action="store_true", help="prove 时不用 trace_state 探测目标状态")
    args = ap.parse_args(argv)

    cfg = Cfg()
    if args.dir:
        cfg.proof_dir = Path(args.dir)
        if not cfg.proof_dir.is_absolute():
            cfg.proof_dir = ROOT / cfg.proof_dir
    if args.max_attempts:
        cfg.max_attempts = args.max_attempts
    mock_file = Path(args.mock_file) if args.mock_file else cfg.proof_dir / "mock_proofs.json"

    if not cfg.proof_dir.is_dir():
        say("FAIL: Lean 工程目录不存在: %s" % cfg.proof_dir)
        return 1

    run = Run(args.mode, cfg)
    try:
        if args.mode == "check":
            run.do_check()
        elif args.mode == "mock":
            run.do_mock(mock_file, args.restore)
        else:
            run.do_prove(args.restore, not args.no_goal_probe)
    except Exception as exc:  # noqa: BLE001 - 任何内部错误都要落盘并失败
        run.status = "fail"
        run.note = "内部错误: %r" % (exc,)
        say("FAIL: " + run.note)
    finally:
        try:
            run.write_json()
        finally:
            run.log.close()
    return run.rc()


if __name__ == "__main__":
    sys.exit(main())
