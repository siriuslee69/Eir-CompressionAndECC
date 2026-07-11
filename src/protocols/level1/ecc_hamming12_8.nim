## -----------------------------------------------------------
## Hamming 12/8 <- single-bit correction for each source byte
## -----------------------------------------------------------

import ../level0/types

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

proc bitAt(v: uint16, p: int): uint16 =
  result = (v shr (p - 1)) and 1'u16

proc setBit(v: var uint16, p: int, b: uint16) =
  if b == 0'u16:
    v = v and (not (1'u16 shl (p - 1)))
  else:
    v = v or (1'u16 shl (p - 1))

proc encodeByteHamming(b: uint8): uint16 =
  var
    cw: uint16 = 0'u16
    d0: uint16 = uint16((b shr 0) and 1'u8)
    d1: uint16 = uint16((b shr 1) and 1'u8)
    d2: uint16 = uint16((b shr 2) and 1'u8)
    d3: uint16 = uint16((b shr 3) and 1'u8)
    d4: uint16 = uint16((b shr 4) and 1'u8)
    d5: uint16 = uint16((b shr 5) and 1'u8)
    d6: uint16 = uint16((b shr 6) and 1'u8)
    d7: uint16 = uint16((b shr 7) and 1'u8)
    p1: uint16
    p2: uint16
    p4: uint16
    p8: uint16
  setBit(cw, 3, d0)
  setBit(cw, 5, d1)
  setBit(cw, 6, d2)
  setBit(cw, 7, d3)
  setBit(cw, 9, d4)
  setBit(cw, 10, d5)
  setBit(cw, 11, d6)
  setBit(cw, 12, d7)
  p1 = bitAt(cw, 3) xor bitAt(cw, 5) xor bitAt(cw, 7) xor bitAt(cw, 9) xor bitAt(cw, 11)
  p2 = bitAt(cw, 3) xor bitAt(cw, 6) xor bitAt(cw, 7) xor bitAt(cw, 10) xor bitAt(cw, 11)
  p4 = bitAt(cw, 5) xor bitAt(cw, 6) xor bitAt(cw, 7) xor bitAt(cw, 12)
  p8 = bitAt(cw, 9) xor bitAt(cw, 10) xor bitAt(cw, 11) xor bitAt(cw, 12)
  setBit(cw, 1, p1)
  setBit(cw, 2, p2)
  setBit(cw, 4, p4)
  setBit(cw, 8, p8)
  result = cw

proc decodeByteHamming(cwIn: uint16): tuple[b: uint8, corrected: bool, ok: bool] =
  var
    cw: uint16 = cwIn
    s1: uint16
    s2: uint16
    s4: uint16
    s8: uint16
    syndrome: int = 0
    b: uint8 = 0'u8
  s1 = bitAt(cw, 1) xor bitAt(cw, 3) xor bitAt(cw, 5) xor bitAt(cw, 7) xor bitAt(cw, 9) xor bitAt(cw, 11)
  s2 = bitAt(cw, 2) xor bitAt(cw, 3) xor bitAt(cw, 6) xor bitAt(cw, 7) xor bitAt(cw, 10) xor bitAt(cw, 11)
  s4 = bitAt(cw, 4) xor bitAt(cw, 5) xor bitAt(cw, 6) xor bitAt(cw, 7) xor bitAt(cw, 12)
  s8 = bitAt(cw, 8) xor bitAt(cw, 9) xor bitAt(cw, 10) xor bitAt(cw, 11) xor bitAt(cw, 12)
  syndrome = int(s1) + int(s2) * 2 + int(s4) * 4 + int(s8) * 8
  if syndrome > 0:
    if syndrome <= 12:
      cw = cw xor (1'u16 shl (syndrome - 1))
      result.corrected = true
    else:
      result.ok = false
      return
  b = b or uint8(bitAt(cw, 3) shl 0)
  b = b or uint8(bitAt(cw, 5) shl 1)
  b = b or uint8(bitAt(cw, 6) shl 2)
  b = b or uint8(bitAt(cw, 7) shl 3)
  b = b or uint8(bitAt(cw, 9) shl 4)
  b = b or uint8(bitAt(cw, 10) shl 5)
  b = b or uint8(bitAt(cw, 11) shl 6)
  b = b or uint8(bitAt(cw, 12) shl 7)
  result.b = b
  result.ok = true

## encodeHamming12_8: encode each byte as a 12-bit code word.
## bs: input bytes.
proc encodeHamming12_8*(bs: ByteSeq): ByteSeq =
  var
    rs: ByteSeq = @[]
    i: int = 0
    cw: uint16 = 0'u16
  appendU32Le(rs, uint32(bs.len))
  i = 0
  while i < bs.len:
    cw = encodeByteHamming(bs[i])
    rs.add(uint8(cw and 0xff'u16))
    rs.add(uint8((cw shr 8) and 0x0f'u16))
    i = i + 1
  result = rs

## decodeHamming12_8: decode Hamming 12/8 payload.
## bs: encoded bytes.
proc decodeHamming12_8*(bs: ByteSeq): EccDecodeReport =
  var
    n: int = 0
    targetLen: int = 0
    i: int = 0
    cw: uint16 = 0'u16
    d: tuple[b: uint8, corrected: bool, ok: bool]
  n = bs.len
  if n < 4:
    result.ok = false
    result.err = "hamming payload too short"
    return
  targetLen = int(readU32Le(bs, 0))
  if n != 4 + targetLen * 2:
    result.ok = false
    result.err = "hamming payload length mismatch"
    return
  result.payload.setLen(targetLen)
  i = 0
  while i < targetLen:
    cw = uint16(bs[4 + i * 2]) or (uint16(bs[4 + i * 2 + 1]) shl 8)
    d = decodeByteHamming(cw)
    if not d.ok:
      result.ok = false
      result.err = "hamming decode failure at index " & $i
      return
    result.payload[i] = d.b
    if d.corrected:
      result.correctedBits = result.correctedBits + 1
    i = i + 1
  result.ok = true
