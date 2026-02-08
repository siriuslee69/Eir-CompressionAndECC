# Eir-CompressionAndECC

Lightweight compression and ECC helpers for Nim projects.

## What this repo provides
- RLE compression (`compRle`)
- Parity protection (`eccParity`) for low-cost corruption detection
- Hamming(12,8) (`eccHamming12_8`) for single-bit correction per byte
- A switchable pipeline API to compose compression + ECC

## Structure
- `src/eir_compression_and_ecc/level0/types.nim`: shared enums/results.
- `src/eir_compression_and_ecc/level1/compression_rle.nim`: RLE codec.
- `src/eir_compression_and_ecc/level1/ecc_parity.nim`: parity codec.
- `src/eir_compression_and_ecc/level1/ecc_hamming12_8.nim`: Hamming(12,8) codec.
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
```

## Run tests
```bash
nimble test
```

## Conventions (Quick)
- Keep modules layered and dependency-first.
- Keep functions short and split nested logic into helper procs.
- Keep variable declarations at proc start.
- Add tests for every important public function.
- Keep repo coordination files under `valkyrie/`.
