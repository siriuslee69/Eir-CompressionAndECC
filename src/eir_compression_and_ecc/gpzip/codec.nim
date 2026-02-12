## ------------------------------------------------------------------
## GP-Zip Codec <- program-bank predictor selection + RLE residuals
## ------------------------------------------------------------------

import ../level0/types
import ../level1/compression_rle

const
  ## Four-byte marker at the start of every GP-Zip payload.
  gpZipSignature: array[4, uint8] = [69'u8, 71'u8, 80'u8, 49'u8] ## "EGP1"
  ## Number of bytes in one predictor-selection window.
  gpZipWindowBytes = 256
  ## Number of candidate predictor programs evaluated per window.
  gpProgramCount = 8

## Writes the fixed GP-Zip format signature to an output buffer.
proc appendSignature(bs: var ByteSeq, signatureBytes: array[4, uint8]) =
  var
    i: int = 0
  i = 0
  while i < 4:
    bs.add(signatureBytes[i])
    i = i + 1

## Returns true when the input starts with the expected format signature.
proc hasSignature(bs: ByteSeq, signatureBytes: array[4, uint8]): bool =
  var
    i: int = 0
  if bs.len < 4:
    return false
  i = 0
  while i < 4:
    if bs[i] != signatureBytes[i]:
      return false
    i = i + 1
  result = true

## Appends a 16-bit unsigned integer in little-endian byte order.
proc appendU16Le(bs: var ByteSeq, v: uint16) =
  bs.add(uint8(v and 0xff'u16))
  bs.add(uint8((v shr 8) and 0xff'u16))

## Reads a 16-bit unsigned integer in little-endian byte order.
proc readU16Le(bs: ByteSeq, o: int): uint16 =
  var
    v: uint16 = 0'u16
  v = v or uint16(bs[o])
  v = v or (uint16(bs[o + 1]) shl 8)
  result = v

## Appends a 32-bit unsigned integer in little-endian byte order.
proc appendU32Le(bs: var ByteSeq, v: uint32) =
  bs.add(uint8(v and 0xff'u32))
  bs.add(uint8((v shr 8) and 0xff'u32))
  bs.add(uint8((v shr 16) and 0xff'u32))
  bs.add(uint8((v shr 24) and 0xff'u32))

## Reads a 32-bit unsigned integer in little-endian byte order.
proc readU32Le(bs: ByteSeq, o: int): uint32 =
  var
    v: uint32 = 0'u32
  v = v or uint32(bs[o])
  v = v or (uint32(bs[o + 1]) shl 8)
  v = v or (uint32(bs[o + 2]) shl 16)
  v = v or (uint32(bs[o + 3]) shl 24)
  result = v

## Appends a 64-bit unsigned integer in little-endian byte order.
proc appendU64Le(bs: var ByteSeq, v: uint64) =
  var
    i: int = 0
  i = 0
  while i < 8:
    bs.add(uint8((v shr (i * 8)) and 0xff'u64))
    i = i + 1

## Reads a 64-bit unsigned integer in little-endian byte order.
proc readU64Le(bs: ByteSeq, o: int): uint64 =
  var
    i: int = 0
    v: uint64 = 0'u64
  i = 0
  while i < 8:
    v = v or (uint64(bs[o + i]) shl (i * 8))
    i = i + 1
  result = v

## Wraps signed arithmetic back to one byte.
proc wrapByte(v: int32): uint8 =
  result = uint8(v and 0xff'i32)

## Executes one predictor program for one byte position.
##
## The program id selects one deterministic formula based on
## a short history of prior decoded bytes.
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

## Scores a residual byte. Lower residuals get higher scores.
## This biases window selection toward predictors that produce
## more compressible residual streams.
proc residualScore(residual: uint8): int =
  if residual == 0'u8:
    return 6
  if residual <= 2'u8:
    return 3
  if residual <= 8'u8:
    return 1
  result = 0

## Evaluates all predictor programs for one window and returns
## the best program id for the current history context.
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

## Encodes input bytes using per-window predictor selection and RLE residuals.
##
## Steps:
## 1. For each window, pick the best predictor id.
## 2. Write residual bytes as XOR(actual, predicted).
## 3. RLE-compress residual stream.
## 4. Store signature + length + window metadata + program id table.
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
  appendSignature(result, gpZipSignature)
  appendU64Le(result, uint64(n))
  appendU16Le(result, uint16(gpZipWindowBytes))
  appendU32Le(result, uint32(windowCount))
  result.add(programIds)
  result.add(packed)

## Decodes GP-Zip payload back to original bytes.
##
## Steps:
## 1. Validate signature/header and metadata consistency.
## 2. RLE-decode residual stream.
## 3. Rebuild bytes using stored predictor id per window.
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
  if not hasSignature(bs, gpZipSignature):
    return (false, outBs, "gpzip invalid format signature")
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
