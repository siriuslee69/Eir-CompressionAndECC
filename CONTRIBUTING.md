# Contributing to Eir-CompressionAndECC

## Purpose
This repository provides low-level compression and ECC primitives for storage and transport pipelines. Changes should keep the package deterministic, testable, and safe for cross-repo reuse.

## What belongs here
- Compression and ECC codec implementations in `src/protocols/`.
- Pipeline composition/decomposition behavior in `src/protocols/level2/pipeline_ops.nim`.
- Deterministic SIMD and scalar parity behavior plus regression tests.
- Build/test task updates in `eir_compression_and_ecc.nimble`.
- Coordination notes in `.iron/PROGRESS.md`.

## What does not belong here
- Frontend/UI code.
- Repo-specific app orchestration for other projects.
- Generated binaries or machine-local state.
- Breaking API changes without matching tests and README updates.

## Files to review first
- `README.md` for repo boundary, exposed algorithms, and known caveats.
- `src/eir_compression_and_ecc.nim` for public exports.
- `src/protocols/level0/types.nim` for shared result types.
- `src/protocols/level2/pipeline_ops.nim` for top-level behavior.
- `.iron/CONVENTIONS.md` for workspace coding conventions.

## Review checklist
1. Keep behavior deterministic across encode/decode and across scalar/SIMD paths.
2. Keep changes layered (level0 -> level1 -> level2) with no dependency inversion.
3. Add or update tests for public behavior changes.
4. Keep docs aligned with implementation (`README.md`, this file, `.iron/PROGRESS.md`).
5. Avoid adding tracked binaries or machine-specific paths.

## Commands to run
```bash
nimble buildLib
nimble buildRelease
nimble test
nimble benchPsoSigma
nimble benchPsoSigmaAvx2
```

## Change flow

```text
example/API intent
       |
       v
small protocol change -> focused test -> full suite -> docs/progress
                              |
                              v
                    malformed-input check
```

Keep commits focused. A codec-format change must document compatibility and
include a test for old payload handling or an explicit rejection path.

Optional C binding checks:
```bash
nimble buildThirdParty
nim c -d:eirEnableLz4 -r tests/test_lz4_c.nim
nim c -d:eirEnableZstd -r tests/test_zstd_c.nim
```
