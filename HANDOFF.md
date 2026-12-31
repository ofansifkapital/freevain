# Handoff

Written on commit: 009752a
Date: 31 December 2026
Branch: claude/all-cpp

What freevain is, and which contracts it works for: see `README.md`. The rewrite in C++ is done and tested: one program, `freevain`, built from `freevain.cu`,
and a test, `test_freevain.cpp`. **Next, the owner looks at `claude/all-cpp`, pushes it and merges it.** No other job is decided.

## Rules

- Lean: minimal code, upkeep and complexity, maximum speed on NVIDIA cards. Nothing that is not the search for a contract address.
- Never write a real word, address, public key or project of a user into this repository. It is public. The example word is `mineral`.
- No secret key goes in or comes out, not even in a test.
- Work on a branch, `claude/<topic>`. The owner pushes and merges. The main branch is `main`.
- The owner is not a programmer. Use plain language, one question at a time, with full commands and a check that they can see.
- Leave no search running on the card. Look with `pgrep -x freevain`. A long search only while the owner is at the computer.
- End each session by rewriting this file and committing it last. It starts with the same three lines: the last commit before it, the date and the branch.

## First

```
git log --oneline -3 main        # has the owner merged claude/all-cpp?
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

- A real contract file, and an address in a real Freenet node.
- Any other card.
- One long `--exact` search. The owner wants to watch one: `mineraL`, about 1 hour on average. Plain `mineral` is impossible with `--exact`.
