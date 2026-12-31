# freevain

Searches for a [Freenet](https://freenet.org/) contract address that starts with a
word you choose, in any mix of capitals, on an NVIDIA card.

It never needs, makes or shows a secret key. You give it the public half of a key
you already have. It changes a public number that stands beside the key:

```
address = base58( blake3( code_hash[32] || public_key[32] || number[8] ) )
```

**It works only for contracts that accept 40 bytes of parameters:** the key, then
the number, lowest byte first. The contract must ignore the last 8 bytes. The website
contracts of Freenet itself, River, Mail and Raven insist on exactly 32 bytes (read
in December 2026), so freevain is **of no use for a site published with plain `fdev`**.

## Use

You need Linux, an NVIDIA card, the CUDA Toolkit (`nvcc`) and `b3sum`, the official
BLAKE3 program (on Debian: `sudo apt install b3sum`).

```sh
make
make test
./freevain mineral --contract my_contract.wasm --key ~/.ssh/my-key.pub
```

It prints the address and the number, and saves the 40 bytes as `<address>.params`
in the current folder. If you have no key yet: `ssh-keygen -t ed25519 -f ~/.ssh/my-key`.

- `--count 5` finds five addresses, so that you can pick one.
- `--start N` goes on from a number. freevain shows the one to use while it runs, and when it ends.
- `--exact` accepts only the spelling you typed. It must be possible: `mineraL`, not `mineral`.
- Ctrl-C stops the search.

An address has no `0`, `O`, `I` or `l`. Where a letter has another form, freevain uses
that. It can contain a `1`, but freevain cannot search for a word that starts with one.
An address belongs to one exact contract file: if the file changes, search again.

## Speed

An RTX 4070 in a laptop tries 10.7 billion numbers a second. `mineral` takes about 2
minutes on average, and can take several times that. Each further letter makes it 29
or 58 times longer.

## Checks

At each start, the card must find three known numbers. Every result is then worked out
again with `b3sum`, and refused if it does not fit.

## Credits and licence

A fork of [freenet-keygen-cuda](https://github.com/verygeeky/freenet-keygen-cuda),
rewritten in December 2026. The idea of a number beside the key is also used by
[freenet-vanity-id](https://github.com/TDiffff/freenet-vanity-id).
[BLAKE3](https://github.com/BLAKE3-team/BLAKE3) is by Jack O'Connor, Jean-Philippe
Aumasson, Samuel Neves and Zooko Wilcox-O'Hearn.

Copyright (C) 2026 the freenet-keygen-cuda and freevain contributors.
GPL 3 or later, see [LICENSE](LICENSE).
