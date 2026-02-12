## --------------------------------------------------------------
## MBnvPSO Codec <- bit-level predictive codec with boolean velocity
## --------------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types

const
  ## mbNvPsoSignature: payload signature tag for MBnvPSO packets.
  mbNvPsoSignature* : array[4, uint8] = [69'u8, 80'u8, 77'u8, 50'u8] ## "EPM2"
  mbNvPsoHeaderLen = 20


proc appendSignature(bs: var ByteSeq, signature: array[4, uint8]) =
  ## bs: output payload buffer.
  ## signature: 4-byte signature tag to append.
  var
    i: int = 0
  while i < 4:
    bs.add(signature[i])
    i = i + 1

proc hasSignature(bs: ByteSeq, signature: array[4, uint8]): bool =
  ## bs: input payload buffer.
  ## signature: expected 4-byte signature tag.
  var
    i: int = 0
  if bs.len < 4:
    return false
  while i < 4:
    if bs[i] != signature[i]:
      return false
    i = i + 1
  result = true

proc appendU64Le(bs: var ByteSeq, v: uint64) =
  ## bs: output payload buffer.
  ## v: value encoded as little-endian uint64.
  var
    i: int = 0
  while i < 8:
    bs.add(uint8((v shr (i * 8)) and 0xff'u64))
    i = i + 1

proc readU64Le(bs: ByteSeq, o: int): uint64 =
  ## bs: input payload buffer.
  ## o: byte offset of little-endian uint64.
  var
    i: int = 0
    v: uint64 = 0'u64
  while i < 8:
    v = v or (uint64(bs[o + i]) shl (i * 8))
    i = i + 1
  result = v

proc initRng(seed: uint64): MbNvRng =
  ## seed: requested deterministic seed.
  result.s = seed
  if result.s == 0'u64:
    result.s = 0x9E37_79B9_7F4A_7C15'u64

proc nextU64(r: var MbNvRng): uint64 =
  ## r: mutable xorshift rng state.
  var
    x: uint64 = r.s
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  r.s = x
  result = x

proc nextU8(r: var MbNvRng): uint8 =
  ## r: mutable rng state.
  result = uint8(nextU64(r) and 0xff'u64)

proc probToThreshold(p: float64): uint8 =
  ## p: probability in [0, 1].
  var
    v: int = 0
  if p <= 0.0:
    return 0'u8
  if p >= 1.0:
    return 255'u8
  v = int(p * 255.0 + 0.5)
  if v < 0:
    v = 0
  if v > 255:
    v = 255
  result = uint8(v)

proc randomMaskByThreshold(r: var MbNvRng, t: uint8): uint8 =
  ## r: mutable rng state.
  ## t: lane threshold where sampled byte <= t sets the bit.
  var
    i: int = 0
    u: uint8 = 0'u8
    m: uint8 = 0'u8
  if t == 0'u8:
    return 0'u8
  if t == 255'u8:
    return 255'u8
  while i < 8:
    u = nextU8(r)
    if u <= t:
      m = m or uint8(1'u8 shl i)
    i = i + 1
  result = m

proc randomMaskByProb(r: var MbNvRng, p: float64): uint8 =
  ## r: mutable rng state.
  ## p: probability of setting each bit.
  result = randomMaskByThreshold(r, probToThreshold(p))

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

proc packMbNvPayload*(cfg: MbNvPsoConfig, n: int, adjustedIndividual: ByteSeq): ByteSeq =
  ## cfg: MBnvPSO config used during encoding.
  ## n: original payload length in bytes.
  ## adjustedIndividual: adjustedIndividual stream before RLE packing.
  var
    packed: ByteSeq = encodeRle(adjustedIndividual)
  result = @[]
  appendSignature(result, mbNvPsoSignature)
  appendU64Le(result, uint64(n))
  appendU64Le(result, cfg.seed)
  result.add(packed)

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


