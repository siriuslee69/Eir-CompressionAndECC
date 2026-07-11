## ---------------------------------------------
## Eir Types <- shared enums and result objects
## ---------------------------------------------

type
  ## ByteSeq: generic byte buffer.
  ByteSeq* = seq[uint8]

  ## CompressionAlgorithm: supported compression backends.
  CompressionAlgorithm* = enum
    compNone,
    compRle,
    compLz4,
    compZstd,
    compDeepZip,
    compGpZip,
    compDeepZipSse2,
    compDeepZipAvx2,
    compGpZipSse2,
    compGpZipAvx2

  ## EccAlgorithm: supported ECC backends.
  EccAlgorithm* = enum
    eccNone,
    eccParity,
    eccHamming12_8,
    eccLdpcBitFlip,
    eccLdpcBitFlipSse2,
    eccLdpcBitFlipAvx2

  ## EccDecodeReport: ECC decode output details.
  ## ok: decode status.
  ## payload: decoded bytes.
  ## correctedBits: number of corrected bits.
  ## err: error string when decode fails.
  EccDecodeReport* = object
    ok*: bool
    payload*: ByteSeq
    correctedBits*: int
    err*: string

  ## PipelineDecodeReport: full pipeline decode output.
  ## ok: decode status.
  ## payload: restored plaintext bytes.
  ## correctedBits: propagated ECC correction count.
  ## err: error string on failure.
  PipelineDecodeReport* = object
    ok*: bool
    payload*: ByteSeq
    correctedBits*: int
    err*: string
