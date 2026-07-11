## ---------------------------------------------
## RLE Ops <- run-length compression primitives
## ---------------------------------------------

import ../level0/types
when defined(amd64) or defined(i386):
  import simd_nexus/sequences/byte_streams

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

## encodeRle: encode bytes as RLE pairs.
## bs: input bytes.
proc encodeRle*(bs: ByteSeq): ByteSeq =
  var
    rs: ByteSeq = @[]
    i: int = 0
    n: int = 0
    runLen: int = 0
    b: uint8 = 0'u8
  appendU32Le(rs, uint32(bs.len))
  n = bs.len
  i = 0
  while i < n:
    b = bs[i]
    runLen = 1
    while i + runLen < n and runLen < 255 and bs[i + runLen] == b:
      runLen = runLen + 1
    rs.add(uint8(runLen))
    rs.add(b)
    i = i + runLen
  result = rs

when defined(amd64) or defined(i386):
  proc encodeRle*(bs: SseByteStream): ByteSeq =
    ## bs: input SSE2 byte stream.
    var
      rs: ByteSeq = @[]
      i: int = 0
      n: int = bs.len
      runLen: int = 0
      b: uint8 = 0'u8
      laneIndex: int = -1
      laneBytes: array[sseByteLaneWidth, uint8]

    proc getByteAt(idx: int): uint8 =
      var
        li: int = idx div sseByteLaneWidth
        lo: int = idx mod sseByteLaneWidth
      if li != laneIndex:
        laneBytes = laneToBytes(bs.lanes[li])
        laneIndex = li
      result = laneBytes[lo]

    appendU32Le(rs, uint32(n))
    while i < n:
      b = getByteAt(i)
      runLen = 1
      while i + runLen < n and runLen < 255 and getByteAt(i + runLen) == b:
        runLen = runLen + 1
      rs.add(uint8(runLen))
      rs.add(b)
      i = i + runLen
    result = rs

  when defined(eirEnableAvx2):
    proc encodeRle*(bs: AvxByteStream): ByteSeq =
      ## bs: input AVX2 byte stream.
      var
        rs: ByteSeq = @[]
        i: int = 0
        n: int = bs.len
        runLen: int = 0
        b: uint8 = 0'u8
        laneIndex: int = -1
        laneBytes: array[avxByteLaneWidth, uint8]

      proc getByteAt(idx: int): uint8 =
        var
          li: int = idx div avxByteLaneWidth
          lo: int = idx mod avxByteLaneWidth
        if li != laneIndex:
          laneBytes = laneToBytes(bs.lanes[li])
          laneIndex = li
        result = laneBytes[lo]

      appendU32Le(rs, uint32(n))
      while i < n:
        b = getByteAt(i)
        runLen = 1
        while i + runLen < n and runLen < 255 and getByteAt(i + runLen) == b:
          runLen = runLen + 1
        rs.add(uint8(runLen))
        rs.add(b)
        i = i + runLen
      result = rs

## decodeRle: decode RLE payload.
## bs: encoded bytes.
proc decodeRle*(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  var
    n: int = 0
    targetLen: int = 0
    i: int = 0
    runLen: int = 0
    b: uint8 = 0'u8
    rs: ByteSeq = @[]
  n = bs.len
  if n < 4:
    return (false, rs, "rle payload too short")
  targetLen = int(readU32Le(bs, 0))
  i = 4
  while i + 1 < n:
    runLen = int(bs[i])
    b = bs[i + 1]
    if runLen <= 0:
      return (false, rs, "rle run length must be > 0")
    while runLen > 0:
      rs.add(b)
      if rs.len > targetLen:
        return (false, rs, "rle decode exceeded target length")
      runLen = runLen - 1
    i = i + 2
  if i != n:
    return (false, rs, "rle payload has trailing half-pair")
  if rs.len != targetLen:
    return (false, rs, "rle decoded length mismatch")
  result = (true, rs, "")
