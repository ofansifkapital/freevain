# SPDX-License-Identifier: GPL-3.0-or-later
"""Tests for freevain. Run with: make test-gpu"""
import base64
import importlib.machinery
import importlib.util
import os
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROGRAM = os.path.join(ROOT, "freevain")
loader = importlib.machinery.SourceFileLoader("freevain", PROGRAM)
fv = importlib.util.module_from_spec(importlib.util.spec_from_loader("freevain", loader))
loader.exec_module(fv)

CODE, KEY = bytes(range(32)), bytes(range(32, 64))
SSH = "ssh-ed25519 " + base64.b64encode(b"\0\0\0\x0bssh-ed25519\0\0\0\x20" + KEY).decode() + " test"


def run(*args):
    return subprocess.run([PROGRAM, "--contract", CODE.hex(), *args], capture_output=True, text=True, timeout=120)


class Host(unittest.TestCase):
    def test_reference_addresses(self):
        for number, want in ((0, "E36cxd5ERTqEnEPug7wianNeCQdFFMr8szufHz45G6i5"),
                             (1, "5VhwkpX3KAT8A9c6J5HoPC9TkaVpiaSUCrbWhDGtBa5K"),
                             (0x0123456789ABCDEF, "H17fMjqRxhWs7rq1dsZh46t2i23GhPs1zuUrNquccYVp")):
            self.assertEqual(fv.address(CODE, KEY, number)[1], want)

    def test_spellings(self):
        self.assertEqual(len(fv.spellings("mineral")), 32)
        self.assertEqual(fv.spellings("LIO"), ["Lio"])
        for bad in ("a0b", "a-b", "é", "", "1ab"):
            with self.assertRaises(SystemExit):
                fv.spellings(bad)

    def test_keys(self):
        self.assertEqual(fv.read_key(SSH), KEY)
        self.assertEqual(fv.read_key(KEY.hex()), KEY)
        for bad in ("-----BEGIN OPENSSH PRIVATE KEY-----", "abc", SSH[:40]):
            with self.assertRaises(SystemExit):
                fv.read_key(bad)


class Card(unittest.TestCase):
    def test_finds_every_match_and_no_other(self):
        """The first hits of the card are the same as a slow search on the host."""
        words = tuple(fv.spellings("Cat"))
        want = [n for n in range(400_000) if fv.address(CODE, KEY, n)[1].startswith(words)]
        self.assertGreater(len(want), 10)
        with tempfile.TemporaryDirectory() as d:
            r = run("Cat", "--key", SSH, "--count", str(len(want)), "--out", d)
            self.assertEqual(r.returncode, 0, r.stderr)
            got = [int(l.split(":")[1]) for l in r.stdout.splitlines() if l.startswith("number")]
            self.assertEqual(got, want)
            self.assertIn(f"--start {want[-1] + 1}", r.stdout)
            for n in want:
                with open(os.path.join(d, fv.address(CODE, KEY, n)[1] + ".params"), "rb") as f:
                    self.assertEqual(f.read(), KEY + n.to_bytes(8, "little"))
            r = run("Cat", "--key", SSH, "--start", str(want[0] + 1), "--out", d)
            self.assertIn(f"number     : {want[1]}\n", r.stdout)

    def test_high_numbers(self):
        with tempfile.TemporaryDirectory() as d:
            r = run("fros", "--key", SSH, "--start", str(5 << 32), "--exact", "--out", d)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("address    : fros", r.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
