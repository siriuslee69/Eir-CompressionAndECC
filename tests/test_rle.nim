## ------------------------------
## RLE Tests <- compression checks
## ------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "RLE":
  test "roundtrip":
    var
      bs: ByteSeq = @[7'u8, 7'u8, 7'u8, 1'u8, 1'u8, 9'u8, 9'u8, 9'u8, 9'u8]
      enc: ByteSeq = @[]
      dec: tuple[ok: bool, payload: ByteSeq, err: string]
    enc = encodeRle(bs)
    dec = decodeRle(enc)
    check dec.ok
    check dec.payload == bs

  test "rejects malformed payload":
    var
      bad: ByteSeq = @[1'u8, 0'u8, 0'u8, 0'u8, 2'u8]
      dec: tuple[ok: bool, payload: ByteSeq, err: string]
    dec = decodeRle(bad)
    check not dec.ok
