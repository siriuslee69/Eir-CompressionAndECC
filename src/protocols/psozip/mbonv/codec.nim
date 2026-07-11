## -------------------------------------------------------------
## MBOnvPSO Codec <- coordinator importing scalar/SSE/AVX backends
## -------------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types
import ./codec_common
import ./codec_scalar

when defined(amd64) or defined(i386):
  import ./codec_sse
  when defined(eirEnableAvx2):
    import ./codec_avx

export codec_common
export codec_scalar
when defined(amd64) or defined(i386):
  export codec_sse
  when defined(eirEnableAvx2):
    export codec_avx

proc decodeMbOnvPso*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload for any supported backend.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    header = parseMbOnvHeader(bs)
    localCfg: MbOnvPsoConfig = cfg
  if not header.ok:
    return (false, @[], header.err)
  localCfg.seed = header.seed
  if header.backendId == mbOnvBackendAvx2:
    when defined(eirEnableAvx2):
      return decodeMbOnvPsoAvx(bs, localCfg)
    else:
      return (false, @[], "mbonv backend requires avx2 decode")
  var
    packedAdjustedIndividual: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
  if bs.len > mbOnvPsoHeaderLen:
    packedAdjustedIndividual = bs[mbOnvPsoHeaderLen .. ^1]
  decoded = decodeRle(packedAdjustedIndividual)
  if not decoded.ok:
    return (false, @[], "mbonv adjustedIndividual decode failed: " & decoded.err)
  if header.backendId == mbOnvBackendScalar:
    return decodeMbOnvAdjustedScalar(decoded.payload, header.targetLen, localCfg)
  if header.backendId == mbOnvBackendSse2 or
      header.backendId == mbOnvBackendAvx2Wrapper or
      header.backendId == mbOnvBackendSse2Signed:
    when defined(amd64) or defined(i386):
      if header.backendId == mbOnvBackendSse2Signed:
        return decodeMbOnvAdjustedSseSigned(decoded.payload, header.targetLen, localCfg)
      return decodeMbOnvAdjustedSse(decoded.payload, header.targetLen, localCfg)
    else:
      return (false, @[], "mbonv backend requires x86 sse2 decode")
  result = (false, @[], "mbonv unknown backend id")
