# Vendored from Anatomy

- Source: https://github.com/wheresryan22/anatomy
- Commit: 1482e8469b0a9e0d8cc18ea2740a01423d29ae80
- License: MIT (see `LICENSE` beside this file, unchanged)
- Files, all unchanged, with their SHA-256:
  - `kit/iso-kit.mjs` 6d3ecc725d30c3b0346da309cf61dfa5a65017c23620bbd4093009d4fb104018
  - `kit/lathe.mjs` a4e7e974b1a37e603ad2b76363b6f9815cc101dfff0ad277a5d4e8f1dc56fccb (tilted prisms, discs, fillets)
  - `kit/tube.mjs` bcb3cc360f6d83e6a5753f4c464b4587ab7965028b05a5d58e285abce58667c9 (`audit.mjs` uses it)
  - `kit/audit.mjs` 74e605b5d549c1f31c8a1104db7560057105cf86809bf6ced00e4ac79194c8e2 (`node build.mjs --audit`)

Only `build.mjs` and `figure-interlock.mjs` import them, at build time. The kit's `ISO_CSS` and page/card helpers end up inline in `index.html`, which carries the full MIT notice in a comment after the doctype.
