## -----------------------------------------------------------
## MBOnvPSO Codec SSE <- SSE predictor/update encode/decode path
## -----------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types
import ./codec_common
import simd_nexus/sequences/byte_streams
import nimsimd/sse2

proc loadMask16(r: var MbOnvRng, p: float64): M128i {.inline.} =
  ## r: mutable rng state.
  ## p: probability for each lane byte mask.
  var
    t: array[16, uint8]
    threshold: uint8 = probToThreshold(p)
    lane: int = 0
  while lane < 16:
    t[lane] = randomMaskByThreshold(r, threshold)
    lane = lane + 1
  result = mm_loadu_si128(cast[pointer](unsafeAddr t[0]))

proc loadLerpMask16(r: var MbOnvRng, a: float64, b: float64,
    baseIndex: int, n: int): M128i {.inline.} =
  ## r: mutable rng state.
  ## a: start probability.
  ## b: stop probability.
  ## baseIndex: first logical byte index represented by this SIMD lane.
  ## n: total stream length.
  var
    t: array[16, uint8]
    lane: int = 0
    idx: int = 0
    p: float64 = 0.0
  while lane < 16:
    idx = baseIndex + lane
    if idx < n:
      p = lerpProb(a, b, idx, n)
    elif n > 0:
      p = lerpProb(a, b, n - 1, n)
    else:
      p = a
    t[lane] = randomMaskByProb(r, p)
    lane = lane + 1
  result = mm_loadu_si128(cast[pointer](unsafeAddr t[0]))

proc updateGlobalSse(s: var MbOnvStateSse, rawLane: M128i) {.inline.} =
  ## s: mutable SSE predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  var
    rawBytes: array[16, uint8] = laneToBytes(rawLane)
    bitPresenceRows: array[16, ptr array[8, uint8]]
    gBytes: array[16, uint8]
    half: array[16, uint16]
    lane: int = 0
    bit: int = 0
  lane = 0
  while lane < 16:
    bitPresenceRows[lane] = unsafeAddr mbOnvBitPresenceLut[int(rawBytes[lane])]
    lane = lane + 1
  lane = 0
  while lane < 16:
    s.seen[lane] = s.seen[lane] + 1'u16
    half[lane] = (s.seen[lane] + 1'u16) div 2'u16
    gBytes[lane] = 0'u8
    lane = lane + 1
  bit = 0
  while bit < 8:
    lane = 0
    while lane < 16:
      var includeBit: uint8 = 0'u8
      s.ones[bit][lane] = s.ones[bit][lane] + uint16(bitPresenceRows[lane][][bit])
      includeBit = uint8(ord(s.ones[bit][lane] >= half[lane]))
      gBytes[lane] = gBytes[lane] or (includeBit * mbOnvBitMaskLut[bit])
      lane = lane + 1
    bit = bit + 1
  s.g = mm_loadu_si128(cast[pointer](unsafeAddr gBytes[0]))

proc advanceStateSse(s: var MbOnvStateSse, rawLane: M128i, laneIndex: int,
    n: int, cfg: MbOnvPsoConfig, r: var MbOnvRng) =
  ## s: mutable SSE predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  ## laneIndex: packed lane index in the byte stream.
  ## n: total stream length.
  ## cfg: MBOnvPSO update parameters.
  ## r: mutable rng state.
  let
    baseIndex = laneIndex * sseByteLaneWidth
    a1Mask = loadLerpMask16(r, cfg.alphaStart, cfg.alphaStop, baseIndex, n)
    a2Mask = loadMask16(r, cfg.alpha2)
    bMask = loadMask16(r, cfg.beta)
    w = mm_or_si128(
      mm_andnot_si128(a2Mask, s.p),
      mm_and_si128(a2Mask, s.g)
    )
    v = mm_or_si128(
      mm_and_si128(a1Mask, s.x),
      mm_andnot_si128(a1Mask, w)
    )
    allOnes = mm_set1_epi8(-1'i8)
    notX = mm_xor_si128(s.x, allOnes)
  s.x = mm_or_si128(
    mm_and_si128(bMask, notX),
    mm_andnot_si128(bMask, v)
  )
  s.p = rawLane
  updateGlobalSse(s, rawLane)

proc buildMbOnvAdjustments*(bs: SseByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): SseByteStream =
  ## bs: packed SSE byte payload used to evolve predictor state.
  ## cfg: MBOnvPSO update parameters.
  var
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvStateSse
    i: int = 0
  result.len = bs.len
  result.lanes = newSeq[M128i](bs.lanes.len)
  s.x = mm_setzero_si128()
  s.p = mm_setzero_si128()
  s.g = mm_setzero_si128()
  while i < bs.lanes.len:
    result.lanes[i] = s.x
    advanceStateSse(s, bs.lanes[i], i, bs.len, cfg, r)
    i = i + 1

proc encodeMbOnvPso*(bs: SseByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: packed SSE byte stream to encode.
  ## cfg: MBOnvPSO update parameters.
  var
    adjustments: SseByteStream = buildMbOnvAdjustments(bs, cfg)
    adjustedIndividual: SseByteStream = xorByteStreams(bs, adjustments)
    packedAdjustedIndividual: ByteSeq = encodeRle(adjustedIndividual)
  result = packMbOnvPayloadPacked(cfg, bs.len, packedAdjustedIndividual)

proc decodeMbOnvPsoSse*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload decoded using SSE packed state updates.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    outBs: ByteSeq = @[]
    targetLen: int = 0
    packed: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    localCfg: MbOnvPsoConfig = cfg
    adjustedStream: SseByteStream
    outStream: SseByteStream
    r: MbOnvRng
    s: MbOnvStateSse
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
  adjustedStream = toSseByteStream(decoded.payload)
  outStream.len = targetLen
  outStream.lanes = newSeq[M128i](adjustedStream.lanes.len)
  r = initRng(localCfg.seed)
  s.x = mm_setzero_si128()
  s.p = mm_setzero_si128()
  s.g = mm_setzero_si128()
  while i < adjustedStream.lanes.len:
    outStream.lanes[i] = mm_xor_si128(adjustedStream.lanes[i], s.x)
    advanceStateSse(s, outStream.lanes[i], i, targetLen, localCfg, r)
    i = i + 1
  outBs = toByteSeq(outStream)
  result = (true, outBs, "")
