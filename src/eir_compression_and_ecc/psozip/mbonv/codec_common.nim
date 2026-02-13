## -------------------------------------------------------------
## MBOnvPSO Codec Common <- shared packet/rng helpers and packing
## -------------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types

const
  ## mbOnvPsoSignature: payload signature tag for MBOnvPSO packets.
  mbOnvPsoSignature* : array[4, uint8] = [69'u8, 80'u8, 77'u8, 50'u8] ## "EPM2"
  mbOnvPsoHeaderLen* = 21
  ## mbOnvBackendScalar: scalar predictor/update backend marker.
  mbOnvBackendScalar* = 0'u8
  ## mbOnvBackendSse2: SSE2 predictor/update backend marker.
  mbOnvBackendSse2* = 1'u8
  ## mbOnvBackendAvx2Wrapper: AVX2 wrapper marker (currently SSE2 compute path).
  mbOnvBackendAvx2Wrapper* = 2'u8
  ## mbOnvBackendSse2Signed: SSE2 signed-balance backend marker.
  mbOnvBackendSse2Signed* = 3'u8
  ## mbOnvBackendAvx2: AVX2 backend marker.
  mbOnvBackendAvx2* = 4'u8

  ## mbOnvBitMaskLut: fixed per-bit masks for 8-bit individuals.
  mbOnvBitMaskLut* : array[8, uint8] = [
    1'u8, 2'u8, 4'u8, 8'u8, 16'u8, 32'u8, 64'u8, 128'u8
  ]

  ## mbOnvBitPresenceLut: deterministic bit-presence table for all bytes.
  ## Using this avoids repeated shift-and-mask extraction in hot loops.
  mbOnvBitPresenceLut* : array[256, array[8, uint8]] = block:
    var
      lut: array[256, array[8, uint8]]
      value: int = 0
      bit: int = 0
    while value < 256:
      bit = 0
      while bit < 8:
        lut[value][bit] = uint8((value shr bit) and 1)
        bit = bit + 1
      value = value + 1
    lut

proc appendSignature*(bs: var ByteSeq, signature: array[4, uint8]) =
  ## bs: output payload buffer.
  ## signature: 4-byte signature tag to append.
  var
    i: int = 0
  while i < 4:
    bs.add(signature[i])
    i = i + 1

proc hasSignature*(bs: ByteSeq, signature: array[4, uint8]): bool =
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

proc appendU64Le*(bs: var ByteSeq, v: uint64) =
  ## bs: output payload buffer.
  ## v: value encoded as little-endian uint64.
  var
    i: int = 0
  while i < 8:
    bs.add(uint8((v shr (i * 8)) and 0xff'u64))
    i = i + 1

proc readU64Le*(bs: ByteSeq, o: int): uint64 =
  ## bs: input payload buffer.
  ## o: byte offset of little-endian uint64.
  var
    i: int = 0
    v: uint64 = 0'u64
  while i < 8:
    v = v or (uint64(bs[o + i]) shl (i * 8))
    i = i + 1
  result = v

proc parseMbOnvHeader*(bs: ByteSeq): tuple[ok: bool, targetLen: int, seed: uint64, backendId: uint8, err: string] =
  ## bs: encoded MBOnvPSO payload buffer.
  if bs.len < mbOnvPsoHeaderLen:
    return (false, 0, 0'u64, 0'u8, "mbonv payload too short")
  if not hasSignature(bs, mbOnvPsoSignature):
    return (false, 0, 0'u64, 0'u8, "mbonv invalid signature (expected EPM2)")
  result.ok = true
  result.targetLen = int(readU64Le(bs, 4))
  result.seed = readU64Le(bs, 12)
  result.backendId = bs[20]
  result.err = ""

proc initRng*(seed: uint64): MbOnvRng =
  ## seed: requested deterministic seed.
  result.s = seed
  if result.s == 0'u64:
    result.s = 0x9E37_79B9_7F4A_7C15'u64

proc nextU64*(r: var MbOnvRng): uint64 =
  ## r: mutable xorshift rng state.
  var
    x: uint64 = r.s
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  r.s = x
  result = x

proc nextU8*(r: var MbOnvRng): uint8 =
  ## r: mutable rng state.
  result = uint8(nextU64(r) and 0xff'u64)

proc probToThreshold*(p: float64): uint8 =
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

proc randomMaskByThreshold*(r: var MbOnvRng, t: uint8): uint8 =
  ## r: mutable rng state.
  ## t: lane threshold where sampled byte <= t sets the bit.
  var
    i: int = 0
    sampled: uint64 = 0'u64
    u: uint8 = 0'u8
    m: uint8 = 0'u8
  if t == 0'u8:
    return 0'u8
  if t == 255'u8:
    return 255'u8
  sampled = nextU64(r)
  while i < 8:
    u = uint8((sampled shr (i * 8)) and 0xff'u64)
    if u <= t:
      m = m or uint8(1'u8 shl i)
    i = i + 1
  result = m

proc randomMaskByProb*(r: var MbOnvRng, p: float64): uint8 =
  ## r: mutable rng state.
  ## p: probability of setting each bit.
  result = randomMaskByThreshold(r, probToThreshold(p))

proc lerpProb*(a: float64, b: float64, i: int, n: int): float64 =
  ## a: start probability.
  ## b: stop probability.
  ## i: current position index.
  ## n: total stream length.
  var
    t: float64 = 0.0
  if n <= 1:
    return a
  t = float64(i) / float64(n - 1)
  result = a + (b - a) * t

proc buildAlphaThresholdTable*(cfg: MbOnvPsoConfig, n: int): seq[uint8] =
  ## cfg: MBOnvPSO config used to derive lerped alpha thresholds.
  ## n: number of byte positions in the logical stream.
  var
    i: int = 0
  if n <= 0:
    return @[]
  result = newSeq[uint8](n)
  while i < n:
    result[i] = probToThreshold(lerpProb(cfg.alphaStart, cfg.alphaStop, i, n))
    i = i + 1

proc packMbOnvPayloadPacked*(cfg: MbOnvPsoConfig, n: int, backendId: uint8,
    packedAdjustedIndividual: ByteSeq): ByteSeq =
  ## cfg: MBOnvPSO config used during encoding.
  ## n: original payload length in bytes.
  ## backendId: predictor backend marker used for decode dispatch.
  ## packedAdjustedIndividual: pre-compressed adjusted stream.
  result = @[]
  appendSignature(result, mbOnvPsoSignature)
  appendU64Le(result, uint64(n))
  appendU64Le(result, cfg.seed)
  result.add(backendId)
  result.add(packedAdjustedIndividual)

proc packMbOnvPayload*(cfg: MbOnvPsoConfig, n: int, backendId: uint8,
    adjustedIndividual: ByteSeq): ByteSeq =
  ## cfg: MBOnvPSO config used during encoding.
  ## n: original payload length in bytes.
  ## backendId: predictor backend marker used for decode dispatch.
  ## adjustedIndividual: adjustedIndividual stream before RLE packing.
  var
    packedAdjustedIndividual: ByteSeq = encodeRle(adjustedIndividual)
  result = packMbOnvPayloadPacked(cfg, n, backendId, packedAdjustedIndividual)
