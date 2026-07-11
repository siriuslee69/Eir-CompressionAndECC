## ---------------------------------------------
## LZ4 C Tests <- optional C binding roundtrips
## ---------------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "LZ4 C":
  test "roundtrip":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: tuple[ok: bool, payload: ByteSeq, err: string]
    i = 0
    while i < 512:
      bs.add(uint8((i xor (i shr 3)) and 0xff))
      i = i + 1
    enc = encodeLz4(bs)
    dec = decodeLz4(enc)
    check dec.ok
    check dec.payload == bs
    if lz4Enabled():
      check enc.len >= 12
    else:
      check enc.len == bs.len + 12

  test "enabled flag":
    when defined(eirEnableLz4):
      check lz4Enabled()
    else:
      check not lz4Enabled()

  test "disabled mode rejects framed payload":
    when not defined(eirEnableLz4):
      var
        fake: ByteSeq = @[69'u8, 76'u8, 52'u8, 49'u8]
        i: int = 0
        dec: tuple[ok: bool, payload: ByteSeq, err: string]
      i = 0
      while i < 8:
        fake.add(0'u8)
        i = i + 1
      dec = decodeLz4(fake)
      check not dec.ok
