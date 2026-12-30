# Handoff

Written on commit: 77e149c
Date: 30 December 2026
Branch: claude/number-search

## What freevain is

A search for Freenet contract addresses that start with a chosen word, in any mix of capitals, on an NVIDIA card. It is a fork of
[freenet-keygen-cuda](https://github.com/verygeeky/freenet-keygen-cuda). It changes a public number of 8 bytes beside a key that already exists, and never
handles a secret key: the address is `blake3(code_hash ‖ key ‖ number)`, with the number's lowest byte first.

**The contract must accept 40 bytes of settings, and ignore the last 8.** The website contracts of Freenet itself, River, Mail and Raven insist on exactly 32
(read in December 2026), so freevain is of no use for a site that is published with plain `fdev`.

## Rules

- Never write a real word, address, public key or project of a user into this repository. It is public. The example word is `mineral`.
- No secret key goes in or comes out, not even in a test.
- Work on a branch, `claude/<topic>`. The owner pushes and merges. The main branch is `main`.
- The owner is not a programmer. Use plain language, one question at a time, with full commands and a check that they can see.
- End each session by rewriting this file and committing it last. It starts with the same three lines: the last commit before it, the date and the branch.

## Done, and tested on the card

RTX 4070 Laptop (8 GB, 80 W), driver 550.163.01, CUDA 12.4.

- The original builds without a change (`make ARCH=sm_89`), passes its tests, and finds `fros`. Speed: 34 million keys a second.
- `cuda/freevain.cu` is the new search, `freevain` the command around it, `tests/test_freevain.py` the tests (`make test-gpu ARCH=sm_89`, all 5 pass).
- Speed: 10.5 billion tries a second with 1 range, 9.5 billion with 64.
- A full search for `mineral` (code hash `00` to `1f`, key `20` to `3f`) took 3 minutes 36 seconds: number 2050604924213, address
  `miNERaLvxcijQBdjzYcgK1CdFjebQesSEng3rmg3Mpk`. The average is about 2 minutes.
- Ctrl-C stops the search, prints the number to go on from, and leaves nothing running.

## How it works

- The host works out the first block (code hash and key) once. Each try on the card is one compression of the second block.
- The card compares only the first 8 bytes, so what it reports is a candidate. `freevain` works out the address again with the official `blake3` package. It
  skips a near miss without a word, and stops with an error if the card and the check do not agree.
- The card tests itself at each start, with the three reference addresses that were in the first handoff. They are now in the tests.

## Not tested

- A real contract file. The tests give the code hash directly. A file that does not start as plain WebAssembly is refused.
- An address in a real Freenet node, with a contract that accepts 40 bytes.
- Any other card.

## Open

1. **Asked, no answer yet:** whether to remove the old way (`fn-vanity`, `fn-words`, `src/`, `ed25519_fast.cuh`, `website-vanity.cu`), `mail-vanity` and the word lists.
   Recommended: yes, so that no part of freevain makes a secret key. Keep the licence (GPL 3 or later), the credit to the original, and what
   `THIRD_PARTY_NOTICES.md` asks for. Then shorten the README, whose second half still describes the old tools.
2. `make` alone still builds for `sm_120` (RTX 50), which CUDA 12.4 does not know. `make ARCH=sm_89` is needed here.
