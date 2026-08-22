## -----------------------------------------------------
## LDPC BitFlip Tests <- sparse parity-check correction
## -----------------------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "LDPC BitFlip":
  test "roundtrip":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: EccDecodeReport
    i = 0
    while i < 1024:
      bs.add(uint8((i xor (i shr 2)) and 0xff))
      i = i + 1
    enc = encodeLdpcBitFlip(bs)
    dec = decodeLdpcBitFlip(enc)
    check dec.ok
    check dec.payload == bs

  test "corrects single-bit flips":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      idx: int = 0
      dec: EccDecodeReport
    i = 0
    while i < 128:
      bs.add(uint8((i * 13) and 0xff))
      i = i + 1
    enc = encodeLdpcBitFlip(bs)
    idx = 5
    while idx < enc.len:
      enc[idx] = enc[idx] xor 0x01'u8
      idx = idx + 2
    dec = decodeLdpcBitFlip(enc)
    check dec.ok
    check dec.payload == bs
    check dec.correctedBits > 0

  test "fails on heavy corruption":
    var
      bs: ByteSeq = @[1'u8, 2'u8, 3'u8, 4'u8, 5'u8, 6'u8]
      enc: ByteSeq = @[]
      dec: EccDecodeReport
    enc = encodeLdpcBitFlip(bs)
    ## Corrupt multiple bits in the first codeword to exceed capability.
    enc[5] = enc[5] xor 0x73'u8
    enc[6] = enc[6] xor 0x5a'u8
    dec = decodeLdpcBitFlip(enc)
    check not dec.ok

