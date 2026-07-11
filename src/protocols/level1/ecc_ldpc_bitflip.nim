## -------------------------------------------------------------------
## LDPC BitFlip <- sparse parity-check with syndrome-guided correction
## -------------------------------------------------------------------

import ../level0/types

const
  ldpcDataBits = 8
  ldpcParityBits = 8
  ldpcCodeBits = ldpcDataBits + ldpcParityBits
  ldpcMaxIters* = 8

  # Each row mask selects data bits for the row parity equation.
  ldpcRowMasks: array[ldpcParityBits, uint8] = [
    0b00001011'u8,
    0b00010110'u8,
    0b00101100'u8,
    0b01011000'u8,
    0b10110000'u8,
    0b01100001'u8,
    0b11000010'u8,
    0b10000101'u8
  ]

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

proc parityBit(v: uint8): uint8 =
  var
    x: uint8 = v
  x = x xor (x shr 4)
  x = x xor (x shr 2)
  x = x xor (x shr 1)
  result = x and 1'u8

proc bitAt16(cw: uint16, p: int): uint8 =
  result = uint8((cw shr p) and 1'u16)

proc flipBit16(cw: var uint16, p: int) =
  cw = cw xor (1'u16 shl p)

proc encodeByteLdpc(b: uint8): uint16 =
  var
    cw: uint16 = uint16(b)
    i: int = 0
    p: uint8 = 0'u8
  i = 0
  while i < ldpcParityBits:
    p = parityBit(b and ldpcRowMasks[i])
    if p == 1'u8:
      cw = cw or (1'u16 shl (ldpcDataBits + i))
    i = i + 1
  result = cw

proc checkRowUnsatisfied(cw: uint16, row: int): bool =
  var
    m: uint8 = ldpcRowMasks[row]
    i: int = 0
    s: uint8 = 0'u8
  i = 0
  while i < ldpcDataBits:
    if ((m shr i) and 1'u8) == 1'u8:
      s = s xor bitAt16(cw, i)
    i = i + 1
  s = s xor bitAt16(cw, ldpcDataBits + row)
  result = (s != 0'u8)

proc allSyndromeClear(cw: uint16): bool =
  var
    row: int = 0
  row = 0
  while row < ldpcParityBits:
    if checkRowUnsatisfied(cw, row):
      return false
    row = row + 1
  result = true

proc voteCounts(cw: uint16, counts: var array[ldpcCodeBits, int]): int =
  var
    row: int = 0
    bit: int = 0
    m: uint8 = 0'u8
    unsatisfied: int = 0
  row = 0
  while row < ldpcParityBits:
    if checkRowUnsatisfied(cw, row):
      unsatisfied = unsatisfied + 1
      m = ldpcRowMasks[row]
      bit = 0
      while bit < ldpcDataBits:
        if ((m shr bit) and 1'u8) == 1'u8:
          counts[bit] = counts[bit] + 1
        bit = bit + 1
      counts[ldpcDataBits + row] = counts[ldpcDataBits + row] + 1
    row = row + 1
  result = unsatisfied

proc chooseFlipIndex(counts: array[ldpcCodeBits, int]): int =
  var
    bestDataIdx: int = -1
    bestDataVotes: int = -1
    bestAnyIdx: int = -1
    bestAnyVotes: int = -1
    i: int = 0
  i = 0
  while i < ldpcCodeBits:
    if counts[i] > bestAnyVotes:
      bestAnyVotes = counts[i]
      bestAnyIdx = i
    if i < ldpcDataBits and counts[i] > bestDataVotes:
      bestDataVotes = counts[i]
      bestDataIdx = i
    i = i + 1
  if bestDataVotes >= 2:
    return bestDataIdx
  result = bestAnyIdx

proc findSingleBitCorrection(cw: uint16): int =
  ## cw: received codeword with a non-zero syndrome.
  var
    candidate: uint16 = 0'u16
    bit: int = 0
  while bit < ldpcCodeBits:
    candidate = cw
    flipBit16(candidate, bit)
    if allSyndromeClear(candidate):
      return bit
    bit = bit + 1
  result = -1

proc decodeCodewordLdpc(cwIn: uint16, maxIters: int): tuple[ok: bool, b: uint8, correctedBits: int] =
  var
    cw: uint16 = cwIn
    iter: int = 0
    counts: array[ldpcCodeBits, int]
    i: int = 0
    unsatisfied: int = 0
    flipIdx: int = -1
  if allSyndromeClear(cw):
    result.ok = true
    result.b = uint8(cw and 0xff'u16)
    return
  flipIdx = findSingleBitCorrection(cw)
  if flipIdx >= 0:
    flipBit16(cw, flipIdx)
    result.ok = true
    result.b = uint8(cw and 0xff'u16)
    result.correctedBits = 1
    return
  iter = 0
  while iter < maxIters:
    i = 0
    while i < ldpcCodeBits:
      counts[i] = 0
      i = i + 1
    unsatisfied = voteCounts(cw, counts)
    if unsatisfied == 0:
      result.ok = true
      result.b = uint8(cw and 0xff'u16)
      return
    flipIdx = chooseFlipIndex(counts)
    if flipIdx < 0:
      break
    if counts[flipIdx] <= 0:
      break
    flipBit16(cw, flipIdx)
    result.correctedBits = result.correctedBits + 1
    if allSyndromeClear(cw):
      result.ok = true
      result.b = uint8(cw and 0xff'u16)
      return
    iter = iter + 1
  result.ok = false

## encodeLdpcBitFlip: encode each byte into a 16-bit sparse parity codeword.
## bs: input payload.
proc encodeLdpcBitFlip*(bs: ByteSeq): ByteSeq =
  var
    rs: ByteSeq = @[]
    i: int = 0
    cw: uint16 = 0'u16
  appendU32Le(rs, uint32(bs.len))
  rs.add(uint8(ldpcMaxIters))
  i = 0
  while i < bs.len:
    cw = encodeByteLdpc(bs[i])
    rs.add(uint8(cw and 0xff'u16))
    rs.add(uint8((cw shr 8) and 0xff'u16))
    i = i + 1
  result = rs

## decodeLdpcBitFlip: decode sparse parity codewords with syndrome-guided flips.
## bs: encoded payload.
proc decodeLdpcBitFlip*(bs: ByteSeq): EccDecodeReport =
  var
    n: int = bs.len
    targetLen: int = 0
    maxIters: int = 0
    i: int = 0
    cw: uint16 = 0'u16
    dec: tuple[ok: bool, b: uint8, correctedBits: int]
  if n < 5:
    result.ok = false
    result.err = "ldpc payload too short"
    return
  targetLen = int(readU32Le(bs, 0))
  maxIters = int(bs[4])
  if maxIters <= 0:
    maxIters = ldpcMaxIters
  if n != 5 + targetLen * 2:
    result.ok = false
    result.err = "ldpc payload length mismatch"
    return
  result.payload.setLen(targetLen)
  i = 0
  while i < targetLen:
    cw = uint16(bs[5 + i * 2]) or (uint16(bs[5 + i * 2 + 1]) shl 8)
    dec = decodeCodewordLdpc(cw, maxIters)
    if not dec.ok:
      result.ok = false
      result.err = "ldpc decode failure at index " & $i
      return
    result.payload[i] = dec.b
    result.correctedBits = result.correctedBits + dec.correctedBits
    i = i + 1
  result.ok = true
