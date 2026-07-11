# Code layout

Eir keeps shared data types below algorithms and orchestration above them.

```text
src/eir_compression_and_ecc.nim       public re-exports
                 |
                 v
src/protocols/level2/                 compression + ECC pipeline
                 |
        +--------+--------+
        v                 v
src/protocols/level1/   named codec families/
RLE, LZ4, Zstd, ECC     DeepZip, GP-Zip, PSOZip, L-LBVC
        |                 |
        +--------+--------+
                 v
src/protocols/level0/types.nim        shared byte/result types
```

Public callers should import only `eir_compression_and_ecc`. Scalar and SIMD
implementations must emit compatible payloads unless a format header explicitly
identifies a backend.

| Area | Responsibility | May depend on |
|---|---|---|
| `level0` | Shared types | Nim standard library |
| `level1` | Small independent codecs | `level0`, external codec library |
| codec family | One named algorithm and variants | `level0`, `level1` helpers |
| `level2` | Compose codecs | Lower levels and codec families |
| root module | Stable public exports | Protocol modules |
