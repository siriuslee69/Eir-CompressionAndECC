## --------------------------------
## Parity Tests <- parity roundtrip
## --------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "Parity ECC":
  test "encodes and verifies parity":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: EccDecodeReport
    i = 0
    while i < 100:
      bs.add(uint8(i and 0xff))
      i = i + 1
    enc = encodeParity(bs)
    dec = decodeParity(enc)
    check dec.ok
    check dec.payload == bs

  test "detects parity mismatch":
    var
      bs: ByteSeq = @[1'u8, 2'u8, 3'u8, 4'u8, 5'u8]
      enc: ByteSeq = @[]
      dec: EccDecodeReport
    enc = encodeParity(bs)
    enc[5] = enc[5] xor 0x01'u8
    dec = decodeParity(enc)
    check not dec.ok
