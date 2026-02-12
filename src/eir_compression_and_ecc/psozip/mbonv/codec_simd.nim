## ------------------------------------------------------------------
## MBOnvPSO SIMD <- SSE2/AVX2 adjustedIndividual XOR for MBOnvPSO predictor path
## ------------------------------------------------------------------

import ../../level0/types
import ./types
import ./codec
when defined(amd64) or defined(i386):
  import nimsimd/sse2
  when defined(eirEnableAvx2):
    {.passC: "-mavx2".}
    import nimsimd/avx2

proc xorBytesSse2(a: ByteSeq, b: ByteSeq): ByteSeq =
  ## a: first input stream.
  ## b: second input stream.
  ## Returns `a xor b` using SSE2 lanes where available.
  var
    n: int = min(a.len, b.len)
    i: int = 0
  result = newSeq[uint8](n)
  when defined(amd64) or defined(i386):
    while i + 15 < n:
      mm_storeu_si128(
        cast[pointer](unsafeAddr result[i]),
        mm_xor_si128(
          mm_loadu_si128(cast[pointer](unsafeAddr a[i])),
          mm_loadu_si128(cast[pointer](unsafeAddr b[i]))
        )
      )
      i = i + 16
  while i < n:
    result[i] = a[i] xor b[i]
    i = i + 1

proc xorBytesAvx2(a: ByteSeq, b: ByteSeq): ByteSeq =
  ## a: first input stream.
  ## b: second input stream.
  ## Returns `a xor b` using AVX2 lanes when enabled.
  when (defined(amd64) or defined(i386)) and defined(eirEnableAvx2):
    var
      n: int = min(a.len, b.len)
      i: int = 0
    result = newSeq[uint8](n)
    while i + 31 < n:
      mm256_storeu_si256(
        cast[pointer](unsafeAddr result[i]),
        mm256_xor_si256(
          mm256_loadu_si256(cast[pointer](unsafeAddr a[i])),
          mm256_loadu_si256(cast[pointer](unsafeAddr b[i]))
        )
      )
      i = i + 32
    while i < n:
      result[i] = a[i] xor b[i]
      i = i + 1
  else:
    result = xorBytesSse2(a, b)

proc encodeMbOnvPsoWithBackend(bs: ByteSeq, cfg: MbOnvPsoConfig, useAvx2: bool): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOnvPSO update parameters.
  ## useAvx2: select AVX2 or SSE2 XOR adjustedIndividual backend.
  var
    adjustments: ByteSeq = buildMbOnvAdjustments(bs, cfg)
    adjustedIndividual: ByteSeq = @[]
  if useAvx2:
    adjustedIndividual = xorBytesAvx2(bs, adjustments)
  else:
    adjustedIndividual = xorBytesSse2(bs, adjustments)
  result = packMbOnvPayload(cfg, bs.len, adjustedIndividual)

proc encodeMbOnvPsoSse2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOnvPSO update parameters.
  result = encodeMbOnvPsoWithBackend(bs, cfg, false)

proc decodeMbOnvPsoSse2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  result = decodeMbOnvPso(bs, cfg)

proc encodeMbOnvPsoAvx2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOnvPSO update parameters.
  result = encodeMbOnvPsoWithBackend(bs, cfg, true)

proc decodeMbOnvPsoAvx2*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload.
  ## cfg: decode config template (seed is loaded from payload).
  result = decodeMbOnvPso(bs, cfg)

