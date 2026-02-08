## ----------------------------------------
## GP-Zip Tests <- program-bank roundtrip
## ----------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "GP-Zip":
  test "roundtrip":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: tuple[ok: bool, payload: ByteSeq, err: string]
    i = 0
    while i < 4096:
      if (i mod 17) < 8:
        bs.add(uint8((i * 3) and 0xff))
      else:
        bs.add(uint8((i xor (i shr 2)) and 0xff))
      i = i + 1
    enc = encodeGpZip(bs)
    dec = decodeGpZip(enc)
    check dec.ok
    check dec.payload == bs

  test "rejects invalid payload":
    var
      bad: ByteSeq = @[0'u8, 1'u8, 2'u8, 3'u8]
      dec: tuple[ok: bool, payload: ByteSeq, err: string]
    dec = decodeGpZip(bad)
    check not dec.ok
