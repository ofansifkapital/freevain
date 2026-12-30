# Handoff

Written on commit: e16397f
Date: 30 December 2026
Branch: claude/number-search

What freevain is, and which contracts it works for: see `README.md`. The search works and is tested. **The next job is to rewrite it all in C++, on a new branch,
`claude/all-cpp`.** The owner has decided this.

## Rules

- Lean: minimal code, upkeep and complexity, maximum speed on NVIDIA cards. Nothing that is not the search for a contract address.
- Never write a real word, address, public key or project of a user into this repository. It is public. The example word is `mineral`.
- No secret key goes in or comes out, not even in a test.
- Work on a branch, `claude/<topic>`. The owner pushes and merges. The main branch is `main`.
- The owner is not a programmer. Use plain language, one question at a time, with full commands and a check that they can see.
- Leave no search running on the card. Look with `pgrep -x freevain-gpu` (after the rewrite, `pgrep -x freevain`). A long search only while the owner is at the computer.
- End each session by rewriting this file and committing it last. It starts with the same three lines: the last commit before it, the date and the branch.

## First

```
git log --oneline -3 main        # has the owner merged claude/number-search?
b3sum --version                  # the owner installs it in the qube's template; Debian 13 has 1.8.1
make && make test                # the Python version still works: 4 tests
```

If one of these is not so, tell the owner before going on.

## The job

Now: `freevain` (Python, the command and the check), `freevain.cu` (C++, builds `freevain-gpu`), `test_freevain.py`. After: one program, `freevain`, built from
`freevain.cu`, and a small test in C++. `requirements.txt`, `.venv` and all Python go. Keep the behaviour:

- **Options:** the word, `--contract`, `--key`, `--count`, `--start`, `--exact`. `getopt_long` has all that is needed.
- **Refuse, with a clear message and an exit code that is not 0:** a character that addresses do not have (`0`, `O`, `I`, `l`, anything outside base58). Without `--exact`, a letter
  with one valid form uses that form (`l` becomes `L`). Also a word shorter than 3 or longer than 10, or one that starts with `1` (that stands for a zero byte; `1` elsewhere is fine).
- **Contract:** a file that starts with `\0asm`, or the hash in hex or base58. **Key:** a `.pub` file, the line in it, or 32 bytes in hex or base58. Refuse anything with
  `PRIVATE KEY` in it.
- **Result:** the address and the number, the 40 bytes as `<address>.params` in the current folder, and at the end the number to go on from, after Ctrl-C too.
- **Near misses:** the card compares only the first 8 bytes, so skip a result whose address does not start with the word. If even those 8 bytes do not fit, the card is
  wrong: stop with an error.

What becomes simpler: one process, so no lines between two programs (`hit`, `next`), and Ctrl-C only needs a flag that is read after each launch (0.2 seconds).

**Ranges.** One base58 decoder of 32 bytes does everything. For a word and a length of 43 or 44, the range goes from the word filled up with `1` to the word filled up with `z`.
Cut it at 2^248 (below) and at 2^256 - 1 (above), and drop it if nothing is left. Checked against the Python version for six words: the ranges are the same.

**The check needs another BLAKE3 than the card's.** `b3sum` is the official one. Idea, not tried: `popen("b3sum --no-names > <temporary file>", "w")`, write the bytes, read the
file. Never put text from the user into a shell command: read the contract file in C++ and write its bytes. It runs once for the contract and once for each result.
Do not check with `compress` from `freevain.cu`.

**`libblake3-dev`** is not in Debian 13, but it is in testing (forky). When the owner's template moves there, it can replace `b3sum`. That saves only the few lines that run
`b3sum`; base58 and the reading of keys stay.

## Values to test with

From the official `blake3`, with code hash `00` to `1f` and key `20` to `3f`:

- The key as a line: `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICAhIiMkJSYnKCkqKywtLi8wMTIzNDU2Nzg5Ojs8PT4/ test`
- `Cat`, any mix of capitals: **exactly** these numbers below 400000: 3097 11404 11937 12796 14802 22755 24969 37600 41431 60820 61297 78437 84190 85200 86586 86770 93663 94081
  96687 109635 181132 186983 191885 215462 226261 227607 233182 257851 268344 268644 285003 318361 374391 387918 391833
- `fros --exact --start 21474831480` (goes over a border of 32 bits): 21605169734, `frosPSfqsGNtHsiEe8D4zPgYAvwZDBi3P97ELC65TyF`
- `mineral --start 2050604000000`: 2050604924213, `miNERaLvxcijQBdjzYcgK1CdFjebQesSEng3rmg3Mpk`
- Number 81985529216486895: `H17fMjqRxhWs7rq1dsZh46t2i23GhPs1zuUrNquccYVp`
- A contract file with the 9 bytes `\0asm rest`: hash `7e38934bb079efa02c6e8bfee713e2ffc9cc82e9c3295e5c2cd6cec70c64bc07`

## Speed, measured with the 32 spellings of `mineral` on an RTX 4070 Laptop, CUDA 12.4

The rewrite must not be slower.

| version | billion tries a second |
| --- | --- |
| as it is | 10.7 |
| without the filter on the first 2 bytes | 9.4 |
| rotation written as two shifts, not `__funnelshift_r` | 6.1 |
| byte rotations with `__byte_perm` | 10.7 to 10.8, not worth the code |
| 8192 numbers for each thread, not 1024 | 10.5 |

## Not tested

- A real contract file, and an address in a real Freenet node.
- Any other card.
- One long `--exact` search. The owner wants to watch one: `mineraL`, about 1 hour on average. Plain `mineral` is impossible with `--exact`.
