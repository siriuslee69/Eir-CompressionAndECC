## -------------------------------------------------------------
## MBOnvPSO Codec Scalar <- scalar predictor/update encode/decode
## -------------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types
import ./codec_common

proc updateGlobal(s: var MbOnvState, rawIndividual: uint8) =
  ## s: mutable predictor state.
  ## rawIndividual: reconstructed/observed byte at current position.
  var
    bitPresence: array[8, uint8] = mbOnvBitPresenceLut[int(rawIndividual)]
    i: int = 0
    half: uint8 = 0'u8
    nextGlobalGuide: uint8 = 0'u8
  while i < 8:
    s.numerator[i] = s.numerator[i] + bitPresence[i]
    i = i + 1
  s.denominator = s.denominator + 1'u8
  half = uint8((uint16(s.denominator) + 1'u16) shr 1)
  i = 0
  while i < 8:
    if s.numerator[i] >= half:
      nextGlobalGuide = nextGlobalGuide or mbOnvBitMaskLut[i]
    i = i + 1
  s.g = nextGlobalGuide
  if s.denominator == 255'u8:
    i = 0
    while i < 8:
      s.numerator[i] = uint8((uint16(s.numerator[i]) + 1'u16) shr 1)
      i = i + 1
    s.denominator = uint8((uint16(s.denominator) + 1'u16) shr 1)

proc advanceState(s: var MbOnvState, rawIndividual: uint8, alphaThreshold: uint8,
    alpha2Threshold: uint8, betaThreshold: uint8, r: var MbOnvRng) =
  ## s: mutable predictor state.
  ## rawIndividual: reconstructed/observed byte at current position.
  ## alphaThreshold: per-index threshold for alpha1 sampling.
  ## alpha2Threshold: fixed alpha2 threshold for whole stream.
  ## betaThreshold: fixed beta threshold for whole stream.
  ## r: mutable rng state.
  var
    a1Mask: uint8 = 0'u8
    a2Mask: uint8 = 0'u8
    bMask: uint8 = 0'u8
    w: uint8 = 0'u8
    v: uint8 = 0'u8
  a1Mask = randomMaskByThreshold(r, alphaThreshold)
  a2Mask = randomMaskByThreshold(r, alpha2Threshold)
  bMask = randomMaskByThreshold(r, betaThreshold)
  w = ((not a2Mask) and s.p) or (a2Mask and s.g)
  v = (a1Mask and s.x) or ((not a1Mask) and w)
  s.x = (bMask and (not s.x)) or ((not bMask) and v)
  s.p = rawIndividual
  updateGlobal(s, rawIndividual)

proc buildMbOnvAdjustmentsInto*(bs: ByteSeq, outBs: var ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig) =
  ## bs: original byte payload used to evolve predictor state.
  ## outBs: caller-owned output buffer for generated adjustments.
  ## cfg: MBOnvPSO update parameters.
  var
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvState
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, bs.len)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
  outBs.setLen(bs.len)
  while i < bs.len:
    outBs[i] = s.x
    advanceState(
      s,
      bs[i],
      alphaThresholds[i],
      alpha2Threshold,
      betaThreshold,
      r
    )
    i = i + 1

proc buildMbOnvAdjustments*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: original byte payload used to evolve predictor state.
  ## cfg: MBOnvPSO update parameters.
  result = @[]
  buildMbOnvAdjustmentsInto(bs, result, cfg)

proc appendU32LeScalar(bs: var ByteSeq, v: uint32) =
  ## bs: output rle payload buffer.
  ## v: little-endian uint32 value.
  bs.add(uint8(v and 0xff'u32))
  bs.add(uint8((v shr 8) and 0xff'u32))
  bs.add(uint8((v shr 16) and 0xff'u32))
  bs.add(uint8((v shr 24) and 0xff'u32))

proc appendRunScalar(rle: var ByteSeq, runLen: int, runByte: uint8) {.inline.} =
  ## rle: output rle payload buffer.
  ## runLen: run length in [1, 255].
  ## runByte: run byte value.
  rle.add(uint8(runLen))
  rle.add(runByte)

proc packAdjustedIndividualScalar*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: raw source bytes to transform and RLE-pack in one pass.
  ## cfg: MBOnvPSO update parameters.
  var
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvState
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, bs.len)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
    adjustedIndividual: uint8 = 0'u8
    runByte: uint8 = 0'u8
    runLen: int = 0
    hasRun: bool = false
  result = @[]
  appendU32LeScalar(result, uint32(bs.len))
  while i < bs.len:
    adjustedIndividual = bs[i] xor s.x
    if not hasRun:
      hasRun = true
      runByte = adjustedIndividual
      runLen = 1
    elif adjustedIndividual == runByte and runLen < 255:
      runLen = runLen + 1
    else:
      appendRunScalar(result, runLen, runByte)
      runByte = adjustedIndividual
      runLen = 1
    advanceState(
      s,
      bs[i],
      alphaThresholds[i],
      alpha2Threshold,
      betaThreshold,
      r
    )
    i = i + 1
  if hasRun:
    appendRunScalar(result, runLen, runByte)

proc encodeMbOnvPso*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOnvPSO update parameters.
  var
    packedAdjustedIndividual: ByteSeq = packAdjustedIndividualScalar(bs, cfg)
  result = packMbOnvPayloadPacked(
    cfg,
    bs.len,
    mbOnvBackendScalar,
    packedAdjustedIndividual
  )

proc decodeMbOnvAdjustedScalar*(adjustedIndividual: ByteSeq, targetLen: int,
    cfg: MbOnvPsoConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## adjustedIndividual: decoded adjusted stream bytes.
  ## targetLen: logical payload size from packet header.
  ## cfg: decode configuration where seed is already fixed.
  var
    outBs: ByteSeq = @[]
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvState
    alphaThresholds: seq[uint8] = buildAlphaThresholdTable(cfg, targetLen)
    alpha2Threshold: uint8 = probToThreshold(cfg.alpha2)
    betaThreshold: uint8 = probToThreshold(cfg.beta)
    i: int = 0
    adjustment: uint8 = 0'u8
    rawIndividual: uint8 = 0'u8
  if adjustedIndividual.len != targetLen:
    return (false, outBs, "mbonv adjustedIndividual length mismatch")
  outBs = newSeq[uint8](targetLen)
  while i < targetLen:
    adjustment = s.x
    rawIndividual = adjustedIndividual[i] xor adjustment
    outBs[i] = rawIndividual
    advanceState(
      s,
      rawIndividual,
      alphaThresholds[i],
      alpha2Threshold,
      betaThreshold,
      r
    )
    i = i + 1
  result = (true, outBs, "")

proc decodeMbOnvPsoScalar*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload produced by scalar backend.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    header = parseMbOnvHeader(bs)
    packedAdjustedIndividual: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    localCfg: MbOnvPsoConfig = cfg
  if not header.ok:
    return (false, @[], header.err)
  if header.backendId != mbOnvBackendScalar:
    return (false, @[], "mbonv backend mismatch for scalar decode")
  if bs.len > mbOnvPsoHeaderLen:
    packedAdjustedIndividual = bs[mbOnvPsoHeaderLen .. ^1]
  decoded = decodeRle(packedAdjustedIndividual)
  if not decoded.ok:
    return (false, @[], "mbonv adjustedIndividual decode failed: " & decoded.err)
  localCfg.seed = header.seed
  result = decodeMbOnvAdjustedScalar(decoded.payload, header.targetLen, localCfg)
