## ---------------------------------------------------
## Parity ECC <- low-cost per-block parity protection
## ---------------------------------------------------

import ../level0/types

const
  defaultParityBlockLen* = 32

proc appendU32Le(bs: var ByteSeq, v: uint32) =
  bs.add(uint8(v and 0xff'u32))
  bs.add(uint8((v shr 8) and 0xff'u32))
  bs.add(uint8((v shr 16) and 0xff'u32))
  bs.add(uint8((v shr 24) and 0xff'u32))

proc readU32Le(bs: ByteSeq, o: int): uint32 =
  var
    v: uint32 = 0'u32
  v = v or uint32(bs[o])
  v = v or (uint32(bs[o + 1]) shl 8)
  v = v or (uint32(bs[o + 2]) shl 16)
  v = v or (uint32(bs[o + 3]) shl 24)
  result = v

proc blockParity(bs: ByteSeq, o: int, l: int): uint8 =
  var
    p: uint8 = 0'u8
    i: int = 0
  i = 0
  while i < l:
    p = p xor bs[o + i]
    i = i + 1
  result = p

## encodeParity: attach per-block parity bytes.
## bs: source bytes.
## blockLen: block size for parity checks.
proc encodeParity*(bs: ByteSeq, blockLen: int = defaultParityBlockLen): ByteSeq =
  var
    rs: ByteSeq = @[]
    i: int = 0
    l: int = 0
    n: int = 0
    blocks: int = 0
  if blockLen <= 0 or blockLen > int(high(uint8)):
    result = @[]
    return
  appendU32Le(rs, uint32(bs.len))
  rs.add(uint8(blockLen))
  rs.add(bs)
  n = bs.len
  if n == 0:
    result = rs
    return
  blocks = (n + blockLen - 1) div blockLen
  i = 0
  while i < blocks:
    l = blockLen
    if i * blockLen + l > n:
      l = n - i * blockLen
    rs.add(blockParity(bs, i * blockLen, l))
    i = i + 1
  result = rs

## decodeParity: verify per-block parity bytes.
## bs: encoded payload.
proc decodeParity*(bs: ByteSeq): EccDecodeReport =
  var
    n: int = 0
    targetLen: int = 0
    blockLen: int = 0
    blocks: int = 0
    parityOffset: int = 0
    i: int = 0
    l: int = 0
    p: uint8 = 0'u8
  n = bs.len
  if n < 5:
    result.ok = false
    result.err = "parity payload too short"
    return
  targetLen = int(readU32Le(bs, 0))
  blockLen = int(bs[4])
  if blockLen <= 0:
    result.ok = false
    result.err = "parity block length invalid"
    return
  if n < 5 + targetLen:
    result.ok = false
    result.err = "parity payload missing data bytes"
    return
  result.payload = bs[5 ..< 5 + targetLen]
  if targetLen == 0:
    result.ok = (n == 5)
    if not result.ok:
      result.err = "parity payload has trailing bytes"
    return
  blocks = (targetLen + blockLen - 1) div blockLen
  parityOffset = 5 + targetLen
  if n != parityOffset + blocks:
    result.ok = false
    result.err = "parity byte count mismatch"
    return
  i = 0
  while i < blocks:
    l = blockLen
    if i * blockLen + l > targetLen:
      l = targetLen - i * blockLen
    p = blockParity(result.payload, i * blockLen, l)
    if p != bs[parityOffset + i]:
      result.ok = false
      result.err = "parity mismatch at block " & $i
      return
    i = i + 1
  result.ok = true
