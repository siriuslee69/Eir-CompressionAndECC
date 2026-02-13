## -----------------------------------------------------------
## MBOnvPSO Codec SSE <- SSE predictor/update encode/decode path
## -----------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types
import ./codec_common
import simd_nexus/sequences/byte_streams
import nimsimd/sse2

when defined(eirTraceSseBackend):
  var
    didTraceMbOnvBuildSse {.global.}: bool = false
    didTraceMbOnvEncodeSse {.global.}: bool = false

var
  mbOnvSseBitMasks {.global.}: array[8, M128i]
  mbOnvSseBitMasksReady {.global.}: bool = false

proc initMbOnvSseBitMasks() =
  ## Initializes cached SIMD bit masks used in MBOnv guide updates.
  var
    bit: int = 0
  if mbOnvSseBitMasksReady:
    return
  while bit < 8:
    mbOnvSseBitMasks[bit] = mm_set1_epi8(uint8(1'u8 shl bit))
    bit = bit + 1
  mbOnvSseBitMasksReady = true

proc randomMaskByThresholdSse(r: var MbOnvRng, t: uint8): uint8 {.inline.} =
  ## r: mutable rng state.
  ## t: lane threshold where sampled byte <= t sets the bit.
  var
    samplePack: uint64 = 0'u64
    bit: int = 0
    laneSample: uint8 = 0'u8
    m: uint8 = 0'u8
  if t == 0'u8:
    return 0'u8
  if t == 255'u8:
    return 255'u8
  samplePack = nextU64(r)
  while bit < 8:
    laneSample = uint8((samplePack shr (bit * 8)) and 0xff'u64)
    if laneSample <= t:
      m = m or uint8(1'u8 shl bit)
    bit = bit + 1
  result = m

proc loadMask16(r: var MbOnvRng, threshold: uint8): M128i {.inline.} =
  ## r: mutable rng state.
  ## threshold: lane threshold for each mask byte.
  var
    t: array[16, uint8]
    lane: int = 0
  while lane < 16:
    t[lane] = randomMaskByThresholdSse(r, threshold)
    lane = lane + 1
  result = mm_loadu_si128(cast[pointer](unsafeAddr t[0]))

proc loadAlphaMask16(r: var MbOnvRng, alphaThresholds: openArray[uint8],
    baseIndex: int): M128i {.inline.} =
  ## r: mutable rng state.
  ## alphaThresholds: per-byte alpha1 thresholds.
  ## baseIndex: first logical byte index represented by this SIMD lane.
  var
    t: array[16, uint8]
    lane: int = 0
    idx: int = 0
    threshold: uint8 = 0'u8
  while lane < 16:
    idx = baseIndex + lane
    if idx < alphaThresholds.len:
      threshold = alphaThresholds[idx]
    elif alphaThresholds.len > 0:
      threshold = alphaThresholds[alphaThresholds.len - 1]
    else:
      threshold = 0'u8
    t[lane] = randomMaskByThresholdSse(r, threshold)
    lane = lane + 1
  result = mm_loadu_si128(cast[pointer](unsafeAddr t[0]))

proc cmpgeEpu8(a: M128i, b: M128i): M128i {.inline.} =
  ## a: left unsigned byte vector.
  ## b: right unsigned byte vector.
  ## Returns 0xff lanes where a >= b, 0x00 otherwise.
  let
    signBias = mm_set1_epi8(-128'i8)
    aBiased = mm_xor_si128(a, signBias)
    bBiased = mm_xor_si128(b, signBias)
  result = mm_or_si128(
    mm_cmpgt_epi8(aBiased, bBiased),
    mm_cmpeq_epi8(aBiased, bBiased)
  )

proc updateGlobalSse(s: var MbOnvStateSse, rawLane: M128i) {.inline.} =
  ## s: mutable SSE predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  var
    bit: int = 0
    nextGlobalGuide: M128i = mm_setzero_si128()
  let
    oneMask = mm_set1_epi8(1'u8)
  s.denominator = s.denominator + 1'u8
  let
    halfMask = mm_set1_epi8(uint8((uint16(s.denominator) + 1'u16) shr 1))
  while bit < 8:
    let
      bitMask = mbOnvSseBitMasks[bit]
      isOneMask = mm_cmpeq_epi8(mm_and_si128(rawLane, bitMask), bitMask)
      increment = mm_and_si128(isOneMask, oneMask)
      numerator = mm_adds_epu8(s.numerator[bit], increment)
      includeBitMask = cmpgeEpu8(numerator, halfMask)
    s.numerator[bit] = numerator
    nextGlobalGuide = mm_or_si128(
      nextGlobalGuide,
      mm_and_si128(includeBitMask, bitMask)
    )
    bit = bit + 1
  s.g = nextGlobalGuide
  if s.denominator == 255'u8:
    let zeroMask = mm_setzero_si128()
    bit = 0
    while bit < 8:
      s.numerator[bit] = mm_avg_epu8(s.numerator[bit], zeroMask)
      bit = bit + 1
    s.denominator = uint8((uint16(s.denominator) + 1'u16) shr 1)

proc updateGlobalSseSigned(s: var MbOnvStateSse, rawLane: M128i) {.inline.} =
  ## s: mutable SSE predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  ## Uses signed saturating balances in [-128, 127] (int8 lane domain).
  var
    bit: int = 0
    nextGlobalGuide: M128i = mm_setzero_si128()
  let
    oneMask = mm_set1_epi8(1'i8)
    zeroMask = mm_setzero_si128()
  while bit < 8:
    let
      bitMask = mbOnvSseBitMasks[bit]
      isOneMask = mm_cmpeq_epi8(mm_and_si128(rawLane, bitMask), bitMask)
      plusOne = mm_and_si128(isOneMask, oneMask)
      minusOne = mm_andnot_si128(isOneMask, oneMask)
      delta = mm_sub_epi8(plusOne, minusOne)
      nextBalance = mm_adds_epi8(s.numerator[bit], delta)
      keepBitMask = mm_or_si128(
        mm_cmpgt_epi8(nextBalance, zeroMask),
        mm_cmpeq_epi8(nextBalance, zeroMask)
      )
    s.numerator[bit] = nextBalance
    nextGlobalGuide = mm_or_si128(
      nextGlobalGuide,
      mm_and_si128(keepBitMask, bitMask)
    )
    bit = bit + 1
  s.g = nextGlobalGuide

proc advanceStateSse(s: var MbOnvStateSse, rawLane: M128i, laneIndex: int,
    alphaThresholds: openArray[uint8], alpha2Threshold: uint8,
    betaThreshold: uint8, r: var MbOnvRng) =
  ## s: mutable SSE predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  ## laneIndex: packed lane index in the byte stream.
  ## alphaThresholds: per-byte alpha1 thresholds.
  ## alpha2Threshold: fixed alpha2 threshold for whole stream.
  ## betaThreshold: fixed beta threshold for whole stream.
  ## r: mutable rng state.
  let
    baseIndex = laneIndex * sseByteLaneWidth
    a1Mask = loadAlphaMask16(r, alphaThresholds, baseIndex)
    a2Mask = loadMask16(r, alpha2Threshold)
    bMask = loadMask16(r, betaThreshold)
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

proc advanceStateSseSigned(s: var MbOnvStateSse, rawLane: M128i, laneIndex: int,
    alphaThresholds: openArray[uint8], alpha2Threshold: uint8,
    betaThreshold: uint8, r: var MbOnvRng) =
  ## s: mutable SSE predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  ## laneIndex: packed lane index in the byte stream.
  ## alphaThresholds: per-byte alpha1 thresholds.
  ## alpha2Threshold: fixed alpha2 threshold for whole stream.
  ## betaThreshold: fixed beta threshold for whole stream.
  ## r: mutable rng state.
  let
    baseIndex = laneIndex * sseByteLaneWidth
    a1Mask = loadAlphaMask16(r, alphaThresholds, baseIndex)
    a2Mask = loadMask16(r, alpha2Threshold)
    bMask = loadMask16(r, betaThreshold)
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
  updateGlobalSseSigned(s, rawLane)

proc buildMbOnvAdjustmentsInto*(bs: SseByteStream, outBs: var SseByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig) =
  ## bs: packed SSE byte payload used to evolve predictor state.
  ## outBs: caller-owned output stream for generated adjustments.
  ## cfg: MBOnvPSO update parameters.
  when defined(eirTraceSseBackend):
    if not didTraceMbOnvBuildSse:
      didTraceMbOnvBuildSse = true
      echo "[mbonv:sse] buildMbOnvAdjustments(SseByteStream) active"
  var
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvStateSse
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, bs.len)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
  initMbOnvSseBitMasks()
  outBs.len = bs.len
  outBs.lanes = newSeq[M128i](bs.lanes.len)
  s.x = mm_setzero_si128()
  s.p = mm_setzero_si128()
  s.g = mm_setzero_si128()
  while i < bs.lanes.len:
    outBs.lanes[i] = s.x
    advanceStateSse(
      s,
      bs.lanes[i],
      i,
      alphaThresholds,
      alpha2Threshold,
      betaThreshold,
      r
    )
    i = i + 1

proc buildMbOnvAdjustments*(bs: SseByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): SseByteStream =
  ## bs: packed SSE byte payload used to evolve predictor state.
  ## cfg: MBOnvPSO update parameters.
  result = SseByteStream(lanes: @[], len: 0)
  buildMbOnvAdjustmentsInto(bs, result, cfg)

proc buildMbOnvAdjustmentsSignedInto*(bs: SseByteStream, outBs: var SseByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig) =
  ## bs: packed SSE byte payload used to evolve signed-balance state.
  ## outBs: caller-owned output stream for generated adjustments.
  ## cfg: MBOnvPSO update parameters.
  var
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvStateSse
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, bs.len)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
  initMbOnvSseBitMasks()
  outBs.len = bs.len
  outBs.lanes = newSeq[M128i](bs.lanes.len)
  s.x = mm_setzero_si128()
  s.p = mm_setzero_si128()
  s.g = mm_setzero_si128()
  while i < bs.lanes.len:
    outBs.lanes[i] = s.x
    advanceStateSseSigned(
      s,
      bs.lanes[i],
      i,
      alphaThresholds,
      alpha2Threshold,
      betaThreshold,
      r
    )
    i = i + 1

proc buildMbOnvAdjustmentsSigned*(bs: SseByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): SseByteStream =
  ## bs: packed SSE byte payload used to evolve signed-balance state.
  ## cfg: MBOnvPSO update parameters.
  result = SseByteStream(lanes: @[], len: 0)
  buildMbOnvAdjustmentsSignedInto(bs, result, cfg)

proc appendU32LeSse(bs: var ByteSeq, v: uint32) =
  ## bs: output rle payload buffer.
  ## v: little-endian uint32 value.
  bs.add(uint8(v and 0xff'u32))
  bs.add(uint8((v shr 8) and 0xff'u32))
  bs.add(uint8((v shr 16) and 0xff'u32))
  bs.add(uint8((v shr 24) and 0xff'u32))

proc appendRunSse(rle: var ByteSeq, runLen: int, runByte: uint8) {.inline.} =
  ## rle: output rle payload buffer.
  ## runLen: run length in [1, 255].
  ## runByte: run byte value.
  rle.add(uint8(runLen))
  rle.add(runByte)

proc packAdjustedIndividualSse*(bs: SseByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: raw source stream transformed and RLE-packed in one pass.
  ## cfg: MBOnvPSO update parameters.
  var
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvStateSse
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, bs.len)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
    laneBase: int = 0
    valid: int = 0
    j: int = 0
    adjustedLaneBytes: array[sseByteLaneWidth, uint8]
    runByte: uint8 = 0'u8
    runLen: int = 0
    hasRun: bool = false
    adjustedIndividual: uint8 = 0'u8
  initMbOnvSseBitMasks()
  result = @[]
  appendU32LeSse(result, uint32(bs.len))
  s.x = mm_setzero_si128()
  s.p = mm_setzero_si128()
  s.g = mm_setzero_si128()
  while i < bs.lanes.len:
    adjustedLaneBytes = laneToBytes(mm_xor_si128(bs.lanes[i], s.x))
    advanceStateSse(
      s,
      bs.lanes[i],
      i,
      alphaThresholds,
      alpha2Threshold,
      betaThreshold,
      r
    )
    laneBase = i * sseByteLaneWidth
    valid = sseByteLaneWidth
    if laneBase + valid > bs.len:
      valid = bs.len - laneBase
    j = 0
    while j < valid:
      adjustedIndividual = adjustedLaneBytes[j]
      if not hasRun:
        hasRun = true
        runByte = adjustedIndividual
        runLen = 1
      elif adjustedIndividual == runByte and runLen < 255:
        runLen = runLen + 1
      else:
        appendRunSse(result, runLen, runByte)
        runByte = adjustedIndividual
        runLen = 1
      j = j + 1
    i = i + 1
  if hasRun:
    appendRunSse(result, runLen, runByte)

proc packAdjustedIndividualSseSigned*(bs: SseByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: raw source stream transformed with signed guide and RLE-packed.
  ## cfg: MBOnvPSO update parameters.
  var
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvStateSse
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, bs.len)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
    laneBase: int = 0
    valid: int = 0
    j: int = 0
    adjustedLaneBytes: array[sseByteLaneWidth, uint8]
    runByte: uint8 = 0'u8
    runLen: int = 0
    hasRun: bool = false
    adjustedIndividual: uint8 = 0'u8
  initMbOnvSseBitMasks()
  result = @[]
  appendU32LeSse(result, uint32(bs.len))
  s.x = mm_setzero_si128()
  s.p = mm_setzero_si128()
  s.g = mm_setzero_si128()
  while i < bs.lanes.len:
    adjustedLaneBytes = laneToBytes(mm_xor_si128(bs.lanes[i], s.x))
    advanceStateSseSigned(
      s,
      bs.lanes[i],
      i,
      alphaThresholds,
      alpha2Threshold,
      betaThreshold,
      r
    )
    laneBase = i * sseByteLaneWidth
    valid = sseByteLaneWidth
    if laneBase + valid > bs.len:
      valid = bs.len - laneBase
    j = 0
    while j < valid:
      adjustedIndividual = adjustedLaneBytes[j]
      if not hasRun:
        hasRun = true
        runByte = adjustedIndividual
        runLen = 1
      elif adjustedIndividual == runByte and runLen < 255:
        runLen = runLen + 1
      else:
        appendRunSse(result, runLen, runByte)
        runByte = adjustedIndividual
        runLen = 1
      j = j + 1
    i = i + 1
  if hasRun:
    appendRunSse(result, runLen, runByte)

proc encodeMbOnvPsoSseBackend*(bs: SseByteStream, backendId: uint8,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: packed SSE byte stream to encode.
  ## backendId: backend marker written to packet header.
  ## cfg: MBOnvPSO update parameters.
  when defined(eirTraceSseBackend):
    if not didTraceMbOnvEncodeSse:
      didTraceMbOnvEncodeSse = true
      echo "[mbonv:sse] encodeMbOnvPso(SseByteStream) active"
  var
    packedAdjustedIndividual: ByteSeq = packAdjustedIndividualSse(bs, cfg)
  result = packMbOnvPayloadPacked(cfg, bs.len, backendId, packedAdjustedIndividual)

proc encodeMbOnvPso*(bs: SseByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: packed SSE byte stream to encode.
  ## cfg: MBOnvPSO update parameters.
  result = encodeMbOnvPsoSseBackend(bs, mbOnvBackendSse2, cfg)

proc encodeMbOnvPsoSseSignedBackend*(bs: SseByteStream, backendId: uint8,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: packed SSE byte stream to encode.
  ## backendId: backend marker written to packet header.
  ## cfg: MBOnvPSO update parameters.
  var
    packedAdjustedIndividual: ByteSeq = packAdjustedIndividualSseSigned(bs, cfg)
  result = packMbOnvPayloadPacked(cfg, bs.len, backendId, packedAdjustedIndividual)

proc encodeMbOnvPsoSigned*(bs: SseByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: packed SSE byte stream to encode with signed-balance guide.
  ## cfg: MBOnvPSO update parameters.
  result = encodeMbOnvPsoSseSignedBackend(bs, mbOnvBackendSse2Signed, cfg)

proc decodeMbOnvAdjustedSse*(adjustedIndividual: ByteSeq, targetLen: int,
    cfg: MbOnvPsoConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## adjustedIndividual: decoded adjusted stream bytes.
  ## targetLen: logical payload size from packet header.
  ## cfg: decode configuration where seed is already fixed.
  var
    adjustedStream: SseByteStream
    outStream: SseByteStream
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvStateSse
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, targetLen)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
  if adjustedIndividual.len != targetLen:
    return (false, @[], "mbonv adjustedIndividual length mismatch")
  initMbOnvSseBitMasks()
  adjustedStream = toSseByteStream(adjustedIndividual)
  outStream.len = targetLen
  outStream.lanes = newSeq[M128i](adjustedStream.lanes.len)
  s.x = mm_setzero_si128()
  s.p = mm_setzero_si128()
  s.g = mm_setzero_si128()
  while i < adjustedStream.lanes.len:
    outStream.lanes[i] = mm_xor_si128(adjustedStream.lanes[i], s.x)
    advanceStateSse(
      s,
      outStream.lanes[i],
      i,
      alphaThresholds,
      alpha2Threshold,
      betaThreshold,
      r
    )
    i = i + 1
  result = (true, toByteSeq(outStream), "")

proc decodeMbOnvAdjustedSseSigned*(adjustedIndividual: ByteSeq, targetLen: int,
    cfg: MbOnvPsoConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## adjustedIndividual: decoded adjusted stream bytes.
  ## targetLen: logical payload size from packet header.
  ## cfg: decode configuration where seed is already fixed.
  var
    adjustedStream: SseByteStream
    outStream: SseByteStream
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvStateSse
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, targetLen)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
  if adjustedIndividual.len != targetLen:
    return (false, @[], "mbonv adjustedIndividual length mismatch")
  initMbOnvSseBitMasks()
  adjustedStream = toSseByteStream(adjustedIndividual)
  outStream.len = targetLen
  outStream.lanes = newSeq[M128i](adjustedStream.lanes.len)
  s.x = mm_setzero_si128()
  s.p = mm_setzero_si128()
  s.g = mm_setzero_si128()
  while i < adjustedStream.lanes.len:
    outStream.lanes[i] = mm_xor_si128(adjustedStream.lanes[i], s.x)
    advanceStateSseSigned(
      s,
      outStream.lanes[i],
      i,
      alphaThresholds,
      alpha2Threshold,
      betaThreshold,
      r
    )
    i = i + 1
  result = (true, toByteSeq(outStream), "")

proc decodeMbOnvPsoSse*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload decoded using SSE packed state updates.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    header = parseMbOnvHeader(bs)
    packedAdjustedIndividual: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    localCfg: MbOnvPsoConfig = cfg
  if not header.ok:
    return (false, @[], header.err)
  if header.backendId != mbOnvBackendSse2 and
      header.backendId != mbOnvBackendAvx2Wrapper and
      header.backendId != mbOnvBackendSse2Signed:
    return (false, @[], "mbonv backend mismatch for sse decode")
  if bs.len > mbOnvPsoHeaderLen:
    packedAdjustedIndividual = bs[mbOnvPsoHeaderLen .. ^1]
  decoded = decodeRle(packedAdjustedIndividual)
  if not decoded.ok:
    return (false, @[], "mbonv adjustedIndividual decode failed: " & decoded.err)
  localCfg.seed = header.seed
  if header.backendId == mbOnvBackendSse2Signed:
    return decodeMbOnvAdjustedSseSigned(decoded.payload, header.targetLen, localCfg)
  result = decodeMbOnvAdjustedSse(decoded.payload, header.targetLen, localCfg)
