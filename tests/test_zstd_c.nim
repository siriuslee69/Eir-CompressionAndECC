## -----------------------------------------------
## Zstd C Tests <- optional C binding roundtrips
## -----------------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "Zstd C":
  test "roundtrip":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: tuple[ok: bool, payload: ByteSeq, err: string]
    i = 0
    while i < 768:
      bs.add(uint8((i * 9 + (i shr 2)) and 0xff))
      i = i + 1
    enc = encodeZstd(bs)
    dec = decodeZstd(enc)
    check dec.ok
    check dec.payload == bs
    if zstdEnabled():
      check enc.len >= 12
    else:
      check enc.len == bs.len + 12

  test "enabled flag":
    when defined(eirEnableZstd):
      check zstdEnabled()
    else:
      check not zstdEnabled()

  test "disabled mode rejects framed payload":
    when not defined(eirEnableZstd):
      var
        fake: ByteSeq = @[69'u8, 90'u8, 83'u8, 49'u8]
        i: int = 0
        dec: tuple[ok: bool, payload: ByteSeq, err: string]
      i = 0
      while i < 8:
        fake.add(0'u8)
        i = i + 1
      dec = decodeZstd(fake)
      check not dec.ok
