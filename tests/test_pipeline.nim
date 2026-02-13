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

  test "lz4 + none":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    i = 0
    while i < 450:
      bs.add(uint8((i * 17 + (i shr 1)) and 0xff))
      i = i + 1
    enc = encodePipeline(bs, "lz4", "none")
    dec = decodePipeline(enc, "lz4", "none")
    check dec.ok
    check dec.payload == bs

  test "zstd + parity":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    i = 0
    while i < 420:
      bs.add(uint8((i xor (i shr 4)) and 0xff))
      i = i + 1
    enc = encodePipeline(bs, "zstd", "parity")
    dec = decodePipeline(enc, "zstd", "parity")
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

  test "deepzip + none":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    i = 0
    while i < 600:
      bs.add(uint8((i * 11) and 0xff))
      i = i + 1
    enc = encodePipeline(bs, "deepzip", "none")
    dec = decodePipeline(enc, "deepzip", "none")
    check dec.ok
    check dec.payload == bs

  test "gpzip + parity":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    i = 0
    while i < 700:
      bs.add(uint8((i xor (i shr 1)) and 0xff))
      i = i + 1
    enc = encodePipeline(bs, "gpzip", "parity")
    dec = decodePipeline(enc, "gpzip", "parity")
    check dec.ok
    check dec.payload == bs

  test "deepzip_sse2 + parity":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    i = 0
    while i < 500:
      bs.add(uint8((i * 13) and 0xff))
      i = i + 1
    enc = encodePipeline(bs, "deepzip_sse2", "parity")
    dec = decodePipeline(enc, "deepzip_sse2", "parity")
    check dec.ok
    check dec.payload == bs

  test "gpzip_avx2 + none":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    i = 0
    while i < 500:
      bs.add(uint8((i xor (i shr 3)) and 0xff))
      i = i + 1
    enc = encodePipeline(bs, "gpzip_avx2", "none")
    dec = decodePipeline(enc, "gpzip_avx2", "none")
    check dec.ok
    check dec.payload == bs

  test "rle + ldpc_bitflip":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    i = 0
    while i < 900:
      bs.add(uint8((i * 7 + (i shr 2)) and 0xff))
      i = i + 1
    enc = encodePipeline(bs, "rle", "ldpc_bitflip")
    ## Flip one bit per codeword byte-pair in ECC section.
    i = 5
    while i < enc.len:
      enc[i] = enc[i] xor 0x01'u8
      i = i + 2
    dec = decodePipeline(enc, "rle", "ldpc_bitflip")
    check dec.ok
    check dec.payload == bs

  test "rle + ldpc_bitflip_sse2":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    i = 0
    while i < 320:
      bs.add(uint8((i xor (i shr 2)) and 0xff))
      i = i + 1
    enc = encodePipeline(bs, "rle", "ldpc_bitflip_sse2")
    dec = decodePipeline(enc, "rle", "ldpc_bitflip_sse2")
    check dec.ok
    check dec.payload == bs

  test "rle + ldpc_bitflip_avx2":
    var
      bs: ByteSeq = @[]
      i: int = 0
      enc: ByteSeq = @[]
      dec: PipelineDecodeReport
    i = 0
    while i < 320:
      bs.add(uint8((i * 5 + (i shr 3)) and 0xff))
      i = i + 1
    enc = encodePipeline(bs, "rle", "ldpc_bitflip_avx2")
    dec = decodePipeline(enc, "rle", "ldpc_bitflip_avx2")
    check dec.ok
    check dec.payload == bs
