# SPDX-License-Identifier: GPL-3.0-or-later
"""Run with: make test (needs the card)"""
import base64
import os
import runpy
import subprocess
import tempfile
import types
import unittest

import base58
from blake3 import blake3

PROGRAM = os.path.join(os.path.dirname(os.path.abspath(__file__)), "freevain")
fv = types.SimpleNamespace(**runpy.run_path(PROGRAM))
CODE, KEY = bytes(range(32)), bytes(range(32, 64))
LINE = "ssh-ed25519 " + base64.b64encode(fv.SSH + KEY).decode() + " test"


def address(number):
    return base58.b58encode(blake3(CODE + KEY + number.to_bytes(8, "little")).digest()).decode()


class Test(unittest.TestCase):
    def search(self, *args):
        """Returns {number: address}, and checks the files."""
        with tempfile.TemporaryDirectory() as d:
            r = subprocess.run([PROGRAM, "--contract", CODE.hex(), "--key", LINE, *args],
                               cwd=d, capture_output=True, text=True, timeout=60)
            self.assertEqual(r.returncode, 0, r.stderr)
            found = {int(l.split()[2]): l.split()[0] for l in r.stdout.splitlines() if "  number " in l}
            for number, name in found.items():
                with open(os.path.join(d, name + ".params"), "rb") as f:
                    self.assertEqual(f.read(), KEY + number.to_bytes(8, "little"))
            return found

    def test_card_finds_every_match_and_no_other(self):
        words = fv.spellings("Cat")
        want = {n: address(n) for n in range(400_000) if address(n).startswith(words)}
        self.assertGreater(len(want), 10)
        self.assertEqual(self.search("Cat", "--count", str(len(want))), want)
        first, second = list(want)[:2]
        self.assertEqual(list(self.search("Cat", "--start", str(first + 1))), [second])

    def test_numbers_above_32_bits(self):
        start = (5 << 32) - 5000        # the first launch crosses the border
        (number, found), = self.search("fros", "--exact", "--start", str(start)).items()
        self.assertGreaterEqual(number, start)
        self.assertEqual(address(number), found)
        self.assertTrue(found.startswith("fros"))

    def test_reference_address(self):   # from the official blake3 crate
        self.assertEqual(address(0x0123456789ABCDEF), "H17fMjqRxhWs7rq1dsZh46t2i23GhPs1zuUrNquccYVp")

    def test_input(self):
        self.assertEqual(len(fv.spellings("mineral")), 32)
        self.assertEqual(fv.spellings("LIO"), ("Lio",))
        self.assertEqual(fv.spellings("mineraL", exact=True), ("mineraL",))
        self.assertEqual(fv.public_key(LINE), KEY)
        self.assertEqual(fv.public_key(KEY.hex()), KEY)
        self.assertEqual(fv.code_hash(base58.b58encode(CODE).decode()), CODE)
        with tempfile.NamedTemporaryFile() as f:
            f.write(b"\0asm rest")
            f.flush()
            self.assertEqual(fv.code_hash(f.name), blake3(b"\0asm rest").digest())
        for check, bad in ((fv.spellings, "a0b"), (fv.spellings, "1ab"), (fv.spellings, "ab"),
                           (lambda w: fv.spellings(w, exact=True), "mineral"),
                           (fv.public_key, "-----BEGIN OPENSSH PRIVATE KEY-----"),
                           (fv.public_key, LINE[:40]), (fv.public_key, ""), (fv.code_hash, "no-such.wasm")):
            with self.assertRaises(SystemExit):
                check(bad)


if __name__ == "__main__":
    unittest.main()
