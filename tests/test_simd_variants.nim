## ---------------------------------------------
## SIMD Variant Tests <- scalar parity checks
## ---------------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "SIMD variants":
  test "deepzip sse2/avx2 match scalar":
    var
      bs: ByteSeq = @[]
      i: int = 0
      scalarEnc: ByteSeq = @[]
      sse2Enc: ByteSeq = @[]
      avx2Enc: ByteSeq = @[]
      d1: tuple[ok: bool, payload: ByteSeq, err: string]
      d2: tuple[ok: bool, payload: ByteSeq, err: string]
      d3: tuple[ok: bool, payload: ByteSeq, err: string]
    i = 0
    while i < 1536:
      bs.add(uint8((i xor (i shr 2)) and 0xff))
      i = i + 1
    scalarEnc = encodeDeepZip(bs)
    sse2Enc = encodeDeepZipSse2(bs)
    avx2Enc = encodeDeepZipAvx2(bs)
    check sse2Enc == scalarEnc
    check avx2Enc == scalarEnc
    d1 = decodeDeepZip(scalarEnc)
    d2 = decodeDeepZipSse2(sse2Enc)
    d3 = decodeDeepZipAvx2(avx2Enc)
    check d1.ok
    check d2.ok
    check d3.ok
    check d1.payload == bs
    check d2.payload == bs
    check d3.payload == bs

  test "gpzip sse2/avx2 match scalar":
    var
      bs: ByteSeq = @[]
      i: int = 0
      scalarEnc: ByteSeq = @[]
      sse2Enc: ByteSeq = @[]
      avx2Enc: ByteSeq = @[]
      d1: tuple[ok: bool, payload: ByteSeq, err: string]
      d2: tuple[ok: bool, payload: ByteSeq, err: string]
      d3: tuple[ok: bool, payload: ByteSeq, err: string]
    i = 0
    while i < 1536:
      bs.add(uint8((i * 9 + (i shr 1)) and 0xff))
      i = i + 1
    scalarEnc = encodeGpZip(bs)
    sse2Enc = encodeGpZipSse2(bs)
    avx2Enc = encodeGpZipAvx2(bs)
    check sse2Enc == scalarEnc
    check avx2Enc == scalarEnc
    d1 = decodeGpZip(scalarEnc)
    d2 = decodeGpZipSse2(sse2Enc)
    d3 = decodeGpZipAvx2(avx2Enc)
    check d1.ok
    check d2.ok
    check d3.ok
    check d1.payload == bs
    check d2.payload == bs
    check d3.payload == bs
