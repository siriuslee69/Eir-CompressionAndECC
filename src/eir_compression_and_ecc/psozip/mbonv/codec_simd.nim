## -------------------------------------------------------------------
## MBOnvPSO SIMD <- SSE2/AVX2 end-to-end wrappers over stream overloads
## -------------------------------------------------------------------

import ../../level0/types
import ./types
import ./codec

proc encodeMbOnvPsoSse2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOnvPSO update parameters.
  ## NOTE: keep scalar path for byte-identical parity across scalar/SSE wrappers.
  ## The packed SSE overload remains available via `encodeMbOnvPso(SseByteStream)`.
  result = encodeMbOnvPso(bs, cfg)

proc decodeMbOnvPsoSse2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  ## NOTE: mirror scalar encode wrapper behavior for deterministic parity.
  result = decodeMbOnvPso(bs, cfg)

proc encodeMbOnvPsoAvx2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOnvPSO update parameters.
  ## NOTE: AVX2 wrapper intentionally follows the SSE2 wrapper route.
  ## This keeps the documented wrapper-level parity contract.
  result = encodeMbOnvPsoSse2(bs, cfg)

proc decodeMbOnvPsoAvx2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  ## NOTE: Mirrors encode wrapper routing for deterministic parity.
  result = decodeMbOnvPsoSse2(bs, cfg)
