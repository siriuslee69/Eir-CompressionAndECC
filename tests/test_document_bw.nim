## -----------------------------------------------
## Document B/W Tests <- 1-bit document compression
## -----------------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "Document B/W":
  test "threshold packs to one bit per pixel":
    var
      gray: ByteSeq = @[
        0'u8, 240'u8, 190'u8, 10'u8,
        255'u8, 120'u8, 181'u8, 179'u8,
      ]
      enc: ByteSeq = @[]
      dec: DocumentBwDecodeReport
    enc = packDocumentBwBits(gray, 4, 2, 180'u8)
    dec = decodeDocumentBwBits(enc)
    check dec.ok
    check dec.width == 4
    check dec.height == 2
    check dec.threshold == 180'u8
    check dec.bits == @[0b10010101'u8]

  test "roundtrips to black and white grayscale":
    var
      gray: ByteSeq = @[12'u8, 200'u8, 90'u8, 255'u8]
      enc: ByteSeq = @[]
      dec: tuple[ok: bool, width: int, height: int, gray: ByteSeq, err: string]
    enc = packDocumentBwBits(gray, 2, 2, 128'u8)
    dec = unpackDocumentBwToGray(enc)
    check dec.ok
    check dec.width == 2
    check dec.height == 2
    check dec.gray == @[0'u8, 255'u8, 0'u8, 255'u8]

  test "rejects malformed payload":
    var
      bad: ByteSeq = @[1'u8, 2'u8, 3'u8]
      dec: DocumentBwDecodeReport
    dec = decodeDocumentBwBits(bad)
    check not dec.ok
