## ------------------------------------------------------------------
## GP-Zip Codec <- program-bank predictor selection + RLE residuals
## ------------------------------------------------------------------

import ../level0/types
import ../level1/compression_rle

const
  gpZipMagic: array[4, uint8] = [69'u8, 71'u8, 80'u8, 49'u8] ## "EGP1"
  gpZipWindowBytes = 256
  gpProgramCount = 8

proc appendMagic(bs: var ByteSeq, magic: array[4, uint8]) =
  var
    i: int = 0
  i = 0
  while i < 4:
    bs.add(magic[i])
    i = i + 1

proc hasMagic(bs: ByteSeq, magic: array[4, uint8]): bool =
  var
    i: int = 0
  if bs.len < 4:
    return false
  i = 0
  while i < 4:
    if bs[i] != magic[i]:
      return false
    i = i + 1
  result = true

proc appendU16Le(bs: var ByteSeq, v: uint16) =
  bs.add(uint8(v and 0xff'u16))
  bs.add(uint8((v shr 8) and 0xff'u16))

proc readU16Le(bs: ByteSeq, o: int): uint16 =
  var
    v: uint16 = 0'u16
  v = v or uint16(bs[o])
  v = v or (uint16(bs[o + 1]) shl 8)
  result = v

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

proc appendU64Le(bs: var ByteSeq, v: uint64) =
  var
    i: int = 0
  i = 0
  while i < 8:
    bs.add(uint8((v shr (i * 8)) and 0xff'u64))
    i = i + 1

proc readU64Le(bs: ByteSeq, o: int): uint64 =
  var
    i: int = 0
    v: uint64 = 0'u64
  i = 0
  while i < 8:
    v = v or (uint64(bs[o + i]) shl (i * 8))
    i = i + 1
  result = v

proc wrapByte(v: int32): uint8 =
  result = uint8(v and 0xff'i32)

proc gpPredict(programId: int, p1: uint8, p2: uint8, p3: uint8, p4: uint8): uint8 =
  case programId
  of 0:
    result = p1
  of 1:
    result = p1 xor p2
  of 2:
    result = wrapByte(int32(p1) + int32(p2))
  of 3:
    result = wrapByte(int32(p1) + ((int32(p1) - int32(p2)) div 2'i32))
  of 4:
    result = uint8((int(p1) + int(p2) + int(p3)) div 3)
  of 5:
    result = wrapByte(int32(p1) + int32(p2 xor p3))
  of 6:
    result = wrapByte(int32(p1) + (int32(p1) - int32(p3)))
  of 7:
    result = (p1 and p2) or ((not p1) and p3)
  else:
    result = p1 xor p4

proc residualScore(residual: uint8): int =
  if residual == 0'u8:
    return 6
  if residual <= 2'u8:
    return 3
  if residual <= 8'u8:
    return 1
  result = 0

proc chooseProgramForWindow(bs: ByteSeq, startIdx: int, stopIdx: int, p1: uint8, p2: uint8, p3: uint8, p4: uint8): int =
  var
    bestProgram: int = 0
    bestScore: int = -1
    programId: int = 0
    score: int = 0
    i: int = 0
    b: uint8 = 0'u8
    residual: uint8 = 0'u8
    tp1: uint8 = 0'u8
    tp2: uint8 = 0'u8
    tp3: uint8 = 0'u8
    tp4: uint8 = 0'u8
    pred: uint8 = 0'u8
  programId = 0
  while programId < gpProgramCount:
    score = 0
    tp1 = p1
    tp2 = p2
    tp3 = p3
    tp4 = p4
    i = startIdx
    while i < stopIdx:
      b = bs[i]
      pred = gpPredict(programId, tp1, tp2, tp3, tp4)
      residual = b xor pred
      score = score + residualScore(residual)
      tp4 = tp3
      tp3 = tp2
      tp2 = tp1
      tp1 = b
      i = i + 1
    if score > bestScore:
      bestScore = score
      bestProgram = programId
    programId = programId + 1
  result = bestProgram

## encodeGpZip: GP-style predictor-bank compression with RLE residuals.
proc encodeGpZip*(bs: ByteSeq): ByteSeq =
  var
    n: int = bs.len
    windowCount: int = 0
    residual: ByteSeq = newSeq[uint8](n)
    programIds: ByteSeq = @[]
    startIdx: int = 0
    stopIdx: int = 0
    w: int = 0
    i: int = 0
    programId: int = 0
    packed: ByteSeq = @[]
    p1: uint8 = 0'u8
    p2: uint8 = 0'u8
    p3: uint8 = 0'u8
    p4: uint8 = 0'u8
    pred: uint8 = 0'u8
    b: uint8 = 0'u8
  if n == 0:
    windowCount = 0
  else:
    windowCount = (n + gpZipWindowBytes - 1) div gpZipWindowBytes
  programIds = newSeq[uint8](windowCount)
  w = 0
  while w < windowCount:
    startIdx = w * gpZipWindowBytes
    stopIdx = startIdx + gpZipWindowBytes
    if stopIdx > n:
      stopIdx = n
    programId = chooseProgramForWindow(bs, startIdx, stopIdx, p1, p2, p3, p4)
    programIds[w] = uint8(programId)
    i = startIdx
    while i < stopIdx:
      b = bs[i]
      pred = gpPredict(programId, p1, p2, p3, p4)
      residual[i] = b xor pred
      p4 = p3
      p3 = p2
      p2 = p1
      p1 = b
      i = i + 1
    w = w + 1
  packed = encodeRle(residual)
  result = @[]
  appendMagic(result, gpZipMagic)
  appendU64Le(result, uint64(n))
  appendU16Le(result, uint16(gpZipWindowBytes))
  appendU32Le(result, uint32(windowCount))
  result.add(programIds)
  result.add(packed)

## decodeGpZip: reverse GP-style predictor-bank compression.
proc decodeGpZip*(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  var
    n: int = bs.len
    targetLen: int = 0
    windowSize: int = 0
    windowCount: int = 0
    expectedWindows: int = 0
    headerLen: int = 0
    programIds: ByteSeq = @[]
    packed: ByteSeq = @[]
    rleDecoded: tuple[ok: bool, payload: ByteSeq, err: string]
    outBs: ByteSeq = @[]
    p1: uint8 = 0'u8
    p2: uint8 = 0'u8
    p3: uint8 = 0'u8
    p4: uint8 = 0'u8
    w: int = 0
    startIdx: int = 0
    stopIdx: int = 0
    i: int = 0
    programId: int = 0
    pred: uint8 = 0'u8
    b: uint8 = 0'u8
  if n < 18:
    return (false, outBs, "gpzip payload too short")
  if not hasMagic(bs, gpZipMagic):
    return (false, outBs, "gpzip invalid magic")
  targetLen = int(readU64Le(bs, 4))
  windowSize = int(readU16Le(bs, 12))
  windowCount = int(readU32Le(bs, 14))
  if windowSize <= 0:
    return (false, outBs, "gpzip invalid window size")
  if targetLen == 0:
    expectedWindows = 0
  else:
    expectedWindows = (targetLen + windowSize - 1) div windowSize
  if windowCount != expectedWindows:
    return (false, outBs, "gpzip window count mismatch")
  headerLen = 18 + windowCount
  if n < headerLen:
    return (false, outBs, "gpzip header truncated")
  programIds = bs[18 ..< headerLen]
  packed = bs[headerLen .. ^1]
  rleDecoded = decodeRle(packed)
  if not rleDecoded.ok:
    return (false, outBs, "gpzip residual decode failed: " & rleDecoded.err)
  if rleDecoded.payload.len != targetLen:
    return (false, outBs, "gpzip residual length mismatch")
  outBs = newSeq[uint8](targetLen)
  w = 0
  while w < windowCount:
    programId = int(programIds[w])
    if programId < 0 or programId >= gpProgramCount:
      return (false, outBs, "gpzip invalid program id")
    startIdx = w * windowSize
    stopIdx = startIdx + windowSize
    if stopIdx > targetLen:
      stopIdx = targetLen
    i = startIdx
    while i < stopIdx:
      pred = gpPredict(programId, p1, p2, p3, p4)
      b = rleDecoded.payload[i] xor pred
      outBs[i] = b
      p4 = p3
      p3 = p2
      p2 = p1
      p1 = b
      i = i + 1
    w = w + 1
  result = (true, outBs, "")
