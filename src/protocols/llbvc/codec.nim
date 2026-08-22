## ----------------------------------------------------------
## L-LBVC Codec <- simplified motion + residual video coding
## ----------------------------------------------------------

import ../level0/types
import ../level1/compression_rle
import ./types
when defined(amd64) or defined(i386):
  import simd_nexus/sequences/byte_streams

const
  llbvcMagic: array[4, uint8] = [69'u8, 76'u8, 66'u8, 49'u8] ## "ELB1"
  frameKey: uint8 = 0'u8
  frameInter: uint8 = 1'u8

type
  MotionVec = object
    dx: int
    dy: int

proc appendU16Le(bs: var ByteSeq, v: uint16) =
  bs.add(uint8(v and 0xff'u16))
  bs.add(uint8((v shr 8) and 0xff'u16))

proc appendU32Le(bs: var ByteSeq, v: uint32) =
  bs.add(uint8(v and 0xff'u32))
  bs.add(uint8((v shr 8) and 0xff'u32))
  bs.add(uint8((v shr 16) and 0xff'u32))
  bs.add(uint8((v shr 24) and 0xff'u32))

proc appendU64Le(bs: var ByteSeq, v: uint64) =
  var
    i: int = 0
  i = 0
  while i < 8:
    bs.add(uint8((v shr (i * 8)) and 0xff'u64))
    i = i + 1

proc readU16Le(bs: ByteSeq, o: int): uint16 =
  var
    v: uint16 = 0'u16
  v = v or uint16(bs[o])
  v = v or (uint16(bs[o + 1]) shl 8)
  result = v

proc readU32Le(bs: ByteSeq, o: int): uint32 =
  var
    v: uint32 = 0'u32
  v = v or uint32(bs[o])
  v = v or (uint32(bs[o + 1]) shl 8)
  v = v or (uint32(bs[o + 2]) shl 16)
  v = v or (uint32(bs[o + 3]) shl 24)
  result = v

proc readU64Le(bs: ByteSeq, o: int): uint64 =
  var
    v: uint64 = 0'u64
    i: int = 0
  i = 0
  while i < 8:
    v = v or (uint64(bs[o + i]) shl (i * 8))
    i = i + 1
  result = v

proc appendMagic(bs: var ByteSeq) =
  var
    i: int = 0
  i = 0
  while i < llbvcMagic.len:
    bs.add(llbvcMagic[i])
    i = i + 1

proc hasMagic(bs: ByteSeq): bool =
  var
    i: int = 0
  if bs.len < llbvcMagic.len:
    return false
  i = 0
  while i < llbvcMagic.len:
    if bs[i] != llbvcMagic[i]:
      return false
    i = i + 1
  result = true

proc clampInt(v: int, lo: int, hi: int): int =
  if v < lo:
    return lo
  if v > hi:
    return hi
  result = v

proc frameLen(cfg: LlBvcConfig): int =
  result = cfg.width * cfg.height * cfg.channels

proc fitsFrameLen(cfg: LlBvcConfig): bool =
  if cfg.width > high(int) div cfg.height: return false
  let pixels = cfg.width * cfg.height
  result = cfg.channels <= high(int) div pixels

proc pixelIndex(cfg: LlBvcConfig, x: int, y: int, c: int): int =
  result = ((y * cfg.width) + x) * cfg.channels + c

proc blockGrid(cfg: LlBvcConfig): tuple[bx: int, by: int, count: int] =
  var
    bx: int = 0
    by: int = 0
  bx = (cfg.width + cfg.blockSize - 1) div cfg.blockSize
  by = (cfg.height + cfg.blockSize - 1) div cfg.blockSize
  result = (bx, by, bx * by)

proc blockIndexFromPixel(x: int, y: int, blocksX: int, blockSize: int): int =
  result = (y div blockSize) * blocksX + (x div blockSize)

proc absDiff(a: uint8, b: uint8): int =
  if a >= b:
    return int(a - b)
  result = int(b - a)

proc blockSadScalar(curr: ByteSeq, prev: ByteSeq, cfg: LlBvcConfig, x0: int, y0: int, dx: int, dy: int): int =
  var
    x1: int = 0
    y1: int = 0
    x2: int = 0
    y2: int = 0
    c: int = 0
    i1: int = 0
    i2: int = 0
    sad: int = 0
    yEnd: int = 0
    xEnd: int = 0
  yEnd = min(y0 + cfg.blockSize, cfg.height)
  xEnd = min(x0 + cfg.blockSize, cfg.width)
  y1 = y0
  while y1 < yEnd:
    x1 = x0
    while x1 < xEnd:
      x2 = clampInt(x1 + dx, 0, cfg.width - 1)
      y2 = clampInt(y1 + dy, 0, cfg.height - 1)
      c = 0
      while c < cfg.channels:
        i1 = pixelIndex(cfg, x1, y1, c)
        i2 = pixelIndex(cfg, x2, y2, c)
        sad = sad + absDiff(curr[i1], prev[i2])
        c = c + 1
      x1 = x1 + 1
    y1 = y1 + 1
  result = sad

proc blockSadSse2(curr: ByteSeq, prev: ByteSeq, cfg: LlBvcConfig, x0: int, y0: int, dx: int, dy: int): int =
  ## SSE2 byte SAD for grayscale blocks; scalar fallback handles packed channels/edges.
  if cfg.channels != 1:
    return blockSadScalar(curr, prev, cfg, x0, y0, dx, dy)
  var
    x: int = x0
    y: int = y0
    xEnd = min(x0 + cfg.blockSize, cfg.width)
    yEnd = min(y0 + cfg.blockSize, cfg.height)
    currentRow: int
    sourceRow: int
  while y < yEnd:
    currentRow = y * cfg.width
    sourceRow = clampInt(y + dy, 0, cfg.height - 1) * cfg.width
    x = x0
    while x + 16 <= xEnd and x + dx >= 0 and x + dx + 16 <= cfg.width:
      result += sadBytes16(curr, currentRow + x, prev, sourceRow + x + dx)
      x += 16
    while x < xEnd:
      result += absDiff(curr[currentRow + x], prev[sourceRow + clampInt(x + dx, 0, cfg.width - 1)])
      x += 1
    y += 1

proc blockSadAvx2(curr: ByteSeq, prev: ByteSeq, cfg: LlBvcConfig, x0: int, y0: int, dx: int, dy: int): int =
  ## AVX2 byte SAD for grayscale blocks; scalar fallback handles other layouts.
  when defined(eirEnableAvx2):
    if cfg.channels != 1:
      return blockSadScalar(curr, prev, cfg, x0, y0, dx, dy)
    var
      x: int = x0
      y: int = y0
      xEnd = min(x0 + cfg.blockSize, cfg.width)
      yEnd = min(y0 + cfg.blockSize, cfg.height)
      currentRow: int
      sourceRow: int
    while y < yEnd:
      currentRow = y * cfg.width
      sourceRow = clampInt(y + dy, 0, cfg.height - 1) * cfg.width
      x = x0
      while x + 32 <= xEnd and x + dx >= 0 and x + dx + 32 <= cfg.width:
        result += sadBytes32(curr, currentRow + x, prev, sourceRow + x + dx)
        x += 32
      while x < xEnd:
        result += absDiff(curr[currentRow + x], prev[sourceRow + clampInt(x + dx, 0, cfg.width - 1)])
        x += 1
      y += 1
  else:
    result = blockSadSse2(curr, prev, cfg, x0, y0, dx, dy)

proc motionSad(curr: ByteSeq, prev: ByteSeq, cfg: LlBvcConfig, x0, y0, dx, dy: int,
    backend: LlBvcBackend): int =
  case backend
  of llbvcScalar:
    result = blockSadScalar(curr, prev, cfg, x0, y0, dx, dy)
  of llbvcSse2:
    result = blockSadSse2(curr, prev, cfg, x0, y0, dx, dy)
  of llbvcAvx2:
    result = blockSadAvx2(curr, prev, cfg, x0, y0, dx, dy)

proc chooseBlockVectorExhaustive(curr: ByteSeq, prev: ByteSeq, cfg: LlBvcConfig,
    x0: int, y0: int, b: LlBvcBackend): MotionVec =
  var
    dx: int = 0
    dy: int = 0
    sad: int = 0
    bestSad: int = high(int)
    bestDx: int = 0
    bestDy: int = 0
  dy = -cfg.searchRadius
  while dy <= cfg.searchRadius:
    dx = -cfg.searchRadius
    while dx <= cfg.searchRadius:
      sad = motionSad(curr, prev, cfg, x0, y0, dx, dy, b)
      if sad < bestSad:
        bestSad = sad
        bestDx = dx
        bestDy = dy
      dx = dx + 1
    dy = dy + 1
  result.dx = bestDx
  result.dy = bestDy

proc chooseBlockVectorDiamond(curr: ByteSeq, prev: ByteSeq, cfg: LlBvcConfig,
    x0: int, y0: int, backend: LlBvcBackend): MotionVec =
  ## Large-diamond descent followed by a one-pixel refinement.
  const largePattern = [(0, -2), (-2, 0), (0, 0), (2, 0), (0, 2)]
  const smallPattern = [(-1, -1), (0, -1), (1, -1), (-1, 0), (0, 0),
    (1, 0), (-1, 1), (0, 1), (1, 1)]
  var center = MotionVec(dx: 0, dy: 0)
  var bestSad = motionSad(curr, prev, cfg, x0, y0, 0, 0, backend)
  var improved = true
  while improved:
    improved = false
    var next = center
    for offset in largePattern:
      let dx = center.dx + offset[0]
      let dy = center.dy + offset[1]
      if abs(dx) <= cfg.searchRadius and abs(dy) <= cfg.searchRadius:
        let sad = motionSad(curr, prev, cfg, x0, y0, dx, dy, backend)
        if sad < bestSad:
          bestSad = sad
          next = MotionVec(dx: dx, dy: dy)
          improved = true
    center = next
  for offset in smallPattern:
    let dx = center.dx + offset[0]
    let dy = center.dy + offset[1]
    if abs(dx) <= cfg.searchRadius and abs(dy) <= cfg.searchRadius:
      let sad = motionSad(curr, prev, cfg, x0, y0, dx, dy, backend)
      if sad < bestSad:
        bestSad = sad
        center = MotionVec(dx: dx, dy: dy)
  result = center

proc chooseBlockVector(curr: ByteSeq, prev: ByteSeq, cfg: LlBvcConfig, x0: int,
    y0: int, backend: LlBvcBackend): MotionVec =
  case cfg.search
  of llbvcDiamond:
    result = chooseBlockVectorDiamond(curr, prev, cfg, x0, y0, backend)
  of llbvcExhaustive:
    result = chooseBlockVectorExhaustive(curr, prev, cfg, x0, y0, backend)

proc computeInterResidual(curr: ByteSeq, prev: ByteSeq, cfg: LlBvcConfig, vectors: seq[MotionVec]): ByteSeq =
  var
    residual: ByteSeq = newSeq[uint8](curr.len)
    g: tuple[bx: int, by: int, count: int]
    x: int = 0
    y: int = 0
    c: int = 0
    blockIdx: int = 0
    dx: int = 0
    dy: int = 0
    sx: int = 0
    sy: int = 0
    iCurr: int = 0
    iPrev: int = 0
  g = blockGrid(cfg)
  y = 0
  while y < cfg.height:
    x = 0
    while x < cfg.width:
      blockIdx = blockIndexFromPixel(x, y, g.bx, cfg.blockSize)
      dx = vectors[blockIdx].dx
      dy = vectors[blockIdx].dy
      sx = clampInt(x + dx, 0, cfg.width - 1)
      sy = clampInt(y + dy, 0, cfg.height - 1)
      c = 0
      while c < cfg.channels:
        iCurr = pixelIndex(cfg, x, y, c)
        iPrev = pixelIndex(cfg, sx, sy, c)
        residual[iCurr] = curr[iCurr] xor prev[iPrev]
        c = c + 1
      x = x + 1
    y = y + 1
  result = residual

proc applyInterResidual(prev: ByteSeq, residual: ByteSeq, cfg: LlBvcConfig, vectors: seq[MotionVec]): ByteSeq =
  var
    outFrame: ByteSeq = newSeq[uint8](residual.len)
    g: tuple[bx: int, by: int, count: int]
    x: int = 0
    y: int = 0
    c: int = 0
    blockIdx: int = 0
    dx: int = 0
    dy: int = 0
    sx: int = 0
    sy: int = 0
    iCurr: int = 0
    iPrev: int = 0
  g = blockGrid(cfg)
  y = 0
  while y < cfg.height:
    x = 0
    while x < cfg.width:
      blockIdx = blockIndexFromPixel(x, y, g.bx, cfg.blockSize)
      dx = vectors[blockIdx].dx
      dy = vectors[blockIdx].dy
      sx = clampInt(x + dx, 0, cfg.width - 1)
      sy = clampInt(y + dy, 0, cfg.height - 1)
      c = 0
      while c < cfg.channels:
        iCurr = pixelIndex(cfg, x, y, c)
        iPrev = pixelIndex(cfg, sx, sy, c)
        outFrame[iCurr] = residual[iCurr] xor prev[iPrev]
        c = c + 1
      x = x + 1
    y = y + 1
  result = outFrame

proc validateCfg(cfg: LlBvcConfig): tuple[ok: bool, err: string] =
  if cfg.width <= 0 or cfg.height <= 0 or cfg.channels <= 0:
    return (false, "llbvc invalid frame geometry")
  if cfg.blockSize <= 0:
    return (false, "llbvc block size must be > 0")
  if cfg.searchRadius < 0:
    return (false, "llbvc search radius must be >= 0")
  if cfg.width > 65535 or cfg.height > 65535 or cfg.channels > 65535 or
      cfg.blockSize > 65535 or cfg.searchRadius > 127:
    return (false, "llbvc geometry exceeds wire format limits")
  if not fitsFrameLen(cfg):
    return (false, "llbvc frame geometry overflows host size")
  result = (true, "")

## encodeLlBvc: encode frame sequence with keyframe + inter residuals.
proc encodeLlBvc*(frames: seq[ByteSeq], cfg: LlBvcConfig, b: LlBvcBackend = llbvcScalar): tuple[ok: bool, payload: ByteSeq, err: string] =
  var
    v: tuple[ok: bool, err: string]
    expectedLen: int = 0
    outBs: ByteSeq = @[]
    i: int = 0
    g: tuple[bx: int, by: int, count: int]
    blockIdx: int = 0
    by: int = 0
    bx: int = 0
    x0: int = 0
    y0: int = 0
    vectors: seq[MotionVec] = @[]
    residual: ByteSeq = @[]
    residualPacked: ByteSeq = @[]
    keyPacked: ByteSeq = @[]
  v = validateCfg(cfg)
  if not v.ok:
    return (false, outBs, v.err)
  if frames.len == 0:
    return (false, outBs, "llbvc needs at least one frame")
  expectedLen = frameLen(cfg)
  i = 0
  while i < frames.len:
    if frames[i].len != expectedLen:
      return (false, outBs, "llbvc frame length mismatch")
    i = i + 1

  appendMagic(outBs)
  appendU16Le(outBs, uint16(cfg.width))
  appendU16Le(outBs, uint16(cfg.height))
  appendU16Le(outBs, uint16(cfg.channels))
  appendU16Le(outBs, uint16(cfg.blockSize))
  appendU16Le(outBs, uint16(cfg.searchRadius))
  appendU32Le(outBs, uint32(frames.len))

  i = 0
  while i < frames.len:
    if i == 0:
      keyPacked = encodeRle(frames[i])
      outBs.add(frameKey)
      appendU64Le(outBs, uint64(frames[i].len))
      appendU64Le(outBs, uint64(keyPacked.len))
      outBs.add(keyPacked)
    else:
      g = blockGrid(cfg)
      vectors = newSeq[MotionVec](g.count)
      by = 0
      while by < g.by:
        bx = 0
        while bx < g.bx:
          blockIdx = by * g.bx + bx
          x0 = bx * cfg.blockSize
          y0 = by * cfg.blockSize
          vectors[blockIdx] = chooseBlockVector(frames[i], frames[i - 1], cfg, x0, y0, b)
          bx = bx + 1
        by = by + 1
      residual = computeInterResidual(frames[i], frames[i - 1], cfg, vectors)
      residualPacked = encodeRle(residual)
      outBs.add(frameInter)
      appendU64Le(outBs, uint64(frames[i].len))
      appendU32Le(outBs, uint32(vectors.len))
      blockIdx = 0
      while blockIdx < vectors.len:
        outBs.add(cast[uint8](int8(vectors[blockIdx].dx)))
        outBs.add(cast[uint8](int8(vectors[blockIdx].dy)))
        blockIdx = blockIdx + 1
      appendU64Le(outBs, uint64(residualPacked.len))
      outBs.add(residualPacked)
    i = i + 1
  result = (true, outBs, "")

## decodeLlBvc: decode frame sequence produced by encodeLlBvc.
proc decodeLlBvc*(bs: ByteSeq): LlBvcDecodeReport =
  var
    o: int = 0
    cfg: LlBvcConfig
    frameCount: int = 0
    frameIdx: int = 0
    frameKind: uint8 = 0'u8
    plainLen: int = 0
    packedLen: int = 0
    packed: ByteSeq = @[]
    decoded: tuple[ok: bool, payload: ByteSeq, err: string]
    vecCount: int = 0
    vectors: seq[MotionVec] = @[]
    i: int = 0
    residualPackedLen: int = 0
    residualPacked: ByteSeq = @[]
    residual: tuple[ok: bool, payload: ByteSeq, err: string]
    frame: ByteSeq = @[]
    v: tuple[ok: bool, err: string]
  result.ok = false
  if bs.len < 18:
    result.err = "llbvc payload too short"
    return
  if not hasMagic(bs):
    result.err = "llbvc invalid magic"
    return
  o = 4
  cfg.width = int(readU16Le(bs, o)); o = o + 2
  cfg.height = int(readU16Le(bs, o)); o = o + 2
  cfg.channels = int(readU16Le(bs, o)); o = o + 2
  cfg.blockSize = int(readU16Le(bs, o)); o = o + 2
  cfg.searchRadius = int(readU16Le(bs, o)); o = o + 2
  frameCount = int(readU32Le(bs, o)); o = o + 4
  v = validateCfg(cfg)
  if not v.ok:
    result.err = v.err
    return
  if frameCount <= 0:
    result.err = "llbvc frame count must be > 0"
    return

  result.frames = @[]
  frameIdx = 0
  while frameIdx < frameCount:
    if o >= bs.len:
      result.err = "llbvc truncated frame header"
      return
    frameKind = bs[o]
    o = o + 1
    if bs.len - o < 16:
      result.err = "llbvc truncated frame lengths"
      return
    let encodedPlainLen = readU64Le(bs, o)
    o = o + 8
    if encodedPlainLen > uint64(high(int)) or int(encodedPlainLen) != frameLen(cfg):
      result.err = "llbvc decoded plain length mismatch"
      return
    plainLen = int(encodedPlainLen)
    if frameKind == frameKey:
      let encodedPackedLen = readU64Le(bs, o)
      o = o + 8
      if encodedPackedLen > uint64(bs.len - o) or encodedPackedLen > uint64(high(int)):
        result.err = "llbvc truncated keyframe payload"
        return
      packedLen = int(encodedPackedLen)
      packed = bs[o ..< o + packedLen]
      o = o + packedLen
      decoded = decodeRle(packed)
      if not decoded.ok:
        result.err = "llbvc keyframe decode failed: " & decoded.err
        return
      if decoded.payload.len != plainLen:
        result.err = "llbvc keyframe size mismatch"
        return
      result.frames.add(decoded.payload)
    elif frameKind == frameInter:
      if frameIdx == 0:
        result.err = "llbvc first frame cannot be inter"
        return
      if o + 4 > bs.len:
        result.err = "llbvc truncated vector count"
        return
      vecCount = int(readU32Le(bs, o)); o = o + 4
      if vecCount != blockGrid(cfg).count:
        result.err = "llbvc motion vector count mismatch"
        return
      vectors = newSeq[MotionVec](vecCount)
      if bs.len - o < vecCount * 2:
        result.err = "llbvc truncated motion vector payload"
        return
      i = 0
      while i < vecCount:
        vectors[i].dx = int(cast[int8](bs[o]))
        vectors[i].dy = int(cast[int8](bs[o + 1]))
        o = o + 2
        i = i + 1
      if o + 8 > bs.len:
        result.err = "llbvc truncated residual length"
        return
      let encodedResidualLen = readU64Le(bs, o)
      o = o + 8
      if encodedResidualLen > uint64(bs.len - o) or encodedResidualLen > uint64(high(int)):
        result.err = "llbvc truncated residual payload"
        return
      residualPackedLen = int(encodedResidualLen)
      residualPacked = bs[o ..< o + residualPackedLen]
      o = o + residualPackedLen
      residual = decodeRle(residualPacked)
      if not residual.ok:
        result.err = "llbvc residual decode failed: " & residual.err
        return
      if residual.payload.len != plainLen:
        result.err = "llbvc residual size mismatch"
        return
      frame = applyInterResidual(result.frames[^1], residual.payload, cfg, vectors)
      result.frames.add(frame)
    else:
      result.err = "llbvc invalid frame kind"
      return
    frameIdx = frameIdx + 1
  result.ok = true
