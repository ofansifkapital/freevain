# Handoff

Written on commit: 6ebec6f
Date: 31 December 2026
Branch: claude/tests-in-handoff
Tests: `make test` on commit 6ebec6f, built fresh, RTX 4070 Laptop: All tests passed (25 of 25)

What freevain is, and which contracts it works for: see `README.md`. The rewrite in C++ is done and tested: one program, `freevain`, built from `freevain.cu`,
and a test, `test_freevain.cpp`. It also works in a real Freenet node, see below. **freevain is ready for use.**
Another session then reviewed the code by reading it, on a computer without a card. It found nothing that gives a wrong address.
The two points that it called worth fixing are done, see "Fixed". **Next: nothing that must be done. The owner decides about the one optional point.**

## From the review

Line numbers are those of commit aa56c5a, before the fixes.

### Fixed on 31 December 2026

1. **A failed launch is noticed.** `Search::launch` calls `cudaGetLastError()` right after the launch. Checked with a program built for another card (`ARCH=sm_90`): before,
   "this card gives wrong results"; now, "no kernel image is available for execution on the device". `make test` does not cover this. The speed is the same.
2. **The contract file that `fdev build` makes is accepted.** The source of fdev 0.3.346 (Freenet 1.0.2) confirms the format: `get_versioned_contract` in `build.rs` calls
   `to_bytes_versioned`, which puts 40 bytes before the code: the version (8 bytes, always 0) and the code hash (32). `code_hash` skips them. It does not compare the hash in the
   file, and neither does Freenet. The test uses a small made-up file. A real contract from Freenet, with the 40 bytes put before it by hand, gave the same address as without them.
   No file made by running `fdev build` itself was tried: `fdev` is not installed here.

3. **The progress line shows the number to go on from.** So it stays on the screen if freevain stops suddenly. It does not help if the whole computer stops. Checked by
   killing a search with `timeout -s KILL` and going on from the number shown: it found the known address. The line must stay below 80 characters, because a line that wraps
   cannot be cleared and would fill the screen. With 5-digit minutes and the highest number it has 79. `make test` does not cover this.

### Optional, the owner decides

4. **The Ctrl-C test can fail for no real reason** (`test_freevain.cpp:87`). It needs the card to start and finish its first launch within 2 seconds.

### Checked, no need to repeat

With a separate BLAKE3 in Python, not in the repository: the message order in `compress`, the values in the self-test, the addresses in the test, the list of 35 numbers for `Cat`
(complete), and the ranges with 100,000 random addresses (none missed). The formula for the address is the same as in the source of freenet-stdlib, read on 31 December 2026.

## Rules

- Lean: minimal code, upkeep and complexity, maximum speed on NVIDIA cards. Nothing that is not the search for a contract address.
- Never write a real word, address, public key or project of a user into this repository. It is public. The example word is `mineral`.
- No secret key goes in or comes out, not even in a test.
- Work on a branch, `claude/<topic>`. The owner pushes and merges. The main branch is `main`.
- The owner is not a programmer. Use plain language, one question at a time, with full commands and a check that they can see.
- Leave no search running on the card. Look with `pgrep -x freevain`. A long search only while the owner is at the computer.
- End each session by rewriting this file and committing it last. It starts with the same four lines: the last commit before it, the date, the branch and the tests.
- After the work on each branch, run `make test` on the last commit that changes code, and write the result in the "Tests" line: the commit, the card, and how many passed.
  If a test failed or was not run, say so there.

## First

```
git log --oneline -3 main        # has the owner merged claude/tests-in-handoff?
b3sum --version                  # the owner installs it in the qube's template; Debian 13 has 1.8.1
make && make test                # ends with: All tests passed
```

If one of these is not so, tell the owner before going on.

## Good to know about the code

- **`b3sum` checks the card.** Do not check with `compress` from `freevain.cu`: that is the card's own code. No text from the user goes into the shell command, only bytes
  through a pipe. The answer comes back in a temporary file that has no name, so nothing is left behind.
- **Ctrl-C is blocked, not caught.** `interrupted()` looks whether one is waiting. `b3sum` inherits the block, so Ctrl-C cannot stop it halfway. The block must come before the
  first CUDA call, because CUDA starts threads.
- **Ranges** use only the first 8 bytes. `from_base58` gives all `ff` for more than 32 bytes, which cuts the range at 2^256 - 1.
- **`libblake3-dev`** is not in Debian 13, but it is in testing (forky). When the owner's template moves there, it can replace `b3sum`. That saves only the few lines that run it.

## Tested on 31 December 2026

- `make test`: all values from the official BLAKE3 that were in the last handoff are now in `test_freevain.cpp`.
- Ranges, base58 and hex against the Python version, 21007 random and extreme inputs: no difference. That comparison is not in the repository.
- Ctrl-C in a terminal, six times while results came in: the number to go on from was right each time.
- Without `b3sum`, without a card, and in a folder that cannot be written: a clear message and exit code 1.

## Tested in Freenet, on 31 December 2026

With Freenet 1.0.2, the program that its developers publish, as a private network of two nodes on one computer. The contract was a real one for a website, which accepts the
key and the number, and the key was made for the test.

- freevain found an address with `Cat` in 0.7 seconds, while a long search ran on the same card.
- The website was published there on one node. Both nodes served it, and the owner saw it in a browser through the other one. With one letter changed, the node gave an error.
- For number 0, freevain worked out the address that Freenet already used for that contract and key.

## One long search, on 31 December 2026

`mineraL --exact`, with the test values: `mineraLwimuBLq4APpXjpp4RDzpYeR9VReLUi5sbukx`, number 20726018768271, after 33 minutes. The average is about 1 hour, so this was luck.
The Python packages `blake3` and `base58` give the same address. The speed was 10.5 to 10.8 billion tries a second, and the card stayed at 77 °C or below.

## Speed, measured with the 32 spellings of `mineral` on an RTX 4070 Laptop, CUDA 12.4

C++ against Python, three runs of 10 seconds each, in turn: 10.70 and 10.73 billion tries a second on average, the same within the noise. Tried earlier, on the same search:

| version | billion tries a second |
| --- | --- |
| as it is | 10.7 |
| without the filter on the first 2 bytes | 9.4 |
| rotation written as two shifts, not `__funnelshift_r` | 6.1 |
| byte rotations with `__byte_perm` | 10.7 to 10.8, not worth the code |
| 8192 numbers for each thread, not 1024 | 10.5 |

## Not tested

- An address on the real Freenet network.
- Any other card.
- A search of many hours.
