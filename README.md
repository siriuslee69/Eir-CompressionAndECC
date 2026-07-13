# Eir-CompressionAndECC

Lightweight compression and ECC helpers for Nim projects.

## What this repo provides
- RLE compression (`compRle`)
- Optional C bindings: LZ4 (`compLz4`) and Zstd (`compZstd`)
- DeepZip-style residual codec (`compDeepZip`)
- GP-Zip-style predictor bank codec (`compGpZip`)
- PSOZip bit-level predictive codecs: MBOnvPSO, MBnvPSO, MBOPSO
- L-LBVC-style frame codec (keyframe + motion residual inter frames)
- Parity protection (`eccParity`) for low-cost corruption detection
- Hamming(12,8) (`eccHamming12_8`) for single-bit correction per byte
- LDPC-style syndrome-guided bit-flip (`eccLdpcBitFlip`) for fast sparse decoding
- A switchable pipeline API to compose compression + ECC

## Structure
- `src/protocols/level0/types.nim`: shared enums/results.
- `src/protocols/level1/compression_rle.nim`: RLE codec.
- `src/protocols/level1/compression_lz4.nim`: optional LZ4 C binding wrapper.
- `src/protocols/level1/compression_zstd.nim`: optional Zstd C binding wrapper.
- `src/protocols/deepzip/codec.nim`: DeepZip-style codec.
- `src/protocols/deepzip/codec_simd.nim`: DeepZip SSE2/AVX2 implementations.
- `src/protocols/gpzip/codec.nim`: GP-Zip-style codec.
- `src/protocols/gpzip/codec_simd.nim`: GP-Zip SSE2/AVX2 implementations.
- `src/protocols/psozip/types.nim`: PSO codec parameters/types.
- `src/protocols/psozip/codec.nim`: scalar MBOnvPSO/MBnvPSO/MBOPSO codecs.
- `src/protocols/psozip/codec_simd.nim`: SSE2/AVX2 PSO residual paths.
- `src/protocols/llbvc/types.nim`: L-LBVC config/report types.
- `src/protocols/llbvc/codec.nim`: L-LBVC scalar codec.
- `src/protocols/llbvc/codec_simd.nim`: L-LBVC SSE2/AVX2 wrappers.
- `src/protocols/level1/ecc_parity.nim`: parity codec.
- `src/protocols/level1/ecc_hamming12_8.nim`: Hamming(12,8) codec.
- `src/protocols/level1/ecc_ldpc_bitflip.nim`: sparse parity-check bit-flip codec.
- `src/protocols/level1/ecc_ldpc_bitflip_simd.nim`: LDPC bit-flip SSE2/AVX2 wrappers.
- `src/protocols/level2/pipeline_ops.nim`: switchable compose/decompose ops.
- `src/eir_compression_and_ecc.nim`: convenience exports.

## Quick usage
```nim
import eir_compression_and_ecc

let src = @[1'u8, 1'u8, 1'u8, 2'u8, 2'u8, 9'u8]
let enc = encodePipeline(src, "rle", "hamming12_8")
let dec = decodePipeline(enc, "rle", "hamming12_8")
if dec.ok:
  doAssert dec.payload == src

let encSimd = encodePipeline(src, "deepzip_sse2", "parity")
let decSimd = decodePipeline(encSimd, "deepzip_sse2", "parity")
doAssert decSimd.ok
```

## Run tests
```bash
nimble test
```
Build the library in debug or release mode:
```bash
nimble buildLib
nimble buildRelease
```
Repo coordination commands:
```bash
nimble autopush
```
`autopush` reads `Commit Message:` from `.iron/PROGRESS.md` (fallback `.iron/progress.md`).

Run PSO benchmark via Sigma-BenchAndEval:
```bash
nimble benchPsoSigma
```
AVX2-enabled benchmark:
```bash
nimble benchPsoSigmaAvx2
```

