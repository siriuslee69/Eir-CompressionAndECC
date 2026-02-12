## ---------------------------------------------------
## PSOZip Tests <- scalar and SIMD PSO codec coverage
## ---------------------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

proc makePayload(): ByteSeq =
  var
    bs: ByteSeq = @[]
    i: int = 0
  bs = newSeq[uint8](8192)
  i = 0
  while i < bs.len:
    if (i mod 97) < 32:
      bs[i] = uint8((i * 3 + (i shr 2)) and 0xff)
    elif (i mod 97) < 64:
      bs[i] = uint8((i xor (i shr 1) xor (i shl 1)) and 0xff)
    else:
      bs[i] = uint8((i * 11 + (i shr 3) + 17) and 0xff)
    i = i + 1
  result = bs

suite "PSOZip":
  test "mbonv scalar/sse2/avx2 roundtrip and parity":
    var
      src: ByteSeq = makePayload()
      scalarEnc: ByteSeq = @[]
      sse2Enc: ByteSeq = @[]
      avx2Enc: ByteSeq = @[]
      d0: tuple[ok: bool, payload: ByteSeq, err: string]
      d1: tuple[ok: bool, payload: ByteSeq, err: string]
      d2: tuple[ok: bool, payload: ByteSeq, err: string]
    scalarEnc = encodeMbOnvPso(src)
    sse2Enc = encodeMbOnvPsoSse2(src)
    avx2Enc = encodeMbOnvPsoAvx2(src)
    check sse2Enc == scalarEnc
    check avx2Enc == scalarEnc
    d0 = decodeMbOnvPso(scalarEnc)
    d1 = decodeMbOnvPsoSse2(sse2Enc)
    d2 = decodeMbOnvPsoAvx2(avx2Enc)
    check d0.ok
    check d1.ok
    check d2.ok
    check d0.payload == src
    check d1.payload == src
    check d2.payload == src

  test "mbnv scalar/sse2/avx2 roundtrip and parity":
    var
      src: ByteSeq = makePayload()
      scalarEnc: ByteSeq = @[]
      sse2Enc: ByteSeq = @[]
      avx2Enc: ByteSeq = @[]
      d0: tuple[ok: bool, payload: ByteSeq, err: string]
      d1: tuple[ok: bool, payload: ByteSeq, err: string]
      d2: tuple[ok: bool, payload: ByteSeq, err: string]
    scalarEnc = encodeMbNvPso(src)
    sse2Enc = encodeMbNvPsoSse2(src)
    avx2Enc = encodeMbNvPsoAvx2(src)
    check sse2Enc == scalarEnc
    check avx2Enc == scalarEnc
    d0 = decodeMbNvPso(scalarEnc)
    d1 = decodeMbNvPsoSse2(sse2Enc)
    d2 = decodeMbNvPsoAvx2(avx2Enc)
    check d0.ok
    check d1.ok
    check d2.ok
    check d0.payload == src
    check d1.payload == src
    check d2.payload == src

  test "mbopso scalar/sse2/avx2 roundtrip and parity":
    var
      src: ByteSeq = makePayload()
      scalarEnc: ByteSeq = @[]
      sse2Enc: ByteSeq = @[]
      avx2Enc: ByteSeq = @[]
      d0: tuple[ok: bool, payload: ByteSeq, err: string]
      d1: tuple[ok: bool, payload: ByteSeq, err: string]
      d2: tuple[ok: bool, payload: ByteSeq, err: string]
    scalarEnc = encodeMbOPso(src)
    sse2Enc = encodeMbOPsoSse2(src)
    avx2Enc = encodeMbOPsoAvx2(src)
    check sse2Enc == scalarEnc
    check avx2Enc == scalarEnc
    d0 = decodeMbOPso(scalarEnc)
    d1 = decodeMbOPsoSse2(sse2Enc)
    d2 = decodeMbOPsoAvx2(avx2Enc)
    check d0.ok
    check d1.ok
    check d2.ok
    check d0.payload == src
    check d1.payload == src
    check d2.payload == src
