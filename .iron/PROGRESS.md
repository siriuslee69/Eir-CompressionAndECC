# Progress

Commit Message: fix autopush progress path and add contributor docs

Features (Planned):
- Add more codecs (delta, dictionary, lightweight LZ)
- Add stronger ECC profiles (SECDED / Reed-Solomon)
- Add stream/chunk APIs for large files

Features (Done):
- Repo scaffolding (src/tests/iron/config/nimble/progress)
- RLE compression encode/decode
- Parity ECC encode/verify
- Hamming(12,8) ECC encode/decode with single-bit correction
- Switchable compression+ECC pipeline API
- Autopush progress path fixed to `.iron/PROGRESS.md` (with lowercase fallback)
- Added `CONTRIBUTING.md` with review/test workflow
- README updated with `.iron/` references and issue playbook

Features (In Progress):
- Integration bridges for Geist-Database and the archived Hugin-Mesh compatibility tree

Notes:
- Last change/problem: repository started empty.
- Fix attempts: created base structure and test coverage first.

## 2026-04-04 First-pass audit
- Readiness: Core compression/ECC surface is implemented and tests exist, but coordination hooks and contributor docs need cleanup before claiming production readiness.
### Findings
- [High] `eir_compression_and_ecc.nimble` hardcodes `iron/progress.md` (non-existent folder) when building the default commit message; autopush never reads the tracked `.iron/PROGRESS.md`, so commit messages fall back to the generic placeholder and the intended coordination data is unused.
- [Medium] The repo lacks a `CONTRIBUTING.md`, so contributors have no published guidance on how to respect the shared conventions before touching these low-level primitives.
- [Low] README still refers to `iron/` coordination artifacts and lacks the issue-playbook section requested by the shared template, leaving maintainers without a documented list of known risks/workarounds.
### Next fixes
- Correct `eir_compression_and_ecc.nimble:autopush` to target `.iron/PROGRESS.md` (and update README to explain autopush expectations).
- Add a `CONTRIBUTING.md` that describes the repo role, files that matter, review checklist, and required commands/tests.
- Extend the README with an issue playbook (and align the convention text with the actual `.iron` folder naming).

## 2026-04-04 Implementation pass
- Scope: Address first-pass findings for coordination pathing and documentation completeness.
- Implemented:
  - Updated `eir_compression_and_ecc.nimble` `autopush` task to use `.iron/PROGRESS.md` and fallback `.iron/progress.md`.
  - Added `CONTRIBUTING.md` with repo boundary, review checklist, and verification commands.
  - Updated `README.md` to point to `.iron/`, document `autopush`, and add an issue playbook.
- Verification:
  - `nimble test` failed in this sandbox because Nimble cannot write `C:\Users\n1ght\.nimble\nimbledata2.json`.
  - `nimble build` failed for the same Nimble write-path issue (and Nimble's built-in `build` expects `bin` entries).
  - Fallback checks passed with local caches:
    - `nim c -r --nimcache:._tmp_nimcache_parity tests/test_parity.nim`
    - `nim c -r --nimcache:._tmp_nimcache tests/test_pipeline.nim`
    - `nim c --app:lib --nimcache:._tmp_nimcache_build src/eir_compression_and_ecc.nim`
- Remaining blockers:
  - No blockers from the first-pass finding list; only environment-level Nimble write permissions in this sandbox.