Real-world ratio and throughput comparison against native LZ4/Zstd and
external gzip/bzip2/xz size references:
```bash
nimble benchPsoRealworld
```
This task verifies every codec round trip before reporting results. It includes
repository JSON, Nim source, Markdown, CSV, PNG/JPEG, the benchmark executable,
generated raw RGBA, binary telemetry, and deterministic SplitMix64 noise.

To enable AVX2 intrinsics in SIMD codec modules:
```bash
nim c -d:eirEnableAvx2 -r tests/test_simd_variants.nim
```
Without `-d:eirEnableAvx2`, AVX2 entrypoints compile and run with SSE2 fallback.

## NixOS Shell
Use either `nix-shell` or flakes:
```bash
nix-shell
# or
nix develop
```
The shell includes Nim, GCC/binutils, Git, `pwsh`, and LZ4/Zstd dev deps.

To enable optional C compression bindings:
```bash
nimble buildThirdParty
nim c -d:eirEnableLz4 -r tests/test_lz4_c.nim
nim c -d:eirEnableZstd -r tests/test_zstd_c.nim
```
Without those defines, `lz4`/`zstd` paths emit a versioned stored frame. This
keeps roundtrips and payload boundaries correct, but does not compress bytes.
These wrappers target permissive libraries (`lz4`: BSD-2-Clause, `zstd`: BSD-3-Clause).
The repo vendors both libs as git submodules under `submodules/` and links against
`tools/build/liblz4.a` and `tools/build/libzstd.a`.

## Paper references
- See `docs/papers/README.md` for algorithm references and local PDF copies.
- Open-access local PDFs are stored under `docs/papers/`.
- GP-ZIP publisher PDF is referenced by DOI when an open-access mirror is unavailable.

## Conventions (Quick)
- Keep modules layered and dependency-first.
- Keep functions short and split nested logic into helper procs.
- Keep variable declarations at proc start.
- Add tests for every important public function.
- Keep repo coordination files under `.iron/`.

## PSOZip Explained
The PSOZip codecs (`MBOnvPSO`, `MBnvPSO`, `MBOPSO`) are transform-plus-compress codecs.
They first make byte patterns simpler, then apply compression (`RLE` in this repo).

Goal in practice:
- Input bytes can look noisy.
- PSO generates an `adjustment` byte stream.
- Each input byte is XORed with its `adjustment` byte.
- This produces an `adjustedIndividual` stream that often has simpler patterns, which compresses better.

Quick byte-pattern example:
```text
rawIndividuals:
10110010
10110011
10110010
10110011

adjustments:
10110010
10110010
10110010
10110010

adjustedIndividuals = rawIndividual xor adjustment:
00000000
00000001
00000000
00000001
```

Short XOR example:
```text
rawIndividual = 11010110
adjustment    = 11010010
adjustedIndividual = 00000100
```

How each `adjustment` byte is generated (quick formulas):
- `MBOnvPSO`:
  - `w = ((not a2Mask) and p) or (a2Mask and g)`
  - `v = (a1Mask and x) or ((not a1Mask) and w)`
  - `x = (bMask and (not x)) or ((not bMask) and v)`
  - Current `adjustment` is `x` (before next update step).
- `MBnvPSO`:
  - `guide = (guideMask and p) or ((not guideMask) and g)`
  - `nextVelocity = (inertiaMask and v) or ((not inertiaMask) and (guide xor x))`
  - `candidate = (velocityMask and (x xor nextVelocity)) or ((not velocityMask) and guide)`
  - `x = (mutationMask and (not x)) or ((not mutationMask) and candidate)`
  - Current `adjustment` is `x`.
- `MBOPSO`:
  - `guide = ((not guideMask) and p) or (guideMask and g)`
  - `blendedGuide = (oppositeMask and (not guide)) or ((not oppositeMask) and guide)`
  - `candidate = (keepMask and x) or ((not keepMask) and blendedGuide)`
  - `x = (jumpMask and (candidate xor g)) or ((not jumpMask) and candidate)`
  - Current `adjustment` is `x`.

