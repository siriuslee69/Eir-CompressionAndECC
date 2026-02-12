## -------------------------------------------------------------
## MBnvPSO Codec <- coordinator importing scalar/SSE/AVX backends
## -------------------------------------------------------------

import ./codec_common
import ./codec_scalar
import ./types
import ../../level0/types

const
  ## mbNvPsoSignature: payload signature tag for MBnvPSO packets.
  mbNvPsoSignature* : array[4, uint8] = codec_common.mbNvPsoSignature

proc packMbNvPayloadPacked*(cfg: MbNvPsoConfig, n: int, packedAdjustedIndividual: ByteSeq): ByteSeq =
  ## cfg: MBnvPSO config used during encoding.
  ## n: original payload length in bytes.
  ## packedAdjustedIndividual: pre-compressed adjusted stream.
  result = codec_common.packMbNvPayloadPacked(cfg, n, packedAdjustedIndividual)

proc packMbNvPayload*(cfg: MbNvPsoConfig, n: int, adjustedIndividual: ByteSeq): ByteSeq =
  ## cfg: MBnvPSO config used during encoding.
  ## n: original payload length in bytes.
  ## adjustedIndividual: adjustedIndividual stream before RLE packing.
  result = codec_common.packMbNvPayload(cfg, n, adjustedIndividual)

when defined(amd64) or defined(i386):
  import ./codec_sse
  when defined(eirEnableAvx2):
    import ./codec_avx

export codec_scalar
when defined(amd64) or defined(i386):
  export codec_sse
  when defined(eirEnableAvx2):
    export codec_avx
