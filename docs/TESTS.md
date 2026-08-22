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
| Erasure tests | Any k of k+m shards rebuild; k-1 is refused, not guessed |
| Property tests | Edge sizes and complete byte/bit domains |
| SIMD tests | Same format and result as scalar paths |

Reed-Solomon is checked exhaustively over loss patterns rather than by
sampling: `test_reed_solomon.nim` walks **every** pair of losses in a 4+2
group, then all-data-lost and all-parity-lost in a 3+3 group, and asserts
that one loss past the parity budget reports an error instead of returning
plausible-looking wrong bytes.
| Pipeline tests | Correct compression-then-ECC reversal |

Optional native-library checks require `nimble buildThirdParty`, followed by
the compiler defines documented in the README. Release validation should run
both the default suite and native LZ4/Zstd variants.
