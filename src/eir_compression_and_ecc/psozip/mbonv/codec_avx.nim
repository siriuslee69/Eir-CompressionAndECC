## -----------------------------------------------------------
## MBOnvPSO Codec AVX <- AVX predictor/update encode/decode path
## -----------------------------------------------------------

{.passC: "-mavx2 -mstackrealign".}

import ../../level0/types
import ../../level1/compression_rle
import ./types
import ./codec_common
import simd_nexus/sequences/byte_streams
import nimsimd/avx2

proc loadMask32(r: var MbOnvRng, p: float64): M256i =
  ## r: mutable rng state.
  ## p: probability for each lane byte mask.
  var
    t: array[32, uint8]
    lane: int = 0
  while lane < 32:
    t[lane] = randomMaskByProb(r, p)
    lane = lane + 1
  result = mm256_loadu_si256(cast[pointer](unsafeAddr t[0]))

proc loadLerpMask32(r: var MbOnvRng, a: float64, b: float64,
    baseIndex: int, n: int): M256i =
  ## r: mutable rng state.
  ## a: start probability.
  ## b: stop probability.
  ## baseIndex: first logical byte index represented by this SIMD lane.
  ## n: total stream length.
  var
    t: array[32, uint8]
    lane: int = 0
    idx: int = 0
    p: float64 = 0.0
  while lane < 32:
    idx = baseIndex + lane
    if idx < n:
      p = lerpProb(a, b, idx, n)
    elif n > 0:
      p = lerpProb(a, b, n - 1, n)
    else:
      p = a
    t[lane] = randomMaskByProb(r, p)
    lane = lane + 1
  result = mm256_loadu_si256(cast[pointer](unsafeAddr t[0]))

proc advanceStateAvx(s: var MbOnvStateAvx, rawLane: M256i, laneIndex: int,
    n: int, cfg: MbOnvPsoConfig, r: var MbOnvRng) {.inline.} =
  ## s: mutable AVX predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  ## laneIndex: packed lane index in the byte stream.
  ## n: total stream length.
  ## cfg: MBOnvPSO update parameters.
  ## r: mutable rng state.
  var
    baseIndex: int = laneIndex * avxByteLaneWidth
    a1Mask: M256i = loadLerpMask32(r, cfg.alphaStart, cfg.alphaStop, baseIndex, n)
    a2Mask: M256i = loadMask32(r, cfg.alpha2)
    bMask: M256i = loadMask32(r, cfg.beta)
    w: M256i = mm256_or_si256(
      mm256_andnot_si256(a2Mask, s.p),
      mm256_and_si256(a2Mask, s.g)
    )
    v: M256i = mm256_or_si256(
      mm256_and_si256(a1Mask, s.x),
      mm256_andnot_si256(a1Mask, w)
    )
    allOnes: M256i = mm256_set1_epi8(-1'i8)
    notX: M256i = mm256_xor_si256(s.x, allOnes)
    rawBytes: array[32, uint8] = cast[array[32, uint8]](rawLane)
    gBytes: array[32, uint8] = cast[array[32, uint8]](s.g)
    lane: int = 0
    bit: int = 0
    bitMask: uint8 = 0'u8
    half: int = 0
  s.x = mm256_or_si256(
    mm256_and_si256(bMask, notX),
    mm256_andnot_si256(bMask, v)
  )
  s.p = rawLane
  while lane < 32:
    s.seen[lane] = s.seen[lane] + 1
    half = (s.seen[lane] + 1) div 2
    bit = 0
    while bit < 8:
      bitMask = uint8(1'u8 shl bit)
      if (rawBytes[lane] and bitMask) != 0'u8:
        s.ones[bit][lane] = s.ones[bit][lane] + 1
      if s.ones[bit][lane] >= half:
        gBytes[lane] = gBytes[lane] or bitMask
      else:
        gBytes[lane] = gBytes[lane] and (not bitMask)
      bit = bit + 1
    lane = lane + 1
  s.g = cast[M256i](gBytes)

proc buildMbOnvAdjustments*(bs: AvxByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): AvxByteStream =
  ## bs: packed AVX byte payload used to evolve predictor state.
  ## cfg: MBOnvPSO update parameters.
  var
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvStateAvx
    i: int = 0
  result.len = bs.len
  result.lanes = newSeq[M256i](bs.lanes.len)
  s.x = mm256_setzero_si256()
  s.p = mm256_setzero_si256()
  s.g = mm256_setzero_si256()
  while i < bs.lanes.len:
    result.lanes[i] = s.x
    advanceStateAvx(s, bs.lanes[i], i, bs.len, cfg, r)
    i = i + 1

proc encodeMbOnvPso*(bs: AvxByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: packed AVX byte stream to encode.
  ## cfg: MBOnvPSO update parameters.
  var
    adjustments: AvxByteStream = buildMbOnvAdjustments(bs, cfg)
    adjustedIndividual: AvxByteStream = xorByteStreams(bs, adjustments)
    packedAdjustedIndividual: ByteSeq = encodeRle(adjustedIndividual)
  result = packMbOnvPayloadPacked(cfg, bs.len, packedAdjustedIndividual)

proc decodeMbOnvPsoAvx*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload decoded using AVX packed state updates.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    outBs: ByteSeq = @[]
    targetLen: int = 0
    packed: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    localCfg: MbOnvPsoConfig = cfg
    adjustedStream: AvxByteStream
    outStream: AvxByteStream
    r: MbOnvRng
    s: MbOnvStateAvx
    i: int = 0
  if bs.len < mbOnvPsoHeaderLen:
    return (false, outBs, "mbonv payload too short")
  if not hasSignature(bs, mbOnvPsoSignature):
    return (false, outBs, "mbonv invalid signature")
  targetLen = int(readU64Le(bs, 4))
  localCfg.seed = readU64Le(bs, 12)
  packed = bs[mbOnvPsoHeaderLen .. ^1]
  decoded = decodeRle(packed)
  if not decoded.ok:
    return (false, outBs, "mbonv adjustedIndividual decode failed: " & decoded.err)
  if decoded.payload.len != targetLen:
    return (false, outBs, "mbonv adjustedIndividual length mismatch")
  adjustedStream = toAvxByteStream(decoded.payload)
  outStream.len = targetLen
  outStream.lanes = newSeq[M256i](adjustedStream.lanes.len)
  r = initRng(localCfg.seed)
  s.x = mm256_setzero_si256()
  s.p = mm256_setzero_si256()
  s.g = mm256_setzero_si256()
  while i < adjustedStream.lanes.len:
    outStream.lanes[i] = mm256_xor_si256(adjustedStream.lanes[i], s.x)
    advanceStateAvx(s, outStream.lanes[i], i, targetLen, localCfg, r)
    i = i + 1
  outBs = toByteSeq(outStream)
  result = (true, outBs, "")

