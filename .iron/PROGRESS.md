# Progress

Commit Message: add nightly branch management tasks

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
- Compression families: RLE, stored/native LZ4, stored/native Zstd, DeepZip, GP-Zip, PSOZip and L-LBVC.
- ECC families: parity, Hamming(12,8), and LDPC-style bit flipping.
- Scalar/SIMD compatibility checks and compression + ECC pipeline tests.
- Cross-platform Nimble commands with debug and release library builds.
- Deterministic property coverage for edge sizes, all byte values, and all single-bit ECC positions.
- Production docs, contributor workflow, proprietary project license, and third-party notices.
- Current Proto-RepoTemplate conventions mirrored under `.iron/conventions/`.
- Reproducible real-world PSO comparison through `nimble benchPsoRealworld`.
  Every in-process and external codec round trip is verified before ratio or
  throughput output is accepted.
- `nimble switch` toggles between `main` and `nightly`; `nimble applynightly`
  fast-forwards `main` to the verified nightly state without deleting nightly.

Features (In Progress):
- None.

Notes:
- Last change/problem: the Linux test task used Windows separators, machine-local Nimble paths blocked dependencies, disabled native codecs emitted ambiguous raw bytes, and LDPC parity-bit errors were not corrected.
- Fix attempts: normalized task paths, removed the local path override, added stored fallback frames, checked exact single-bit LDPC solutions before heuristic decoding, and ran the full plus native/SIMD suites.
- PSO real-world evaluation on an Intel i9-13900K covered 3,177,861 bytes of
  JSON, Nim source, Markdown, CSV, PNG/JPEG, native executable, raw RGBA,
  telemetry, and SplitMix64 noise. Aggregate encoded/raw ratios were 199.30%
  for scalar MBOnvPSO, 199.18% for signed-SSE2 MBOnvPSO, 199.28% for MBnvPSO,
  and 197.67% for MBOPSO. Native LZ4 was 70.60%; native Zstd level 3 was 47.50%.
- Searching eight MBOnv seeds improved aggregate size by only 828 bytes
  versus the default signed-SSE2 path while reducing encode throughput from
  about 67.5 MiB/s to 8.4 MiB/s.
- Diagnostic MBOnv residuals compressed by LZ4 or Zstd remained at 100.40% and
  100.02% of source size. The current transform removes useful compressor
  structure; pair-RLE is not the only cause. Keep PSOZip research-only until it
  has a stored fallback and a scoring objective tied to downstream encoded size.
