## -----------------------------------------
## DeepZip Tests <- neural-residual roundtrip
## -----------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "DeepZip":
  test "roundtrip":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: tuple[ok: bool, payload: ByteSeq, err: string]
    i = 0
    while i < 2048:
      bs.add(uint8((i xor (i shr 3)) and 0xff))
      i = i + 1
    enc = encodeDeepZip(bs)
    dec = decodeDeepZip(enc)
    check dec.ok
    check dec.payload == bs

  test "rejects invalid signature":
    var
      bs: ByteSeq = @[1'u8, 2'u8, 3'u8, 3'u8, 2'u8, 1'u8]
      enc: ByteSeq = @[]
      dec: tuple[ok: bool, payload: ByteSeq, err: string]
    enc = encodeDeepZip(bs)
    enc[0] = enc[0] xor 0x10'u8
    dec = decodeDeepZip(enc)
    check not dec.ok
