## -----------------------------------------------------------
## MBOnvPSO Codec AVX <- AVX2 predictor/update encode/decode path
## -----------------------------------------------------------

{.passC: "-mavx2 -mstackrealign".}

import ../../level0/types
import ../../level1/compression_rle
import ./types
import ./codec_common
import simd_nexus/sequences/byte_streams
import nimsimd/avx2

var
  mbOnvAvxBitMasks {.global, align: 32.}: array[8, M256i]
  mbOnvAvxBitMasksReady {.global.}: bool = false

proc initMbOnvAvxBitMasks() =
  ## Initializes cached SIMD bit masks used in MBOnv AVX2 guide updates.
  var
    bit: int = 0
  if mbOnvAvxBitMasksReady:
    return
  while bit < 8:
    mbOnvAvxBitMasks[bit] = mm256_set1_epi8(uint8(1'u8 shl bit))
    bit = bit + 1
  mbOnvAvxBitMasksReady = true

proc randomMaskByThresholdAvx(r: var MbOnvRng, t: uint8): uint8 {.inline.} =
  ## r: mutable rng state.
  ## t: lane threshold where sampled byte <= t sets the bit.
  var
    sampled: uint64 = 0'u64
    bit: int = 0
    laneSample: uint8 = 0'u8
    m: uint8 = 0'u8
  if t == 0'u8:
    return 0'u8
  if t == 255'u8:
    return 255'u8
  sampled = nextU64(r)
  while bit < 8:
    laneSample = uint8((sampled shr (bit * 8)) and 0xff'u64)
    if laneSample <= t:
      m = m or uint8(1'u8 shl bit)
    bit = bit + 1
  result = m

proc loadMask32(r: var MbOnvRng, threshold: uint8): M256i {.inline.} =
  ## r: mutable rng state.
  ## threshold: lane threshold for each mask byte.
  var
    t: array[avxByteLaneWidth, uint8]
    lane: int = 0
  while lane < avxByteLaneWidth:
    t[lane] = randomMaskByThresholdAvx(r, threshold)
    lane = lane + 1
  result = mm256_loadu_si256(cast[pointer](unsafeAddr t[0]))

proc loadAlphaMask32(r: var MbOnvRng, alphaThresholds: openArray[uint8],
    baseIndex: int): M256i {.inline.} =
  ## r: mutable rng state.
  ## alphaThresholds: per-byte alpha1 thresholds.
  ## baseIndex: first logical byte index represented by this SIMD lane.
  var
    t: array[avxByteLaneWidth, uint8]
    lane: int = 0
    idx: int = 0
    threshold: uint8 = 0'u8
  while lane < avxByteLaneWidth:
    idx = baseIndex + lane
    if idx < alphaThresholds.len:
      threshold = alphaThresholds[idx]
    elif alphaThresholds.len > 0:
      threshold = alphaThresholds[alphaThresholds.len - 1]
    else:
      threshold = 0'u8
    t[lane] = randomMaskByThresholdAvx(r, threshold)
    lane = lane + 1
  result = mm256_loadu_si256(cast[pointer](unsafeAddr t[0]))

proc updateGlobalAvxSigned(s: var MbOnvStateAvx, rawLane: M256i) {.inline.} =
  ## s: mutable AVX2 predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  ## Uses signed saturating balances in [-128, 127] (int8 lane domain).
  var
    bit: int = 0
    nextGlobalGuide: M256i = mm256_setzero_si256()
  let
    oneMask = mm256_set1_epi8(1'i8)
    zeroMask = mm256_setzero_si256()
  while bit < 8:
    let
      bitMask = mbOnvAvxBitMasks[bit]
      isOneMask = mm256_cmpeq_epi8(mm256_and_si256(rawLane, bitMask), bitMask)
      plusOne = mm256_and_si256(isOneMask, oneMask)
      minusOne = mm256_andnot_si256(isOneMask, oneMask)
      delta = mm256_sub_epi8(plusOne, minusOne)
      nextBalance = mm256_adds_epi8(s.numerator[bit], delta)
      keepBitMask = mm256_or_si256(
        mm256_cmpgt_epi8(nextBalance, zeroMask),
        mm256_cmpeq_epi8(nextBalance, zeroMask)
      )
    s.numerator[bit] = nextBalance
    nextGlobalGuide = mm256_or_si256(
      nextGlobalGuide,
      mm256_and_si256(keepBitMask, bitMask)
    )
    bit = bit + 1
  s.g = nextGlobalGuide

proc advanceStateAvxSigned(s: var MbOnvStateAvx, rawLane: M256i, laneIndex: int,
    alphaThresholds: openArray[uint8], alpha2Threshold: uint8,
    betaThreshold: uint8, r: var MbOnvRng) =
  ## s: mutable AVX2 predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  ## laneIndex: packed lane index in the byte stream.
  ## alphaThresholds: per-byte alpha1 thresholds.
  ## alpha2Threshold: fixed alpha2 threshold for whole stream.
  ## betaThreshold: fixed beta threshold for whole stream.
  ## r: mutable rng state.
  let
    baseIndex = laneIndex * avxByteLaneWidth
    a1Mask = loadAlphaMask32(r, alphaThresholds, baseIndex)
    a2Mask = loadMask32(r, alpha2Threshold)
    bMask = loadMask32(r, betaThreshold)
    w = mm256_or_si256(
      mm256_andnot_si256(a2Mask, s.p),
      mm256_and_si256(a2Mask, s.g)
    )
    v = mm256_or_si256(
      mm256_and_si256(a1Mask, s.x),
      mm256_andnot_si256(a1Mask, w)
    )
    allOnes = mm256_set1_epi8(-1'i8)
    notX = mm256_xor_si256(s.x, allOnes)
  s.x = mm256_or_si256(
    mm256_and_si256(bMask, notX),
    mm256_andnot_si256(bMask, v)
  )
  s.p = rawLane
  updateGlobalAvxSigned(s, rawLane)

proc buildMbOnvAdjustmentsAvxSigned*(bs: AvxByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): AvxByteStream =
  ## bs: packed AVX2 byte payload used to evolve signed-balance state.
  ## cfg: MBOnvPSO update parameters.
  var
    r: MbOnvRng = initRng(cfg.seed)
    s {.align: 32.}: MbOnvStateAvx
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, bs.len)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
  initMbOnvAvxBitMasks()
  result.len = bs.len
  result.lanes = newSeq[M256i](bs.lanes.len)
  s.x = mm256_setzero_si256()
  s.p = mm256_setzero_si256()
  s.g = mm256_setzero_si256()
  var bit: int = 0
  while bit < 8:
    s.numerator[bit] = mm256_setzero_si256()
    bit = bit + 1
  while i < bs.lanes.len:
    result.lanes[i] = s.x
    advanceStateAvxSigned(
      s,
      bs.lanes[i],
      i,
      alphaThresholds,
      alpha2Threshold,
      betaThreshold,
      r
    )
    i = i + 1

proc appendU32LeAvx(bs: var ByteSeq, v: uint32) =
  ## bs: output rle payload buffer.
  ## v: little-endian uint32 value.
  bs.add(uint8(v and 0xff'u32))
  bs.add(uint8((v shr 8) and 0xff'u32))
  bs.add(uint8((v shr 16) and 0xff'u32))
  bs.add(uint8((v shr 24) and 0xff'u32))

proc appendRunAvx(rle: var ByteSeq, runLen: int, runByte: uint8) {.inline.} =
  ## rle: output rle payload buffer.
  ## runLen: run length in [1, 255].
  ## runByte: run byte value.
  rle.add(uint8(runLen))
  rle.add(runByte)

proc packAdjustedIndividualAvxSigned*(bs: AvxByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: raw source stream transformed with signed guide and RLE-packed.
  ## cfg: MBOnvPSO update parameters.
  var
    r: MbOnvRng = initRng(cfg.seed)
    s {.align: 32.}: MbOnvStateAvx
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, bs.len)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
    laneBase: int = 0
    valid: int = 0
    j: int = 0
    adjustedLaneBytes: array[avxByteLaneWidth, uint8]
    runByte: uint8 = 0'u8
    runLen: int = 0
    hasRun: bool = false
    adjustedIndividual: uint8 = 0'u8
  initMbOnvAvxBitMasks()
  result = @[]
  appendU32LeAvx(result, uint32(bs.len))
  s.x = mm256_setzero_si256()
  s.p = mm256_setzero_si256()
  s.g = mm256_setzero_si256()
  var bit: int = 0
  while bit < 8:
    s.numerator[bit] = mm256_setzero_si256()
    bit = bit + 1
  while i < bs.lanes.len:
    adjustedLaneBytes = laneToBytes(mm256_xor_si256(bs.lanes[i], s.x))
    advanceStateAvxSigned(
      s,
      bs.lanes[i],
      i,
      alphaThresholds,
      alpha2Threshold,
      betaThreshold,
      r
    )
    laneBase = i * avxByteLaneWidth
    valid = avxByteLaneWidth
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
        appendRunAvx(result, runLen, runByte)
        runByte = adjustedIndividual
        runLen = 1
      j = j + 1
    i = i + 1
  if hasRun:
    appendRunAvx(result, runLen, runByte)

proc encodeMbOnvPso*(bs: AvxByteStream,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: packed AVX2 byte stream to encode.
  ## cfg: MBOnvPSO update parameters.
  var
    packedAdjustedIndividual: ByteSeq = packAdjustedIndividualAvxSigned(bs, cfg)
  result = packMbOnvPayloadPacked(cfg, bs.len, mbOnvBackendAvx2, packedAdjustedIndividual)

proc decodeMbOnvAdjustedAvxSigned*(adjustedIndividual: ByteSeq, targetLen: int,
    cfg: MbOnvPsoConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## adjustedIndividual: decoded adjusted stream bytes.
  ## targetLen: logical payload size from packet header.
  ## cfg: decode configuration where seed is already fixed.
  var
    adjustedStream: AvxByteStream
    outStream: AvxByteStream
    r: MbOnvRng = initRng(cfg.seed)
    s {.align: 32.}: MbOnvStateAvx
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, targetLen)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
  if adjustedIndividual.len != targetLen:
    return (false, @[], "mbonv adjustedIndividual length mismatch")
  initMbOnvAvxBitMasks()
  adjustedStream = toAvxByteStream(adjustedIndividual)
  outStream.len = targetLen
  outStream.lanes = newSeq[M256i](adjustedStream.lanes.len)
  s.x = mm256_setzero_si256()
  s.p = mm256_setzero_si256()
  s.g = mm256_setzero_si256()
  var bit: int = 0
  while bit < 8:
    s.numerator[bit] = mm256_setzero_si256()
    bit = bit + 1
  while i < adjustedStream.lanes.len:
    outStream.lanes[i] = mm256_xor_si256(adjustedStream.lanes[i], s.x)
    advanceStateAvxSigned(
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

proc decodeMbOnvPsoAvx*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload decoded using AVX2 packed state updates.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    header = parseMbOnvHeader(bs)
    packedAdjustedIndividual: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    localCfg: MbOnvPsoConfig = cfg
  if not header.ok:
    return (false, @[], header.err)
  if header.backendId != mbOnvBackendAvx2:
    return (false, @[], "mbonv backend mismatch for avx decode")
  if bs.len > mbOnvPsoHeaderLen:
    packedAdjustedIndividual = bs[mbOnvPsoHeaderLen .. ^1]
  decoded = decodeRle(packedAdjustedIndividual)
  if not decoded.ok:
    return (false, @[], "mbonv adjustedIndividual decode failed: " & decoded.err)
  localCfg.seed = header.seed
  result = decodeMbOnvAdjustedAvxSigned(decoded.payload, header.targetLen, localCfg)
