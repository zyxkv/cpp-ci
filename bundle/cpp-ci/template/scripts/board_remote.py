"""Executed via python3 -I on the target, using only the standard library."""

def remote():
    import hashlib
    import json
    import os
    import platform
    import subprocess
    import sys
    import tempfile

    src = sys.stdin.buffer
    spec = json.loads(src.readline())
    if platform.system() != "Linux" or platform.machine() != spec["arch"]:
        raise SystemExit(f"wrong target: {platform.system()} {platform.machine()}")
    result = dict(machine=platform.machine(), libraries={}, cases=[])
    with tempfile.TemporaryDirectory(prefix="cppci-") as work:
        for item in spec["items"]:
            path = os.path.join(work, item["name"])
            digest = hashlib.sha256()
            left = item["size"]
            with open(path, "xb") as out:
                while left:
                    chunk = src.read(min(left, 1024 * 1024))
                    if not chunk:
                        raise SystemExit("incomplete transfer")
                    out.write(chunk)
                    digest.update(chunk)
                    left -= len(chunk)
            if digest.hexdigest() != item["sha256"]:
                raise SystemExit("checksum mismatch")
            if not item["test"]:
                result["libraries"][item["name"]] = digest.hexdigest()
            os.chmod(path, 0o700 if item["test"] else 0o600)
        for item in spec["items"]:
            if not item["test"]:
                continue
            try:
                proc = subprocess.run(["./" + item["name"]], cwd=work,
                                      env=dict(os.environ, LD_LIBRARY_PATH=work),
                                      stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                      stderr=subprocess.STDOUT, timeout=spec["timeout"])
                rc, output = proc.returncode, proc.stdout
            except subprocess.TimeoutExpired as exc:
                rc, output = 124, (exc.output or b"") + b"\ntest timeout"
            except OSError as exc:
                rc, output = 126, str(exc).encode()
            result["cases"].append(dict(name=item["name"], rc=rc, sha256=item["sha256"],
                                        output=output[-16384:].decode(errors="replace")))
    print(json.dumps(result))


if __name__ == "__main__":
    remote()
