"""Stage explicit Linux test binaries over a single verified SSH session."""
import hashlib
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

MACHINES = {"aarch64": 183, "x86_64": 62}


def manifest(build, target, tests, libs):
    root = Path(build).resolve(strict=True)
    arch = target.split("-")[0]
    items = {}
    if not tests:
        raise ValueError("BOARD_TESTS is empty")
    for path in tests + libs:
        relative = Path(path)
        name = relative.name
        if relative.is_absolute() or ".." in relative.parts or not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.+-]*", name):
            raise ValueError(f"invalid relative path: {path}")
        binary = (root / relative).resolve(strict=True)
        if root not in binary.parents or not binary.is_file() or name in items:
            raise ValueError(f"invalid or duplicate artifact: {path}")
        with binary.open("rb") as stream:
            header = stream.read(20)
            if (header[:6] != b"\x7fELF\x02\x01" or
                    int.from_bytes(header[18:20], "little") != MACHINES[arch]):
                raise ValueError(f"expected ELF64 {arch}: {path}")
            stream.seek(0)
            digest = hashlib.sha256()
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
        items[name] = dict(path=str(binary), size=binary.stat().st_size,
                           sha256=digest.hexdigest(), test=path in tests)
    return items


def run(build, target, host, tests, libs, timeout):
    if not re.fullmatch(r"(?:[\w.-]+@)?[A-Za-z0-9][A-Za-z0-9._-]*", host) or host.startswith("-"):
        raise ValueError("provide BOARD_HOST as a trusted SSH alias")
    if not 1 <= timeout <= 3600:
        raise ValueError("BOARD_TIMEOUT_S must be 1..3600")
    files = manifest(build, target, tests, libs)
    spec = dict(arch=target.split("-")[0], timeout=timeout,
                items=[dict(name=n, size=f["size"], sha256=f["sha256"], test=f["test"])
                       for n, f in files.items()])
    program = Path(__file__).with_name("board_remote.py").read_text(encoding="utf-8")
    cmd = ["ssh", "-T", "-oBatchMode=yes", "-oStrictHostKeyChecking=yes", "-oConnectTimeout=8",
           "-oClearAllForwardings=yes", "-oForwardAgent=no", "-oUpdateHostKeys=no",
           host, "python3 -I -c " + shlex.quote(program)]
    with tempfile.TemporaryFile() as stream:
        stream.write((json.dumps(spec) + "\n").encode())
        for item in files.values():
            with open(item["path"], "rb") as binary:
                shutil.copyfileobj(binary, stream)
        stream.seek(0)
        reply = subprocess.run(cmd, stdin=stream, stdout=subprocess.PIPE, check=True,
                               timeout=60 + timeout * len(tests))
    result = json.loads(reply.stdout)
    expected = [(n, f["sha256"]) for n, f in files.items() if f["test"]]
    actual = [(c["name"], c["sha256"]) for c in result["cases"]]
    libraries = {n: f["sha256"] for n, f in files.items() if not f["test"]}
    if result["machine"] != spec["arch"] or expected != actual or result["libraries"] != libraries:
        raise ValueError("incomplete or mismatched board results")
    print(json.dumps(result, ensure_ascii=False, indent=2), file=sys.stderr)
    for case in result["cases"]:
        status = "pass" if case["rc"] == 0 else "fail"
        print(f'{case["name"]}\t{status}\t{spec["arch"]} rc={case["rc"]} sha256={case["sha256"]}',
              file=sys.stdout)
    return int(any(c["rc"] for c in result["cases"]))


if __name__ == "__main__":
    build, target, host, tests, libs, timeout = sys.argv[1:]
    try:
        sys.exit(run(build, target, host, tests.split(), libs.split(), int(timeout)))
    except subprocess.CalledProcessError as exc:
        sys.exit(f"SSH or remote runner failed (exit {exc.returncode})")
    except subprocess.TimeoutExpired:
        sys.exit("SSH session timed out")
    except (OSError, ValueError, KeyError) as exc:
        sys.exit(f"Board validation failed: {exc}")
