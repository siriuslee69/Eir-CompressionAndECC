## -----------------------------------------------------------
## MBnvPSO Codec SSE <- SSE predictor/update encode/decode path
## -----------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types
import ./codec_common
import simd_nexus/sequences/byte_streams
import nimsimd/sse2

proc loadMask16(r: var MbNvRng, p: float64): M128i =
  ## r: mutable rng state.
  ## p: probability for each lane byte mask.
  var
    t: array[16, uint8]
    i: int = 0
  while i < 16:
    t[i] = randomMaskByProb(r, p)
    i = i + 1
  result = mm_loadu_si128(cast[pointer](unsafeAddr t[0]))

proc updateGlobalSse(s: var MbNvStateSse, rawLane: M128i) =
  ## s: mutable SSE predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  var
    rawBytes: array[16, uint8] = laneToBytes(rawLane)
    gBytes: array[16, uint8] = laneToBytes(s.g)
    lane: int = 0
    bit: int = 0
    bitMask: uint8 = 0'u8
    half: int = 0
  while lane < 16:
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
  s.g = mm_loadu_si128(cast[pointer](unsafeAddr gBytes[0]))

proc advanceStateSse(s: var MbNvStateSse, rawLane: M128i, cfg: MbNvPsoConfig, r: var MbNvRng) =
  ## s: mutable SSE predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  ## cfg: MBnvPSO update parameters.
  ## r: mutable rng state.
  let
    guideMask = loadMask16(r, cfg.alpha)
    inertiaMask = loadMask16(r, cfg.inertia)
    velocityMask = loadMask16(r, cfg.gamma)
    mutationMask = loadMask16(r, cfg.beta)
    guide = mm_or_si128(
      mm_and_si128(guideMask, s.p),
      mm_andnot_si128(guideMask, s.g)
    )
    drift = mm_xor_si128(guide, s.x)
    nextVelocity = mm_or_si128(
      mm_and_si128(inertiaMask, s.v),
      mm_andnot_si128(inertiaMask, drift)
    )
    candidate = mm_or_si128(
      mm_and_si128(velocityMask, mm_xor_si128(s.x, nextVelocity)),
      mm_andnot_si128(velocityMask, guide)
    )
    allOnes = mm_set1_epi8(-1'i8)
    notX = mm_xor_si128(s.x, allOnes)
  s.x = mm_or_si128(
    mm_and_si128(mutationMask, notX),
    mm_andnot_si128(mutationMask, candidate)
  )
  s.v = nextVelocity
  s.p = rawLane
  updateGlobalSse(s, rawLane)

proc buildMbNvAdjustments*(bs: SseByteStream,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): SseByteStream =
  ## bs: packed SSE byte payload used to evolve predictor state.
  ## cfg: MBnvPSO update parameters.
  var
    r: MbNvRng = initRng(cfg.seed)
    s: MbNvStateSse
    i: int = 0
  result.len = bs.len
  result.lanes = newSeq[M128i](bs.lanes.len)
  s.x = mm_setzero_si128()
  s.p = mm_setzero_si128()
  s.g = mm_setzero_si128()
  s.v = mm_setzero_si128()
  while i < bs.lanes.len:
    result.lanes[i] = s.x
    advanceStateSse(s, bs.lanes[i], cfg, r)
    i = i + 1

proc encodeMbNvPso*(bs: SseByteStream,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): ByteSeq =
  ## bs: packed SSE byte stream to encode.
  ## cfg: MBnvPSO update parameters.
  var
    adjustments: SseByteStream = buildMbNvAdjustments(bs, cfg)
    adjustedIndividual: SseByteStream = xorByteStreams(bs, adjustments)
    packedAdjustedIndividual: ByteSeq = encodeRle(adjustedIndividual)
  result = packMbNvPayloadPacked(cfg, bs.len, packedAdjustedIndividual)

proc decodeMbNvPsoSse*(bs: ByteSeq,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBnvPSO payload decoded using SSE packed state updates.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    outBs: ByteSeq = @[]
    targetLen: int = 0
    packed: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    localCfg: MbNvPsoConfig = cfg
    adjustedStream: SseByteStream
    outStream: SseByteStream
    r: MbNvRng
    s: MbNvStateSse
    i: int = 0
  if bs.len < mbNvPsoHeaderLen:
    return (false, outBs, "mbnv payload too short")
  if not hasSignature(bs, mbNvPsoSignature):
    return (false, outBs, "mbnv invalid signature")
  targetLen = int(readU64Le(bs, 4))
  localCfg.seed = readU64Le(bs, 12)
  packed = bs[mbNvPsoHeaderLen .. ^1]
  decoded = decodeRle(packed)
  if not decoded.ok:
    return (false, outBs, "mbnv adjustedIndividual decode failed: " & decoded.err)
  if decoded.payload.len != targetLen:
    return (false, outBs, "mbnv adjustedIndividual length mismatch")
  adjustedStream = toSseByteStream(decoded.payload)
  outStream.len = targetLen
  outStream.lanes = newSeq[M128i](adjustedStream.lanes.len)
  r = initRng(localCfg.seed)
  s.x = mm_setzero_si128()
  s.p = mm_setzero_si128()
  s.g = mm_setzero_si128()
  s.v = mm_setzero_si128()
  while i < adjustedStream.lanes.len:
    outStream.lanes[i] = mm_xor_si128(adjustedStream.lanes[i], s.x)
    advanceStateSse(s, outStream.lanes[i], localCfg, r)
    i = i + 1
  outBs = toByteSeq(outStream)
  result = (true, outBs, "")

