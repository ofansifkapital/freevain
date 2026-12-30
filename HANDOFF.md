# Handoff

Written on commit: f8fa72e
Date: 30 December 2026
Branch: claude/number-search

What freevain is, and which contracts it works for: see `README.md`.

## Rules

- Lean: minimal code, upkeep and complexity, maximum speed on NVIDIA cards. Nothing that is not the search for a contract address.
- Never write a real word, address, public key or project of a user into this repository. It is public. The example word is `mineral`.
- No secret key goes in or comes out, not even in a test.
- Work on a branch, `claude/<topic>`. The owner pushes and merges. The main branch is `main`.
- The owner is not a programmer. Use plain language, one question at a time, with full commands and a check that they can see.
- End each session by rewriting this file and committing it last. It starts with the same three lines: the last commit before it, the date and the branch.

## State

Finished and tested on an RTX 4070 Laptop with CUDA 12.4: `make`, then `make test` (4 tests). The old tools are gone.

- `freevain.cu`: the card's half. `freevain`: the command, which also checks each result. `test_freevain.py`: the tests.
- With code hash `00` to `1f` and key `20` to `3f`, `mineral` gives number 2050604924213, address `miNERaLvxcijQBdjzYcgK1CdFjebQesSEng3rmg3Mpk`.
  A quick check of the whole program: the same search with `--start 2050604000000` finds it at once.

## Speed, measured with the 32 spellings of `mineral`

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

## Open

1. The owner leans towards one language, C++, without Python. **Asked, no answer yet.** Debian 13 has no `libblake3-dev` (only testing and unstable do), but it has
   `b3sum`, the official BLAKE3 as a command. The C++ program can run it for the contract's hash and for the check of each result. In Qubes, it must be installed in the
   template, not in this qube.
2. The owner wants to watch one `--exact` search on this card. It cannot be `mineral`, which has a small `l`: `mineraL` works, about 1 hour on average. Only while
   the owner is at the computer.
