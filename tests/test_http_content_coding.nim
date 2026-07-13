## ---------------------------------------------------------------
## HTTP Content Coding Tests <- negotiation and bounded body policy
## ---------------------------------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

suite "HTTP content coding":
  test "negotiation follows client quality and server order":
    check chooseHttpContentCoding("gzip;q=0.5, br;q=1, identity;q=0.1",
      [hccGzip, hccBrotli, hccIdentity]) == hccBrotli
    check chooseHttpContentCoding("gzip, br",
      [hccGzip, hccBrotli, hccIdentity]) == hccGzip
    check chooseHttpContentCoding("*;q=0.2",
      [hccZstd, hccIdentity]) == hccIdentity

  test "unknown coding is rejected and aliases stay standard":
    var c: HttpContentCoding
    check parseHttpContentCoding("gzip", c) and c == hccGzip
    check parseHttpContentCoding("br", c) and c == hccBrotli
    check not parseHttpContentCoding("deepzip", c)
    check not parseHttpContentCoding("eir-zstd", c)

  test "identity decode enforces absolute bounds":
    var
      L: HttpDecodeLimits = defaultHttpDecodeLimits()
      d: HttpContentDecodeResult
    L.maxEncodedBytes = 3
    L.maxOutputBytes = 3
    d = decodeIdentityHttpContent([byte 1, 2, 3], L)
    check d.ok
    d = decodeIdentityHttpContent([byte 1, 2, 3, 4], L)
    check not d.ok
    check d.payload.len == 0

  test "size policy rejects expansion bombs before output exposure":
    var L: HttpDecodeLimits = defaultHttpDecodeLimits()
    L.maxOutputBytes = 1024
    L.maxExpansionRatio = 4
    check validateHttpDecodeSizes(100, 400, L).len == 0
    check validateHttpDecodeSizes(100, 401, L).len > 0
    check validateHttpDecodeSizes(0, 1, L).len > 0

  test "private Eir framing is not advertised as standard HTTP zstd":
    check standardHttpCodecAvailable(hccIdentity)
    check not standardHttpCodecAvailable(hccGzip)
    check not standardHttpCodecAvailable(hccBrotli)
    check not standardHttpCodecAvailable(hccZstd)
