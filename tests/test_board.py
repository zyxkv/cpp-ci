"""Offline board protocol tests. No network or cross compiler required."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1] / "ci/scripts"
sys.path.insert(0, str(SCRIPTS))
import board


class BoardTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.build = self.root / "build"
        self.build.mkdir()
        self.binary = self.build / "test_a"
        self.binary.write_bytes(b"\x7fELF\x02\x01" + bytes(12) + b"\xb7\0")
        self.target = "aarch64-linux-gnu"

    def test_rejects_empty_wrong_arch_and_escape(self):
        (self.build / "other").symlink_to(self.root / "outside")
        (self.root / "outside").write_bytes(self.binary.read_bytes())
        for names in ([], ["../outside"], ["other"], ["test_a", "test_a"]):
            with self.assertRaises(ValueError):
                board.manifest(self.build, self.target, names, [])
        with self.assertRaises(ValueError):
            board.manifest(self.build, "x86_64-linux-gnu", ["test_a"], [])

    @patch.object(subprocess, "run")
    def test_refuse_options_before_ssh(self, ssh):
        with self.assertRaises(ValueError):
            board.run(self.build, self.target, "-Fconfig", ["test_a"], [], 3)
        ssh.assert_not_called()

    @patch.object(subprocess, "run")
    def test_missing_case_and_failure(self, ssh):
        result = dict(machine="aarch64", libraries={}, cases=[])
        ssh.return_value.stdout = json.dumps(result)
        with self.assertRaises(ValueError):
            board.run(self.build, self.target, "ci-host", ["test_a"], [], 3)
        digest = hashlib.sha256(self.binary.read_bytes()).hexdigest()
        result["cases"].append(dict(name="test_a", sha256=digest, rc=124))
        ssh.return_value.stdout = json.dumps(result)
        with patch("builtins.print"):
            self.assertEqual(board.run(self.build, self.target, "ci-host", ["test_a"], [], 3), 1)
        self.assertIn("-oStrictHostKeyChecking=yes", ssh.call_args.args[0])

    def test_remote_checks_digest_timeout_and_exit(self):
        for payload, expected in ((b"#!/bin/sh\nexit 7\n", 7), (b"#!/bin/sh\nexec sleep 3\n", 124),
                                  (b"#!/bin/sh\nexit 0\n", 0), (b"bad", None)):
            digest = hashlib.sha256(payload).hexdigest() if expected is not None else "wrong"
            spec = dict(arch="aarch64", timeout=1, items=[
                dict(name="test_a", sha256=digest, size=len(payload), test=True)])
            program = ('import platform\nplatform.system=lambda:"Linux"\n'
                       'platform.machine=lambda:"aarch64"\n' +
                       (SCRIPTS / "board_remote.py").read_text())
            reply = subprocess.run([sys.executable, "-I", "-c", program], capture_output=True,
                                   input=(json.dumps(spec) + "\n").encode() + payload, timeout=6)
            if expected is None:
                self.assertNotEqual(reply.returncode, 0)
                self.assertIn(b"checksum mismatch", reply.stderr)
            else:
                self.assertEqual(reply.returncode, 0, reply.stderr)
                self.assertEqual(json.loads(reply.stdout)["cases"][0]["rc"], expected)


if __name__ == "__main__":
    unittest.main()
