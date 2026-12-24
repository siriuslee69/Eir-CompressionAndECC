# Eir-CompressionAndECC

Lightweight compression and ECC helpers for Nim projects.

## What this repo provides
- RLE compression (`compRle`)
- Optional C bindings: LZ4 (`compLz4`) and Zstd (`compZstd`)
- DeepZip-style residual codec (`compDeepZip`)
- L-LBVC-style frame codec with fast diamond-search motion estimation
- Optional Opus audio frames through a minimal dynamic `libopus` binding
- Parity protection (`eccParity`) for low-cost corruption detection
- Hamming(12,8) (`eccHamming12_8`) for single-bit correction per byte
- LDPC-style syndrome-guided bit-flip (`eccLdpcBitFlip`) for fast sparse decoding
- GF(256) sliding-window RLC for low-delay packet-erasure recovery
- A switchable pipeline API to compose compression + ECC

The streaming hot loops use SIMD-Nexus where the operation maps directly to
available intrinsics: packed XOR for RLC repair accumulation, unsigned byte SAD
for grayscale motion search, and table-shuffle GF(256) multiply-accumulate for
erasure coding.

## Structure
- `src/protocols/level0/types.nim`: shared enums/results.
- `src/protocols/level1/compression_rle.nim`: RLE codec.
- `src/protocols/level1/compression_lz4.nim`: optional LZ4 C binding wrapper.
- `src/protocols/level1/compression_deflate.nim`: zlib and raw deflate in plain Nim, always compiled in (git, PNG, HTTP `deflate`).
- `src/protocols/level1/compression_zstd.nim`: optional Zstd C binding wrapper.
- `src/protocols/level1/compression_opus.nim`: optional low-delay Opus audio binding.
- `src/protocols/deepzip/codec.nim`: DeepZip-style codec.
- `src/protocols/deepzip/codec_simd.nim`: DeepZip SSE2/AVX2 implementations.
- `src/protocols/llbvc/types.nim`: L-LBVC config/report types.
- `src/protocols/llbvc/codec.nim`: L-LBVC scalar codec.
- `src/protocols/level1/ecc_parity.nim`: parity codec.
- `src/protocols/level1/ecc_hamming12_8.nim`: Hamming(12,8) codec.
- `src/protocols/level1/ecc_ldpc_bitflip.nim`: sparse parity-check bit-flip codec.
- `src/protocols/level1/ecc_sliding_window_rlc.nim`: packet-level sliding-window RLC.
- `src/protocols/level1/ecc_reed_solomon.nim`: systematic GF(256) erasure coding.
- `src/protocols/level2/pipeline_ops.nim`: switchable compose/decompose ops.
- `src/eir_compression_and_ecc.nim`: convenience exports.

## Reed-Solomon

Split a payload into `k` shards, add `m` parity shards, and **any** `k` of the
`k + m` rebuild the original. It does not matter which ones were lost.

```nim
import eir_compression_and_ecc

var
  data = splitRsShards(payload, 8)          # 8 data shards
  codec = initRsCodec(8, 3, data[0].len)    # 3 parity shards
  parity = encodeRsShards(codec, data)
  shards = data & parity
  present = @[true, true, false, true, true, false, true, true, true, false, true]

var report = recoverRsShards(codec, shards, present)
if report.ok:
  echo joinRsShards(shards[0 ..< 8], payload.len) == payload
```

The coefficients form a Cauchy matrix, so there is no unlucky loss pattern:
any `k` survivors give an invertible system. Lose one shard past the parity
budget and `recoverRsShards` says so rather than returning wrong bytes.

It is deliberately **not** part of the `EccAlgorithm` pipeline enum. That
pipeline encodes and decodes one opaque buffer, and an erasure code cannot
correct anything without being told which shards are missing, so wiring it in
there would promise a repair it could not perform.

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
`autopush` reads `Commit Message:` from `agents/PROGRESS.md` (fallback `agents/progress.md`).

To enable AVX2 intrinsics in SIMD codec modules:
```bash
nim c -d:eirEnableAvx2 -r evaluation/tests/test_simd_variants.nim
```
Without `-d:eirEnableAvx2`, AVX2 entrypoints compile and run with SSE2 fallback.

Streaming SIMD validation is available through:
```bash
nimble testSimd
```
The current SIMD-Nexus-backed hot loops are:

- DeepZip residual XOR: SSE2/AVX2.
- RLC repair accumulation: SSE2/AVX2 packed XOR after scalar GF(256) expansion.
- Grayscale L-LBVC motion search: SSE2/AVX2 unsigned byte SAD.
- Reed-Solomon shard combination: SSSE3/AVX2/NEON GF(256) multiply-accumulate.

The Reed-Solomon path multiplies in the field properly rather than with integer
multiplication, which would not implement GF(256) and would produce incorrect
repair symbols. A coefficient is split into two 16-entry nibble tables once, and
each shard byte then costs two table lookups and one xor — which a single SIMD
shuffle performs 16 or 32 lanes at a time.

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
nim c -d:eirEnableLz4 -r evaluation/tests/test_lz4_c.nim
nim c -d:eirEnableZstd -r evaluation/tests/test_zstd_c.nim
```
Without those defines, `lz4`/`zstd` paths emit a versioned stored frame. This
keeps roundtrips and payload boundaries correct, but does not compress bytes.
These wrappers target permissive libraries (`lz4`: BSD-2-Clause, `zstd`: BSD-3-Clause).
The repo vendors both libs as git submodules under `submodules/` and links against
`tools/build/liblz4.a` and `tools/build/libzstd.a`.

Enable the Opus runtime binding with `-d:eirEnableOpus`. It dynamically loads
`libopus`, so install the system library or enter the Nix development shell.
Opus and L-LBVC operate on media frames; sliding-window RLC operates on the
resulting transport packets and should not be placed inside the byte pipeline.

## Paper references
- See `docs/papers/README.md` for algorithm references and local PDF copies.
- Open-access local PDFs are stored under `docs/papers/`.

## Conventions (Quick)
- Keep modules layered and dependency-first.
- Keep functions short and split nested logic into helper procs.
- Keep variable declarations at proc start.
- Add tests for every important public function.
- Keep repo coordination files under `agents/`.

## Issue Playbook
- `nimble test` fails on C binding tests:
  Run `nimble buildThirdParty` and then enable `-d:eirEnableLz4` / `-d:eirEnableZstd` only when the static libs exist under `tools/build/`.
- SIMD path behavior differs by CPU:
  Without `-d:eirEnableAvx2`, AVX2 wrappers execute SSE2 fallback code by design.
- `autopush` uses a generic commit message:
  Ensure `agents/PROGRESS.md` contains a `Commit Message:` line at the top.
