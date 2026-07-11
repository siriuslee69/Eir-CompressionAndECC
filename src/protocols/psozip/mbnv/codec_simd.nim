## ----------------------------------------------------------------
## MBnvPSO SIMD <- SSE2/AVX2 adjustedIndividual XOR for MBnvPSO predictor path
## ----------------------------------------------------------------

import ../../level0/types
import ./types
import ./codec

proc encodeMbNvPsoSse2*(bs: ByteSeq,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBnvPSO update parameters.
  result = encodeMbNvPso(bs, cfg)

proc decodeMbNvPsoSse2*(bs: ByteSeq,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBnvPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  result = decodeMbNvPso(bs, cfg)

proc encodeMbNvPsoAvx2*(bs: ByteSeq,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBnvPSO update parameters.
  result = encodeMbNvPso(bs, cfg)

proc decodeMbNvPsoAvx2*(bs: ByteSeq,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBnvPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  result = decodeMbNvPso(bs, cfg)

