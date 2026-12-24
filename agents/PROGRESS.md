# Progress

Commit Message: Native zlib and deflate, no C library

2026-12-24: `compression_deflate.nim` (zlibPack, zlibUnpack, deflatePack, deflateUnpack),
written for Verdandi-VersionControl, whose every object is a zlib stream. The unpacker needs
a size limit from the caller and says where the stream ended. Compared with zlib 1.3 on 6000
streams, half of them damaged: no disagreement, also under the address sanitizer. Level 6 on
1.7 MB of Nim source: 443,494 bytes (zlib 442,212); pack 36 MB/s (zlib 47), unpack 528 MB/s
(zlib 449).

Features (Planned):
- Add a SECDED or Reed-Solomon profile for multi-bit error detection.
- Add bounded streaming APIs for inputs larger than memory.
- Keep Eir outside the TLS record layer. TLS 1.3 uses only the legacy null
  compression value and must never invoke an Eir codec before authentication.
- Add optional standard HTTP content-codec adapters only when Torii needs them:
  gzip first, then Brotli and Zstd. Custom Eir codec names are not compatible
  with ordinary browser `Content-Encoding` negotiation.
- Add bounded streaming decode limits for every HTTP-facing adapter: maximum
  encoded bytes, maximum output bytes, maximum expansion ratio, and cancellation.
- Add content-codec interoperability fixtures from browsers/curl and verify that
  truncated, concatenated, checksum-invalid, and expansion-bomb inputs fail
  without exposing unbounded output.
- Document the required web order as `HTTP content -> optional compression ->
  TLS encryption`; decoding must occur only after TLS authentication succeeds.

Features (Done):
- Compression families: zlib/deflate (native), RLE, stored/native LZ4, stored/native Zstd, DeepZip, and L-LBVC.
- ECC families: parity, Hamming(12,8), and LDPC-style bit flipping.
- Scalar/SIMD compatibility checks and compression + ECC pipeline tests.
- Cross-platform Nimble commands with debug and release library builds.
- Deterministic property coverage for edge sizes, all byte values, and all single-bit ECC positions.
- Production docs, contributor workflow, proprietary project license, and third-party notices.
- Proto-RepoTemplate layout: `agents/PROGRESS.md`, `evaluation/tests/`, shared Rune-Pragmas and Var-Invariants on the path.
- Generic tasks (test, autopush, switch, applyNightly, updateSubmodules, …) come from the Nimble-Tasks submodule; `nimble applyNightly`
  fast-forwards `main` to the verified nightly state without deleting nightly.

Features (In Progress):
- None.

Notes:
- Last change/problem: Eir still used the removed `.iron/` folder and a top-level `tests/`; the Otter catalog found the repo root by counting folders.
- Fix attempts: moved tests to `evaluation/tests/`, imports now go through the `src` path, the catalog walks up to the .nimble file; full `nimble test` passes.
- Removed ineffective experimental codecs after representative compression
  measurements showed that they expanded input and degraded LZ4/Zstd.
