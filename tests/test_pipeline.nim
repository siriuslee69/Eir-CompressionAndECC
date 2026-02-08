## ---------------------------------------
## Pipeline Tests <- switchable end-to-end
## ---------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "Pipeline":
  test "none + none":
    var
      bs: ByteSeq = @[1'u8, 2'u8, 3'u8]
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    enc = encodePipeline(bs, "none", "none")
    dec = decodePipeline(enc, "none", "none")
    check dec.ok
    check dec.payload == bs

  test "rle + parity":
    var
      bs: ByteSeq = @[9'u8, 9'u8, 9'u8, 9'u8, 1'u8, 1'u8, 5'u8]
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    enc = encodePipeline(bs, "rle", "parity")
    dec = decodePipeline(enc, "rle", "parity")
    check dec.ok
    check dec.payload == bs

  test "rle + hamming12_8":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    i = 0
    while i < 80:
      bs.add(uint8((i mod 5) * 9))
      i = i + 1
    enc = encodePipeline(bs, "rle", "hamming12_8")
    enc[9] = enc[9] xor 0x01'u8
    dec = decodePipeline(enc, "rle", "hamming12_8")
    check dec.ok
    check dec.payload == bs
    check dec.correctedBits >= 1
