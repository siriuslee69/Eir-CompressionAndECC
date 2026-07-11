## -----------------------------------------------------------------
## MBOPSO SIMD <- SSE2/AVX2 adjustedIndividual XOR for MBOPSO predictor pathway
## -----------------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types
import ./codec
when defined(amd64) or defined(i386):
  import simd_nexus/sequences/byte_streams

when not (defined(amd64) or defined(i386)):
  proc xorScalarLocal(a: ByteSeq, b: ByteSeq): ByteSeq =
    ## a: first scalar stream.
    ## b: second scalar stream.
    var
      n: int = min(a.len, b.len)
      i: int = 0
    result = newSeq[uint8](n)
    while i < n:
      result[i] = a[i] xor b[i]
      i = i + 1

proc encodeMbOPsoWithBackend(bs: ByteSeq, cfg: MbOPsoConfig, useAvx2: bool): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOPSO update parameters.
  ## useAvx2: select AVX2 or SSE2 packed-stream backend.
  var
    adjustments: ByteSeq = buildMbOAdjustments(bs, cfg)
    packedAdjustedIndividual: ByteSeq = @[]
  when defined(amd64) or defined(i386):
    if useAvx2:
      when defined(eirEnableAvx2):
        var
          rawStream: AvxByteStream = toAvxByteStream(bs)
          adjustmentStream: AvxByteStream = toAvxByteStream(adjustments)
          adjustedStream: AvxByteStream = xorByteStreams(rawStream, adjustmentStream)
        packedAdjustedIndividual = encodeRle(adjustedStream)
      else:
        var
          rawStream: SseByteStream = toSseByteStream(bs)
          adjustmentStream: SseByteStream = toSseByteStream(adjustments)
          adjustedStream: SseByteStream = xorByteStreams(rawStream, adjustmentStream)
        packedAdjustedIndividual = encodeRle(adjustedStream)
    else:
      var
        rawStream: SseByteStream = toSseByteStream(bs)
        adjustmentStream: SseByteStream = toSseByteStream(adjustments)
        adjustedStream: SseByteStream = xorByteStreams(rawStream, adjustmentStream)
      packedAdjustedIndividual = encodeRle(adjustedStream)
  else:
    packedAdjustedIndividual = encodeRle(xorScalarLocal(bs, adjustments))
  result = packMbOPayloadPacked(cfg, bs.len, packedAdjustedIndividual)

proc encodeMbOPsoSse2*(bs: ByteSeq,
    cfg: MbOPsoConfig = mbOPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOPSO update parameters.
  result = encodeMbOPsoWithBackend(bs, cfg, false)

proc decodeMbOPsoSse2*(bs: ByteSeq,
    cfg: MbOPsoConfig = mbOPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  result = decodeMbOPso(bs, cfg)

proc encodeMbOPsoAvx2*(bs: ByteSeq,
    cfg: MbOPsoConfig = mbOPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOPSO update parameters.
  result = encodeMbOPsoWithBackend(bs, cfg, true)

proc decodeMbOPsoAvx2*(bs: ByteSeq,
    cfg: MbOPsoConfig = mbOPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  result = decodeMbOPso(bs, cfg)

