## -----------------------------------------------------------
## MBnvPSO Codec AVX <- AVX predictor/update encode/decode path
## -----------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types
import ./codec_common
import simd_nexus/sequences/byte_streams
import nimsimd/avx2

proc loadMask32(r: var MbNvRng, p: float64): M256i =
  ## r: mutable rng state.
  ## p: probability for each lane byte mask.
  var
    t: array[32, uint8]
    i: int = 0
  while i < 32:
    t[i] = randomMaskByProb(r, p)
    i = i + 1
  result = mm256_loadu_si256(cast[pointer](unsafeAddr t[0]))

proc updateGlobalAvx(s: var MbNvStateAvx, rawLane: M256i) =
  ## s: mutable AVX predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  var
    rawBytes: array[32, uint8] = laneToBytes(rawLane)
    gBytes: array[32, uint8] = laneToBytes(s.g)
    lane: int = 0
    bit: int = 0
    bitMask: uint8 = 0'u8
    half: int = 0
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
  s.g = mm256_loadu_si256(cast[pointer](unsafeAddr gBytes[0]))

proc advanceStateAvx(s: var MbNvStateAvx, rawLane: M256i, cfg: MbNvPsoConfig, r: var MbNvRng) =
  ## s: mutable AVX predictor state.
  ## rawLane: packed reconstructed bytes for the current step.
  ## cfg: MBnvPSO update parameters.
  ## r: mutable rng state.
  let
    guideMask = loadMask32(r, cfg.alpha)
    inertiaMask = loadMask32(r, cfg.inertia)
    velocityMask = loadMask32(r, cfg.gamma)
    mutationMask = loadMask32(r, cfg.beta)
    guide = mm256_or_si256(
      mm256_and_si256(guideMask, s.p),
      mm256_andnot_si256(guideMask, s.g)
    )
    drift = mm256_xor_si256(guide, s.x)
    nextVelocity = mm256_or_si256(
      mm256_and_si256(inertiaMask, s.v),
      mm256_andnot_si256(inertiaMask, drift)
    )
    candidate = mm256_or_si256(
      mm256_and_si256(velocityMask, mm256_xor_si256(s.x, nextVelocity)),
      mm256_andnot_si256(velocityMask, guide)
    )
    allOnes = mm256_set1_epi8(-1'i8)
    notX = mm256_xor_si256(s.x, allOnes)
  s.x = mm256_or_si256(
    mm256_and_si256(mutationMask, notX),
    mm256_andnot_si256(mutationMask, candidate)
  )
  s.v = nextVelocity
  s.p = rawLane
  updateGlobalAvx(s, rawLane)

proc buildMbNvAdjustments*(bs: AvxByteStream,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): AvxByteStream =
  ## bs: packed AVX byte payload used to evolve predictor state.
  ## cfg: MBnvPSO update parameters.
  var
    r: MbNvRng = initRng(cfg.seed)
    s: MbNvStateAvx
    i: int = 0
  result.len = bs.len
  result.lanes = newSeq[M256i](bs.lanes.len)
  s.x = mm256_setzero_si256()
  s.p = mm256_setzero_si256()
  s.g = mm256_setzero_si256()
  s.v = mm256_setzero_si256()
  while i < bs.lanes.len:
    result.lanes[i] = s.x
    advanceStateAvx(s, bs.lanes[i], cfg, r)
    i = i + 1

proc encodeMbNvPso*(bs: AvxByteStream,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): ByteSeq =
  ## bs: packed AVX byte stream to encode.
  ## cfg: MBnvPSO update parameters.
  var
    adjustments: AvxByteStream = buildMbNvAdjustments(bs, cfg)
    adjustedIndividual: AvxByteStream = xorByteStreams(bs, adjustments)
    packedAdjustedIndividual: ByteSeq = encodeRle(adjustedIndividual)
  result = packMbNvPayloadPacked(cfg, bs.len, packedAdjustedIndividual)

proc decodeMbNvPsoAvx*(bs: ByteSeq,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBnvPSO payload decoded using AVX packed state updates.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    outBs: ByteSeq = @[]
    targetLen: int = 0
    packed: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    localCfg: MbNvPsoConfig = cfg
    adjustedStream: AvxByteStream
    outStream: AvxByteStream
    r: MbNvRng
    s: MbNvStateAvx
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
  adjustedStream = toAvxByteStream(decoded.payload)
  outStream.len = targetLen
  outStream.lanes = newSeq[M256i](adjustedStream.lanes.len)
  r = initRng(localCfg.seed)
  s.x = mm256_setzero_si256()
  s.p = mm256_setzero_si256()
  s.g = mm256_setzero_si256()
  s.v = mm256_setzero_si256()
  while i < adjustedStream.lanes.len:
    outStream.lanes[i] = mm256_xor_si256(adjustedStream.lanes[i], s.x)
    advanceStateAvx(s, outStream.lanes[i], localCfg, r)
    i = i + 1
  outBs = toByteSeq(outStream)
  result = (true, outBs, "")

