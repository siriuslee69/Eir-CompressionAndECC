# Benchmarks

Benchmarks are separate from correctness tests because timing varies by CPU,
compiler, power state, and background load.

```bash
nimble benchPsoSigma
nimble benchPsoSigmaAvx2
```

```text
fixed input -> warmup -> repeated encode -> elapsed ticks -> comparison table
```

Record at least the following when publishing results:

| Field | Example |
|---|---|
| CPU and architecture | x86_64, model name |
| OS | NixOS or Windows 11 |
| Nim version | `nim --version` |
| Build mode | `-d:release`, AVX2 on/off |
| Input | size and content class |
| Metric | time, throughput, encoded size |

Do not treat a single timing run as a regression. Repeat on an otherwise idle
machine and compare medians using the same input and toolchain.