Mask meaning and nested-if view (bitwise):
- Every mask (`a1Mask`, `bMask`, `guideMask`, `keepMask`, etc.) is an 8-bit selector.
- Each bit lane is evaluated independently.
- A mask bit of `1` means "take left branch", a mask bit of `0` means "take right branch".
- `a1Mask` in `MBOnvPSO` comes from `alphaStart -> alphaStop` over the stream and controls "keep `x`" vs "use `w`".
- `bMask` in `MBOnvPSO` comes from `beta` and controls exploration by forcing `not x` on lanes where bit is `1`.

Equivalent nested-if example for one bit lane in `MBOnvPSO`:
```text
if use_notx_bit (bMask bit) == 1:
  adjustment_bit = not x_bit
else:
  if use_x_bit (a1Mask bit) == 1:
    adjustment_bit = x_bit
  else:
    if use_g_bit (a2Mask bit) == 1:
      adjustment_bit = g_bit
    else:
      adjustment_bit = p_bit
```

Equivalent nested-if example for one bit lane in `MBnvPSO`:
```text
guide_bit = if guideMask bit == 1 then p_bit else g_bit
nextVelocity_bit = if inertiaMask bit == 1 then v_bit else (guide_bit xor x_bit)

if mutationMask bit == 1:
  adjustment_bit = not x_bit
else:
  if velocityMask bit == 1:
    adjustment_bit = x_bit xor nextVelocity_bit
  else:
    adjustment_bit = guide_bit
```

Equivalent nested-if example for one bit lane in `MBOPSO`:
```text
guide_bit = if guideMask bit == 1 then g_bit else p_bit
blendedGuide_bit = if oppositeMask bit == 1 then (not guide_bit) else guide_bit
candidate_bit = if keepMask bit == 1 then x_bit else blendedGuide_bit

if jumpMask bit == 1:
  adjustment_bit = candidate_bit xor g_bit
else:
  adjustment_bit = candidate_bit
```

About `global best` (`g`) in this implementation:
- It is not one selected winning vector from a multi-round optimizer.
- It is a bitwise-majority guide built online from stream history.
- For each bit position `k`:
  - `ones[k]` counts how often bit `k` was `1`.
  - `seen` counts total processed bytes.
  - If `ones[k] >= seen/2`, then `g[k] = 1`, else `g[k] = 0`.
  - Ties (`50%`) resolve to `1` because of `>=`.

Quick majority example:
```text
bit lane k=2 observed: [1, 0, 1, 1]
ones[2] = 3, seen = 4 => 3/4 >= 1/2 => g[2] = 1

bit lane k=5 observed: [0, 0, 1, 0]
ones[5] = 1, seen = 4 => 1/4 < 1/2 => g[5] = 0
```

About random values and seeds:
- There is no true runtime random source in encode/decode.
- Mask sampling uses deterministic PRNG state (`xorshift`) driven by a seed.
- Encoder stores the seed in the payload header.
- Decoder reads the same seed and regenerates the exact same masks in the same order.
- This determinism is required so both sides produce identical `adjustment` sequences.
- Seed strategy can be improved later (for example, selecting a seed by quick scoring, or deriving part of it from early bytes), but current behavior is fixed-seed plus header synchronization.

Current practical benchmark result:
- The PSO transform is still available as a research codec.
- With its current pair-RLE backend it expands representative payloads instead
  of compressing them.
- Applying LZ4 or Zstd after MBOnvPSO also performs worse than applying those
  compressors directly, so the current transform removes useful local and
  dictionary structure.
- Do not select PSOZip for production payload compression without a stored/raw
  fallback and a redesigned scoring objective.

## Issue Playbook
- `nimble test` fails on C binding tests:
  Run `nimble buildThirdParty` and then enable `-d:eirEnableLz4` / `-d:eirEnableZstd` only when the static libs exist under `tools/build/`.
- SIMD path behavior differs by CPU:
  Without `-d:eirEnableAvx2`, AVX2 wrappers execute SSE2 fallback code by design.
- `autopush` uses a generic commit message:
  Ensure `.iron/PROGRESS.md` contains a `Commit Message:` line at the top.
