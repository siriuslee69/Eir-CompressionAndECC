# Progress

Commit Message: harden codecs and complete production readiness

Features (Planned):
- Add a SECDED or Reed-Solomon profile for multi-bit error detection.
- Add bounded streaming APIs for inputs larger than memory.

Features (Done):
- Compression families: RLE, stored/native LZ4, stored/native Zstd, DeepZip, GP-Zip, PSOZip and L-LBVC.
- ECC families: parity, Hamming(12,8), and LDPC-style bit flipping.
- Scalar/SIMD compatibility checks and compression + ECC pipeline tests.
- Cross-platform Nimble commands with debug and release library builds.
- Deterministic property coverage for edge sizes, all byte values, and all single-bit ECC positions.
- Production docs, contributor workflow, proprietary project license, and third-party notices.
- Current Proto-RepoTemplate conventions mirrored under `.iron/conventions/`.

Features (In Progress):
- None.

Notes:
- Last change/problem: the Linux test task used Windows separators, machine-local Nimble paths blocked dependencies, disabled native codecs emitted ambiguous raw bytes, and LDPC parity-bit errors were not corrected.
- Fix attempts: normalized task paths, removed the local path override, added stored fallback frames, checked exact single-bit LDPC solutions before heuristic decoding, and ran the full plus native/SIMD suites.
