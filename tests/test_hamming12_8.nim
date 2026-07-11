## ------------------------------------------------
## Hamming Tests <- hamming12_8 error correction
## ------------------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "Hamming12_8 ECC":
  test "roundtrip without errors":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: EccDecodeReport
    i = 0
    while i < 64:
      bs.add(uint8((i * 3) and 0xff))
      i = i + 1
    enc = encodeHamming12_8(bs)
    dec = decodeHamming12_8(enc)
    check dec.ok
    check dec.payload == bs
    check dec.correctedBits == 0

  test "corrects one flipped bit":
    var
      bs: ByteSeq = @[10'u8, 20'u8, 30'u8, 40'u8]
      enc: ByteSeq = @[]
      dec: EccDecodeReport
    enc = encodeHamming12_8(bs)
    enc[6] = enc[6] xor 0x04'u8
    dec = decodeHamming12_8(enc)
    check dec.ok
    check dec.payload == bs
    check dec.correctedBits >= 1
