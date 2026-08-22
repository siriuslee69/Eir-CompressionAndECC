# Eir Paper References

This folder stores open-access papers that informed the current algorithm scaffolding in Eir.

## Compression

- Definition of the Opus Audio Codec (RFC 6716)
  - Source: https://www.rfc-editor.org/rfc/rfc6716

- A High-Quality Speech and Audio Codec With Less Than 10 ms Delay
  - Source: https://doi.org/10.1109/TASL.2009.2029709

- Towards Practical Real-Time Neural Video Compression (DCVC-RT)
  - Source: https://arxiv.org/abs/2502.20762
  - Note: research direction only; a faithful implementation requires model weights and an inference runtime.

- DeepZip: Lossless Data Compression using Recurrent Neural Networks  
  - Source: https://arxiv.org/abs/1902.07514  
  - Local copy: `deepzip_1902.07514.pdf`

- DeepZip (earlier preprint)  
  - Source: https://arxiv.org/abs/1811.08162  
  - Local copy: `deepzip_1811.08162.pdf`

- L-LBVC: Long-Term Motion Estimation and Prediction for Learned Bi-Directional Video Compression  
  - Source: https://arxiv.org/abs/2504.02560  
  - Local copy: `llbvc_2504.02560.pdf`

- A New Diamond Search Algorithm for Fast Block-Matching Motion Estimation
  - Source: https://doi.org/10.1109/83.841531
  - Used by L-LBVC's low-complexity motion-search option.

## ECC / Parity-Check Decoding

- Sliding Window Random Linear Code FEC Schemes for FECFRAME (RFC 8681)
  - Source: https://www.rfc-editor.org/rfc/rfc8681
  - Eir uses a compact GF(256) packet format inspired by the RFC, not its interoperable wire format.

- Layered Normalized Min-Sum and Syndrome-Guided Bit Flipping Decoding of LDPC Codes  
  - Source: https://arxiv.org/abs/2510.01019  
  - Local copy: `ldpc_bitflip_2510.01019.pdf`

## Notes

- Papers are included as implementation references; Eir implementations are pragmatic simplified variants.
- Opus is delegated to its mature native implementation; Eir does not claim a new or bit-exact reimplementation.
- SIMD-Nexus supplies the vector byte XOR and unsigned byte-SAD primitives used by
  RLC repair accumulation and grayscale L-LBVC motion search. GF(256) coefficient
  expansion remains scalar because the current SIMD-Nexus API has no byte-field
  multiplication primitive.
- Keep citations updated when the implementation strategy changes.
