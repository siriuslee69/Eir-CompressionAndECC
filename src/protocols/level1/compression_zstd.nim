## ----------------------------------------------------------------
## Zstd Ops <- optional C binding wrapper around libzstd (BSD-3)
## ----------------------------------------------------------------

import ../level0/types
when defined(eirEnableZstd):
  import std/[os, strutils]

const
  ## zstdSignature: payload tag for Zstd wrapped frames.
  zstdSignature: array[4, uint8] = [69'u8, 90'u8, 83'u8, 49'u8] ## "EZS1"

when defined(eirEnableZstd):
  const
    zstdHeaderLen = 12
    zstdDefaultLevel = 3
    zstdRepoRoot = (currentSourcePath().parentDir / ".." / ".." / "..").normalizedPath.replace('\\', '/')
    zstdIncludeDir = (zstdRepoRoot / "submodules" / "zstd" / "lib").replace('\\', '/')
    zstdStaticLib = (zstdRepoRoot / "tools" / "build" / "libzstd.a").replace('\\', '/')

when defined(eirEnableZstd):
  {.passC: "-I\"" & zstdIncludeDir & "\"".}
  {.passL: "\"" & zstdStaticLib & "\"".}
  {.push header: "zstd.h".}
  proc ZSTD_compressBound(srcSize: csize_t): csize_t {.importc.}
  proc ZSTD_compress(
      dst: pointer,
      dstCapacity: csize_t,
      src: pointer,
      srcSize: csize_t,
      compressionLevel: cint
  ): csize_t {.importc.}
  proc ZSTD_decompress(
      dst: pointer,
      dstCapacity: csize_t,
      src: pointer,
      compressedSize: csize_t
  ): csize_t {.importc.}
  proc ZSTD_isError(code: csize_t): cuint {.importc.}
  {.pop.}

proc zstdEnabled*(): bool =
  ## Returns true when C Zstd bindings are compiled in.
  result = false
  when defined(eirEnableZstd):
    result = true

when defined(eirEnableZstd):
  proc appendSignature(bs: var ByteSeq) =
    ## bs: output payload buffer.
    var i: int = 0
    while i < 4:
      bs.add(zstdSignature[i])
      i = i + 1

proc hasSignature(bs: ByteSeq): bool =
  ## bs: input payload buffer.
  var i: int = 0
  if bs.len < 4:
    return false
  while i < 4:
    if bs[i] != zstdSignature[i]:
      return false
    i = i + 1
  result = true

when defined(eirEnableZstd):
  proc appendU64Le(bs: var ByteSeq, v: uint64) =
    ## bs: output payload buffer.
    ## v: value encoded as little-endian uint64.
    var i: int = 0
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

proc encodeZstd*(bs: ByteSeq): ByteSeq =
  ## bs: input bytes to encode.
  when defined(eirEnableZstd):
    var
      maxCompressed: csize_t = 0
      outBs: ByteSeq = @[]
      compressedLen: csize_t = 0
    maxCompressed = ZSTD_compressBound(csize_t(bs.len))
    outBs = newSeq[uint8](int(maxCompressed))
    if bs.len > 0:
      compressedLen = ZSTD_compress(
        cast[pointer](unsafeAddr outBs[0]),
        maxCompressed,
        cast[pointer](unsafeAddr bs[0]),
        csize_t(bs.len),
        cint(zstdDefaultLevel)
      )
      if ZSTD_isError(compressedLen) != 0'u32:
        return bs
    result = @[]
    appendSignature(result)
    appendU64Le(result, uint64(bs.len))
    if compressedLen > 0:
      result.add(outBs[0 ..< int(compressedLen)])
  else:
    result = bs

proc decodeZstd*(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded Zstd payload.
  when defined(eirEnableZstd):
    var
      outBs: ByteSeq = @[]
      targetLen: int = 0
      compressedLen: int = 0
      decodedLen: csize_t = 0
    if bs.len < zstdHeaderLen:
      return (false, outBs, "zstd payload too short")
    if not hasSignature(bs):
      return (false, outBs, "zstd invalid signature")
    targetLen = int(readU64Le(bs, 4))
    compressedLen = bs.len - zstdHeaderLen
    outBs = newSeq[uint8](targetLen)
    if targetLen == 0:
      if compressedLen != 0:
        return (false, outBs, "zstd payload length mismatch")
      return (true, outBs, "")
    if compressedLen <= 0:
      return (false, outBs, "zstd missing compressed payload")
    decodedLen = ZSTD_decompress(
      cast[pointer](unsafeAddr outBs[0]),
      csize_t(targetLen),
      cast[pointer](unsafeAddr bs[zstdHeaderLen]),
      csize_t(compressedLen)
    )
    if ZSTD_isError(decodedLen) != 0'u32:
      return (false, outBs, "zstd decode failed")
    if int(decodedLen) != targetLen:
      return (false, outBs, "zstd decoded length mismatch")
    result = (true, outBs, "")
  else:
    if hasSignature(bs):
      return (false, @[], "zstd support disabled at compile-time")
    result = (true, bs, "")
