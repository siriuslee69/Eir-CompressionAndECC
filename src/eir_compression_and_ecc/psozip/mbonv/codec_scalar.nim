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
    half: int = 0
    nextGlobalGuide: uint8 = 0'u8
  s.seen = s.seen + 1
  half = (s.seen + 1) div 2
  while i < 8:
    s.ones[i] = s.ones[i] + int(bitPresence[i])
    if s.ones[i] >= half:
      nextGlobalGuide = nextGlobalGuide or mbOnvBitMaskLut[i]
    i = i + 1
  s.g = nextGlobalGuide

proc advanceState(s: var MbOnvState, rawIndividual: uint8, i: int, n: int,
    cfg: MbOnvPsoConfig, r: var MbOnvRng) =
  ## s: mutable predictor state.
  ## rawIndividual: reconstructed/observed byte at current position.
  ## i: current index in stream.
  ## n: total stream length.
  ## cfg: MBOnvPSO update parameters.
  ## r: mutable rng state.
  var
    a1: float64 = 0.0
    a1Mask: uint8 = 0'u8
    a2Mask: uint8 = 0'u8
    bMask: uint8 = 0'u8
    w: uint8 = 0'u8
    v: uint8 = 0'u8
  a1 = lerpProb(cfg.alphaStart, cfg.alphaStop, i, n)
  a1Mask = randomMaskByProb(r, a1)
  a2Mask = randomMaskByProb(r, cfg.alpha2)
  bMask = randomMaskByProb(r, cfg.beta)
  w = ((not a2Mask) and s.p) or (a2Mask and s.g)
  v = (a1Mask and s.x) or ((not a1Mask) and w)
  s.x = (bMask and (not s.x)) or ((not bMask) and v)
  s.p = rawIndividual
  updateGlobal(s, rawIndividual)

proc xorScalar(a: ByteSeq, b: ByteSeq): ByteSeq =
  ## a: first byte stream.
  ## b: second byte stream.
  var
    n: int = min(a.len, b.len)
    i: int = 0
  result = newSeq[uint8](n)
  while i < n:
    result[i] = a[i] xor b[i]
    i = i + 1

proc buildMbOnvAdjustments*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: original byte payload used to evolve predictor state.
  ## cfg: MBOnvPSO update parameters.
  var
    r: MbOnvRng = initRng(cfg.seed)
    s: MbOnvState
    i: int = 0
  result = newSeq[uint8](bs.len)
  while i < bs.len:
    result[i] = s.x
    advanceState(s, bs[i], i, bs.len, cfg, r)
    i = i + 1

proc encodeMbOnvPso*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBOnvPSO update parameters.
  var
    adjustments: ByteSeq = buildMbOnvAdjustments(bs, cfg)
    adjustedIndividual: ByteSeq = xorScalar(bs, adjustments)
  result = packMbOnvPayload(cfg, bs.len, adjustedIndividual)

proc decodeMbOnvPso*(bs: ByteSeq,
    cfg: MbOnvPsoConfig = mbOnvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBOnvPSO payload.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    outBs: ByteSeq = @[]
    targetLen: int = 0
    packed: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    localCfg: MbOnvPsoConfig = cfg
    r: MbOnvRng
    s: MbOnvState
    i: int = 0
    adjustment: uint8 = 0'u8
    rawIndividual: uint8 = 0'u8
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
  r = initRng(localCfg.seed)
  outBs = newSeq[uint8](targetLen)
  while i < targetLen:
    adjustment = s.x
    rawIndividual = decoded.payload[i] xor adjustment
    outBs[i] = rawIndividual
    advanceState(s, rawIndividual, i, targetLen, localCfg, r)
    i = i + 1
  result = (true, outBs, "")
