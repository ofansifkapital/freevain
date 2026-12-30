# Handoff

Written on commit: bc1aa5f
Date: 30 December 2026
Branch: claude/starting-note

The starting point for the first working session. Everything that has no other mark was read in the source, not run.

## What freevain shall be

A search for Freenet contract addresses that start with a chosen word, in any mix of capitals, on an NVIDIA card.
It is a fork of [freenet-keygen-cuda](https://github.com/verygeeky/freenet-keygen-cuda), and changes how the search works:

| | the original | freevain |
| --- | --- | --- |
| changes on each try | a new Ed25519 key | a number of 8 bytes, beside a key that already exists |
| handles a secret key | yes, and prints it | **never** |
| the address is | `blake3(code_hash ‖ key)` | `blake3(code_hash ‖ key ‖ number)` |

The owner makes the key once, with `ssh-keygen` or any other tool they trust, and gives freevain only the public half. The number is
no secret. A faulty search can give a wrong address, which a check shows at once, but never a weak key.

[freenet-vanity-id](https://github.com/TDiffff/freenet-vanity-id) works in this way already, but only on the processor, and for one exact
spelling. Its layout is the same as ours: the settings of the contract are the 32 bytes of the key, then the number, 8 bytes, lowest byte first.

**The contract must accept 40 bytes of settings, and ignore the last 8.** The website contracts of Freenet itself, River, Mail and Raven insist
on exactly 32 (read in December 2026), so freevain is of no use for a site that is published with plain `fdev`. The README must say this clearly.

## Rules

- Never write a real word, address, public key or project of a user into this repository. It is public. The example word is `mineral`.
- No secret key goes in or comes out, not even in a test.
- Work on a branch, `claude/<topic>`. The owner pushes and merges. The main branch is `main`.
- The owner is not a programmer. Use plain language, one question at a time, with full commands and a check that they can see.
- End each session by rewriting this file and committing it last. It starts with the same three lines: the last commit before it, the date and the branch.

## First: does the card work with this program?

Before any change. Build the original as it is, and search for a short word. It makes a throwaway key: do not use it.

```
nvidia-smi
make ARCH=sm_89
make test
make venv
./fn-vanity fros
```

`sm_89` is the RTX 40 series. Note the speed that it shows. Its author has run it only on an RTX 5090, with about 190 million keys a second.
Debian 13 has CUDA 12.4 (`nvidia-cuda-toolkit`), which should be enough for `sm_89` (assumed).

## Then: the change

1. **The hash.** The input has 72 bytes now, so two blocks. The first (code hash and key) is the same for every try: work it out once, on the host, with
   the flag `CHUNK_START`. Each try is then a single compression of the second block: the number, 56 zero bytes, length 8, flags `CHUNK_END | ROOT`.
   `cuda/blake3_64.cuh` has the compression, but only for one whole block of 64 bytes.
2. **The search.** `search_kernel` in `cuda/website-vanity.cu` counts already. Drop the seed, SHA-512 and Ed25519, and hash the counter itself.
   Give back the number instead of the seed.
3. **Any mix of capitals.** `fn-words` takes a list of words, turns them into ranges of numbers, and the card looks each hash up in them. So a list of all
   spellings is enough. Base58 has no `0`, `O`, `I` and `l`: `mineral` has 32 spellings, not 128. A letter that has no valid form at all is an error to report.
4. **Speed.** Comparing the first 8 bytes of the hash with the ranges, before the rest, refuses nearly every try. Measure before and after.
5. **In and out.** In: the contract file or its hash, the public key (also as a line of `ssh-keygen`), the word. Out: the number, the 40 bytes as a file, and
   the address. It should be able to go on from a number, and to look for more than one address, so that the owner can pick one.
6. **The check.** The host works the address out again with another implementation of Blake3 than the one on the card, and refuses a result that does not fit.

To ask the owner: whether to remove the old way (`fn-vanity`, `src/`, `ed25519_fast.cuh`) and `mail-vanity`. Recommended: yes, so that no part of freevain makes
a secret key. The word lists can go too. Keep the licence (GPL 3 or later), the credit to the original, and what `THIRD_PARTY_NOTICES.md` asks for.

## Values to test with

Tested, with the official `blake3` crate. The code hash is the bytes `00` to `1f`, and the key is the bytes `20` to `3f`:

| number | address |
| --- | --- |
| 0 | `E36cxd5ERTqEnEPug7wianNeCQdFFMr8szufHz45G6i5` |
| 1 | `5VhwkpX3KAT8A9c6J5HoPC9TkaVpiaSUCrbWhDGtBa5K` |
| 81985529216486895 (`0x0123456789abcdef`) | `H17fMjqRxhWs7rq1dsZh46t2i23GhPs1zuUrNquccYVp` |

## How long a search takes

Calculated: `mineral` in any mix of capitals needs 1.19 × 10¹² tries on average. A search can take three times as long, or end at once. At 1 billion tries a second that is 20
minutes. That speed is a guess for an RTX 4070 in a laptop, from what desktop cards reach on similar work. Measure it.

A word that starts with a letter after `J` in the alphabet of base58 (`123456789A...Za...z`), which includes every lowercase letter, is about 17 times harder than others, because only addresses of 43
characters can start with it.
