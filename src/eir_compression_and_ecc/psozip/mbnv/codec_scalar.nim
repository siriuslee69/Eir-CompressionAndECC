## -------------------------------------------------------------
## MBnvPSO Codec Scalar <- scalar predictor/update encode/decode
## -------------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types
import ./codec_common

proc updateGlobal(s: var MbNvState, rawIndividual: uint8) =
  ## s: mutable predictor state.
  ## rawIndividual: reconstructed/observed byte at current position.
  var
    i: int = 0
    bitMask: uint8 = 0'u8
    half: int = 0
  s.seen = s.seen + 1
  half = (s.seen + 1) div 2
  while i < 8:
    bitMask = uint8(1'u8 shl i)
    if (rawIndividual and bitMask) != 0'u8:
      s.ones[i] = s.ones[i] + 1
    if s.ones[i] >= half:
      s.g = s.g or bitMask
    else:
      s.g = s.g and (not bitMask)
    i = i + 1

proc advanceState(s: var MbNvState, rawIndividual: uint8, cfg: MbNvPsoConfig, r: var MbNvRng) =
  ## s: mutable predictor state.
  ## rawIndividual: reconstructed/observed byte at current position.
  ## cfg: MBnvPSO update parameters.
  ## r: mutable rng state.
  var
    guideMask: uint8 = 0'u8
    inertiaMask: uint8 = 0'u8
    velocityMask: uint8 = 0'u8
    mutationMask: uint8 = 0'u8
    guide: uint8 = 0'u8
    drift: uint8 = 0'u8
    nextVelocity: uint8 = 0'u8
    candidate: uint8 = 0'u8
  guideMask = randomMaskByProb(r, cfg.alpha)
  inertiaMask = randomMaskByProb(r, cfg.inertia)
  velocityMask = randomMaskByProb(r, cfg.gamma)
  mutationMask = randomMaskByProb(r, cfg.beta)

  ## Guidance blends personal best and global best bitwise.
  guide = (guideMask and s.p) or ((not guideMask) and s.g)

  ## Velocity tracks the guide drift, with inertia preserving prior motion.
  drift = guide xor s.x
  nextVelocity = (inertiaMask and s.v) or ((not inertiaMask) and drift)

  ## Position moves by velocity or directly by guide, then optional mutation flips bits.
  candidate = (velocityMask and (s.x xor nextVelocity)) or ((not velocityMask) and guide)
  s.x = (mutationMask and (not s.x)) or ((not mutationMask) and candidate)
  s.v = nextVelocity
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

proc buildMbNvAdjustments*(bs: ByteSeq,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): ByteSeq =
  ## bs: original byte payload used to evolve predictor state.
  ## cfg: MBnvPSO update parameters.
  var
    r: MbNvRng = initRng(cfg.seed)
    s: MbNvState
    i: int = 0
  result = newSeq[uint8](bs.len)
  while i < bs.len:
    result[i] = s.x
    advanceState(s, bs[i], cfg, r)
    i = i + 1

proc encodeMbNvPso*(bs: ByteSeq,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): ByteSeq =
  ## bs: input bytes to encode.
  ## cfg: MBnvPSO update parameters.
  var
    adjustments: ByteSeq = buildMbNvAdjustments(bs, cfg)
    adjustedIndividual: ByteSeq = xorScalar(bs, adjustments)
  result = packMbNvPayload(cfg, bs.len, adjustedIndividual)

proc decodeMbNvPso*(bs: ByteSeq,
    cfg: MbNvPsoConfig = mbNvPsoDefaultConfig): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded MBnvPSO payload.
  ## cfg: decode config template (seed overwritten from payload header).
  var
    outBs: ByteSeq = @[]
    targetLen: int = 0
    packed: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    localCfg: MbNvPsoConfig = cfg
    r: MbNvRng
    s: MbNvState
    i: int = 0
    adjustment: uint8 = 0'u8
    rawIndividual: uint8 = 0'u8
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
  r = initRng(localCfg.seed)
  outBs = newSeq[uint8](targetLen)
  while i < targetLen:
    adjustment = s.x
    rawIndividual = decoded.payload[i] xor adjustment
    outBs[i] = rawIndividual
    advanceState(s, rawIndividual, localCfg, r)
    i = i + 1
  result = (true, outBs, "")

