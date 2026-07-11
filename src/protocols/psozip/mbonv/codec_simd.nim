## -------------------------------------------------------------------
## MBOnvPSO SIMD <- SSE2/AVX2 end-to-end wrappers over stream overloads
## -------------------------------------------------------------------

import ../../level0/types
import ./types
import ./codec
when defined(amd64) or defined(i386):
  import simd_nexus/sequences/byte_streams

proc encodeMbOnvPsoSse2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOnvPSO update parameters.
  when defined(amd64) or defined(i386):
    result = encodeMbOnvPso(toSseByteStream(bs), cfg)
  else:
    result = encodeMbOnvPso(bs, cfg)

proc encodeMbOnvPsoSse2Signed*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode with signed-balance SSE2 backend.
  ## cfg: MBOnvPSO update parameters.
  when defined(amd64) or defined(i386):
    result = encodeMbOnvPsoSigned(toSseByteStream(bs), cfg)
  else:
    result = encodeMbOnvPso(bs, cfg)

proc decodeMbOnvPsoSse2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  when defined(amd64) or defined(i386):
    result = decodeMbOnvPso(bs, cfg)
  else:
    result = decodeMbOnvPso(bs, cfg)

proc decodeMbOnvPsoSse2Signed*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  result = decodeMbOnvPso(bs, cfg)

proc encodeMbOnvPsoAvx2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOnvPSO update parameters.
  when defined(amd64) or defined(i386):
    ## Keep AVX2 wrapper on the stable SSE2 packed backend.
    ## A dedicated AVX2 core exists, but remains experimental.
    result = encodeMbOnvPsoSseBackend(toSseByteStream(bs), mbOnvBackendAvx2Wrapper, cfg)
  else:
    result = encodeMbOnvPso(bs, cfg)

proc decodeMbOnvPsoAvx2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  when defined(amd64) or defined(i386):
    result = decodeMbOnvPso(bs, cfg)
  else:
    result = decodeMbOnvPso(bs, cfg)
