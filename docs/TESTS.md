# Test strategy

The default command is:

```bash
nimble test
```

It checks known examples, malformed inputs, empty and boundary-sized payloads,
all 256 byte values, scalar/SIMD agreement, pipeline composition, and every
single-bit position in the Hamming and LDPC codewords.

```text
source bytes -> encode -> optional corruption -> decode -> compare
                    |                            |
                    +---- malformed input -------+
                              must fail safely
```

| Test group | Main guarantee |
|---|---|
| Compression tests | Exact byte-for-byte roundtrip |
| ECC tests | Detection/correction within the stated profile |
| Property tests | Edge sizes and complete byte/bit domains |
| SIMD tests | Same format and result as scalar paths |
| Pipeline tests | Correct compression-then-ECC reversal |

Optional native-library checks require `nimble buildThirdParty`, followed by
the compiler defines documented in the README. Release validation should run
both the default suite and native LZ4/Zstd variants.
