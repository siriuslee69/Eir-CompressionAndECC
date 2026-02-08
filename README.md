# Eir-CompressionAndECC

Lightweight compression and ECC helpers for Nim projects.

## What this repo provides
- RLE compression (`compRle`)
- DeepZip-style residual codec (`compDeepZip`)
- GP-Zip-style predictor bank codec (`compGpZip`)
- L-LBVC-style frame codec (keyframe + motion residual inter frames)
- Parity protection (`eccParity`) for low-cost corruption detection
- Hamming(12,8) (`eccHamming12_8`) for single-bit correction per byte
- LDPC-style syndrome-guided bit-flip (`eccLdpcBitFlip`) for fast sparse decoding
- A switchable pipeline API to compose compression + ECC

## Structure
- `src/eir_compression_and_ecc/level0/types.nim`: shared enums/results.
- `src/eir_compression_and_ecc/level1/compression_rle.nim`: RLE codec.
- `src/eir_compression_and_ecc/deepzip/codec.nim`: DeepZip-style codec.
- `src/eir_compression_and_ecc/deepzip/codec_simd.nim`: DeepZip SSE2/AVX2 wrappers.
- `src/eir_compression_and_ecc/gpzip/codec.nim`: GP-Zip-style codec.
- `src/eir_compression_and_ecc/gpzip/codec_simd.nim`: GP-Zip SSE2/AVX2 wrappers.
- `src/eir_compression_and_ecc/llbvc/types.nim`: L-LBVC config/report types.
- `src/eir_compression_and_ecc/llbvc/codec.nim`: L-LBVC scalar codec.
- `src/eir_compression_and_ecc/llbvc/codec_simd.nim`: L-LBVC SSE2/AVX2 wrappers.
- `src/eir_compression_and_ecc/level1/ecc_parity.nim`: parity codec.
- `src/eir_compression_and_ecc/level1/ecc_hamming12_8.nim`: Hamming(12,8) codec.
- `src/eir_compression_and_ecc/level1/ecc_ldpc_bitflip.nim`: sparse parity-check bit-flip codec.
- `src/eir_compression_and_ecc/level1/ecc_ldpc_bitflip_simd.nim`: LDPC bit-flip SSE2/AVX2 wrappers.
- `src/eir_compression_and_ecc/level2/pipeline_ops.nim`: switchable compose/decompose ops.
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

## Paper references
- See `docs/papers/README.md` for algorithm references and local PDF copies.
- Open-access local PDFs are stored under `docs/papers/`.
- GP-ZIP publisher PDF is referenced by DOI when an open-access mirror is unavailable.

## Conventions (Quick)
- Keep modules layered and dependency-first.
- Keep functions short and split nested logic into helper procs.
- Keep variable declarations at proc start.
- Add tests for every important public function.
- Keep repo coordination files under `valkyrie/`.
