## -------------------------------------------------------------
## MBnvPSO Codec Common <- shared packet/rng helpers and packing
## -------------------------------------------------------------

import ../../level0/types
import ../../level1/compression_rle
import ./types

const
  ## mbNvPsoSignature: payload signature tag for MBnvPSO packets.
  mbNvPsoSignature* : array[4, uint8] = [69'u8, 80'u8, 77'u8, 50'u8] ## "EPM2"
  mbNvPsoHeaderLen* = 20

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

proc initRng*(seed: uint64): MbNvRng =
  ## seed: requested deterministic seed.
  result.s = seed
  if result.s == 0'u64:
    result.s = 0x9E37_79B9_7F4A_7C15'u64

proc nextU64*(r: var MbNvRng): uint64 =
  ## r: mutable xorshift rng state.
  var
    x: uint64 = r.s
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  r.s = x
  result = x

proc nextU8*(r: var MbNvRng): uint8 =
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

proc randomMaskByThreshold*(r: var MbNvRng, t: uint8): uint8 =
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

proc randomMaskByProb*(r: var MbNvRng, p: float64): uint8 =
  ## r: mutable rng state.
  ## p: probability of setting each bit.
  result = randomMaskByThreshold(r, probToThreshold(p))

proc packMbNvPayloadPacked*(cfg: MbNvPsoConfig, n: int, packedAdjustedIndividual: ByteSeq): ByteSeq =
  ## cfg: MBnvPSO config used during encoding.
  ## n: original payload length in bytes.
  ## packedAdjustedIndividual: pre-compressed adjusted stream.
  result = @[]
  appendSignature(result, mbNvPsoSignature)
  appendU64Le(result, uint64(n))
  appendU64Le(result, cfg.seed)
  result.add(packedAdjustedIndividual)

proc packMbNvPayload*(cfg: MbNvPsoConfig, n: int, adjustedIndividual: ByteSeq): ByteSeq =
  ## cfg: MBnvPSO config used during encoding.
  ## n: original payload length in bytes.
  ## adjustedIndividual: adjustedIndividual stream before RLE packing.
  var
    packedAdjustedIndividual: ByteSeq = encodeRle(adjustedIndividual)
  result = packMbNvPayloadPacked(cfg, n, packedAdjustedIndividual)

