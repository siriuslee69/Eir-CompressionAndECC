## ----------------------------------------------------------------
## Document B/W Codec <- threshold + 1-bit packing for scanned pages
## ----------------------------------------------------------------

import ../level0/types

const
  documentBwHeaderBytes* = 16
  documentBwDefaultThreshold* = 180'u8
  documentBwMagic0 = uint8(ord('E'))
  documentBwMagic1 = uint8(ord('I'))
  documentBwMagic2 = uint8(ord('R'))
  documentBwMagic3 = uint8(ord('B'))
  documentBwMagic4 = uint8(ord('W'))
  documentBwMagic5 = uint8(ord('1'))

type
  ## DocumentBwDecodeReport: decoded 1-bit document payload details.
  ## ok: decode status.
  ## width/height: decoded image dimensions.
  ## threshold: source threshold stored in the header.
  ## bits: packed 1-bit pixels, where 1 means black ink.
  ## err: error string when decode fails.
  DocumentBwDecodeReport* = object
    ok*: bool
    width*: int
    height*: int
    threshold*: uint8
    bits*: ByteSeq
    err*: string

proc appendU32Le(bs: var ByteSeq, v: uint32) =
  ## bs: destination byte stream.
  ## v: value to append as little-endian u32.
  bs.add(uint8(v and 0xff'u32))
  bs.add(uint8((v shr 8) and 0xff'u32))
  bs.add(uint8((v shr 16) and 0xff'u32))
  bs.add(uint8((v shr 24) and 0xff'u32))

proc readU32Le(bs: ByteSeq, o: int): uint32 =
  ## bs: source byte stream.
  ## o: offset of the little-endian u32.
  var
    v: uint32 = 0'u32
  v = v or uint32(bs[o])
  v = v or (uint32(bs[o + 1]) shl 8)
  v = v or (uint32(bs[o + 2]) shl 16)
  v = v or (uint32(bs[o + 3]) shl 24)
  result = v

proc appendMagic(bs: var ByteSeq) =
  ## bs: destination byte stream.
  bs.add(documentBwMagic0)
  bs.add(documentBwMagic1)
  bs.add(documentBwMagic2)
  bs.add(documentBwMagic3)
  bs.add(documentBwMagic4)
  bs.add(documentBwMagic5)

proc magicMatches(bs: ByteSeq): bool =
  ## bs: source byte stream.
  if bs.len < documentBwHeaderBytes:
    return false
  result = bs[0] == documentBwMagic0 and
    bs[1] == documentBwMagic1 and
    bs[2] == documentBwMagic2 and
    bs[3] == documentBwMagic3 and
    bs[4] == documentBwMagic4 and
    bs[5] == documentBwMagic5

proc documentBwPayloadBytes*(width, height: int): int =
  ## width/height: document dimensions in pixels.
  var
    pixels: int = 0
  if width <= 0 or height <= 0:
    return 0
  pixels = width * height
  result = (pixels + 7) div 8

proc packDocumentBwBits*(gray: ByteSeq, width, height: int,
    threshold: uint8 = documentBwDefaultThreshold): ByteSeq =
  ## gray: row-major 8-bit luminance pixels.
  ## width/height: document dimensions in pixels.
  ## threshold: pixels <= threshold become black bits.
  var
    pixels: int = 0
    payloadBytes: int = 0
    i: int = 0
    byteIndex: int = 0
    bitIndex: int = 0
    packed: ByteSeq = @[]
  if width <= 0 or height <= 0:
    return @[]
  pixels = width * height
  if gray.len != pixels:
    return @[]
  payloadBytes = documentBwPayloadBytes(width, height)
  packed = newSeq[uint8](payloadBytes)
  while i < pixels:
    byteIndex = i div 8
    bitIndex = 7 - (i mod 8)
    if gray[i] <= threshold:
      packed[byteIndex] = packed[byteIndex] or uint8(1'u8 shl bitIndex)
    i = i + 1
  appendMagic(result)
  appendU32Le(result, uint32(width))
  appendU32Le(result, uint32(height))
  result.add(threshold)
  result.add(1'u8)
  i = 0
  while i < packed.len:
    result.add(packed[i])
    i = i + 1

proc decodeDocumentBwBits*(bs: ByteSeq): DocumentBwDecodeReport =
  ## bs: EIRBW1 encoded byte stream.
  var
    width: int = 0
    height: int = 0
    threshold: uint8 = 0'u8
    payloadBytes: int = 0
    i: int = 0
  if not magicMatches(bs):
    return DocumentBwDecodeReport(ok: false, err: "invalid document bw magic")
  width = int(readU32Le(bs, 6))
  height = int(readU32Le(bs, 10))
  threshold = bs[14]
  if width <= 0 or height <= 0:
    return DocumentBwDecodeReport(ok: false, err: "invalid document bw dimensions")
  payloadBytes = documentBwPayloadBytes(width, height)
  if bs.len != documentBwHeaderBytes + payloadBytes:
    return DocumentBwDecodeReport(ok: false, err: "document bw payload length mismatch")
  result = DocumentBwDecodeReport(
    ok: true,
    width: width,
    height: height,
    threshold: threshold,
    bits: newSeq[uint8](payloadBytes),
    err: "",
  )
  while i < payloadBytes:
    result.bits[i] = bs[documentBwHeaderBytes + i]
    i = i + 1

proc unpackDocumentBwToGray*(bs: ByteSeq, white: uint8 = 255'u8,
    black: uint8 = 0'u8): tuple[ok: bool, width: int, height: int, gray: ByteSeq, err: string] =
  ## bs: EIRBW1 encoded byte stream.
  ## white/black: output luminance values.
  var
    decoded: DocumentBwDecodeReport
    pixels: int = 0
    i: int = 0
    byteIndex: int = 0
    bitIndex: int = 0
    bitSet: bool = false
    gray: ByteSeq = @[]
  decoded = decodeDocumentBwBits(bs)
  if not decoded.ok:
    return (false, 0, 0, gray, decoded.err)
  pixels = decoded.width * decoded.height
  gray = newSeq[uint8](pixels)
  while i < pixels:
    byteIndex = i div 8
    bitIndex = 7 - (i mod 8)
    bitSet = ((decoded.bits[byteIndex] shr bitIndex) and 1'u8) == 1'u8
    if bitSet:
      gray[i] = black
    else:
      gray[i] = white
    i = i + 1
  result = (true, decoded.width, decoded.height, gray, "")
