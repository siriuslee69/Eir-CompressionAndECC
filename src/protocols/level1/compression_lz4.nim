## -------------------------------------------------------------
## LZ4 Ops <- optional C binding wrapper around liblz4 (BSD-2)
## -------------------------------------------------------------

import ../level0/types
when defined(eirEnableLz4):
  import std/[os, strutils]

const
  ## lz4Signature: payload tag for LZ4 wrapped frames.
  lz4Signature: array[4, uint8] = [69'u8, 76'u8, 52'u8, 49'u8] ## "EL41"
  lz4StoredSignature: array[4, uint8] = [69'u8, 76'u8, 52'u8, 48'u8] ## "EL40"
  lz4HeaderLen = 12

when defined(eirEnableLz4):
  const
    lz4RepoRoot = (currentSourcePath().parentDir / ".." / ".." / "..").normalizedPath.replace('\\', '/')
    lz4IncludeDir = (lz4RepoRoot / "submodules" / "lz4" / "lib").replace('\\', '/')
    lz4StaticLib = (lz4RepoRoot / "tools" / "build" / "liblz4.a").replace('\\', '/')

when defined(eirEnableLz4):
  {.passC: "-I\"" & lz4IncludeDir & "\"".}
  {.passL: "\"" & lz4StaticLib & "\"".}
  {.push header: "lz4.h".}
  proc LZ4_compressBound(inputSize: cint): cint {.importc.}
  proc LZ4_compress_default(src: pointer, dst: pointer, srcSize: cint, dstCapacity: cint): cint {.importc.}
  proc LZ4_decompress_safe(src: pointer, dst: pointer, compressedSize: cint, dstCapacity: cint): cint {.importc.}
  {.pop.}

proc lz4Enabled*(): bool =
  ## Returns true when C LZ4 bindings are compiled in.
  result = false
  when defined(eirEnableLz4):
    result = true

proc appendSignature(bs: var ByteSeq, s: array[4, uint8]) =
  ## bs: output payload buffer.
  ## s: four-byte frame signature.
  var i: int = 0
  while i < 4:
    bs.add(s[i])
    i = i + 1

proc hasSignature(bs: ByteSeq, s: array[4, uint8]): bool =
  ## bs: input payload buffer.
  ## s: expected four-byte frame signature.
  var i: int = 0
  if bs.len < 4:
    return false
  while i < 4:
    if bs[i] != s[i]:
      return false
    i = i + 1
  result = true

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

proc encodeStoredLz4(bs: ByteSeq): ByteSeq =
  ## bs: bytes stored without native LZ4 compression.
  appendSignature(result, lz4StoredSignature)
  appendU64Le(result, uint64(bs.len))
  result.add(bs)

proc encodeLz4*(bs: ByteSeq): ByteSeq =
  ## bs: input bytes to encode.
  when defined(eirEnableLz4):
    var
      maxCompressed: int = 0
      outBs: ByteSeq = @[]
      compressedLen: int = 0
      payloadLen: int = 0
    maxCompressed = int(LZ4_compressBound(cint(bs.len)))
    outBs = newSeq[uint8](maxCompressed)
    if bs.len > 0:
      compressedLen = int(LZ4_compress_default(
        cast[pointer](unsafeAddr bs[0]),
        cast[pointer](unsafeAddr outBs[0]),
        cint(bs.len),
        cint(outBs.len)
      ))
      if compressedLen <= 0:
        return encodeStoredLz4(bs)
    else:
      compressedLen = 0
    payloadLen = compressedLen
    result = @[]
    appendSignature(result, lz4Signature)
    appendU64Le(result, uint64(bs.len))
    if payloadLen > 0:
      result.add(outBs[0 ..< payloadLen])
  else:
    result = encodeStoredLz4(bs)

proc decodeLz4*(bs: ByteSeq): tuple[ok: bool, payload: ByteSeq, err: string] =
  ## bs: encoded LZ4 payload.
  var
    storedLen: uint64 = 0'u64
  if hasSignature(bs, lz4StoredSignature):
    if bs.len < lz4HeaderLen:
      return (false, @[], "lz4 stored payload too short")
    storedLen = readU64Le(bs, 4)
    if storedLen != uint64(bs.len - lz4HeaderLen):
      return (false, @[], "lz4 stored payload length mismatch")
    return (true, bs[lz4HeaderLen .. ^1], "")
  when defined(eirEnableLz4):
    var
      outBs: ByteSeq = @[]
      targetLen: int = 0
      compressedLen: int = 0
      decodedLen: int = 0
    if bs.len < lz4HeaderLen:
      return (false, outBs, "lz4 payload too short")
    if not hasSignature(bs, lz4Signature):
      return (false, outBs, "lz4 invalid signature")
    targetLen = int(readU64Le(bs, 4))
    compressedLen = bs.len - lz4HeaderLen
    outBs = newSeq[uint8](targetLen)
    if targetLen == 0:
      if compressedLen != 0:
        return (false, outBs, "lz4 payload length mismatch")
      return (true, outBs, "")
    if compressedLen <= 0:
      return (false, outBs, "lz4 missing compressed payload")
    decodedLen = int(LZ4_decompress_safe(
      cast[pointer](unsafeAddr bs[lz4HeaderLen]),
      cast[pointer](unsafeAddr outBs[0]),
      cint(compressedLen),
      cint(targetLen)
    ))
    if decodedLen < 0:
      return (false, outBs, "lz4 decode failed")
    if decodedLen != targetLen:
      return (false, outBs, "lz4 decoded length mismatch")
    result = (true, outBs, "")
  else:
    if hasSignature(bs, lz4Signature):
      return (false, @[], "lz4 support disabled at compile-time")
    result = (true, bs, "")
