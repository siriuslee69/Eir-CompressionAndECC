## -----------------------------------------------------------------------
## Deflate Tests <- round trips, streams zlib itself wrote, and garbage
## -----------------------------------------------------------------------

import std/[random, strutils, unittest]
import runePragmas
import eir_compression_and_ecc

proc sample(kind, n: int, R: var Rand): seq[byte] =
  ## kind: 0 noise, 1 text-like, 2 one byte over and over, 3 short alphabet.
  var i: int = 0
  result = newSeq[byte](n)
  while i < n:
    case kind
    of 0: result[i] = byte(R.rand(255))
    of 1: result[i] = byte("the quick brown fox, proc var: int = 0\n"[(i * i div 7 + i) mod 39])
    of 2: result[i] = 65
    else: result[i] = byte(97 + R.rand(3))
    i = i + 1

proc hexBytes(s: string): seq[byte] =
  for c in parseHexStr(s):
    result.add(byte(c))

suite "deflate":
  # {.testKind: tkProperty, covers: "zlibPack, zlibUnpack".}
  test "every level gives back every kind of input":
    var
      R: Rand = initRand(7)
      A: seq[byte] = @[]
      P: seq[byte] = @[]
      got: InflateReport = InflateReport()
    for n in [0, 1, 2, 3, 4, 100, 258, 259, 5000, 65535, 65536, 200_000]:
      for kind in 0 .. 3:
        A = sample(kind, n, R)
        for level in 0 .. 9:
          P = zlibPack(A, level)
          got = zlibUnpack(P & @[1'u8, 2, 3], n)
          check got.ok
          check got.payload == A
          check got.consumed == P.len

  # {.testKind: tkUnit, covers: "zlibUnpack".}
  test "streams written by zlib 1.3":
    # python3 -c "import zlib; print(zlib.compress(b'hello hello hello hello', 9).hex())"
    check zlibUnpack(hexBytes("78dacb48cdc9c957c8402701680308b1"), 100).payload ==
      cast[seq[byte]]("hello hello hello hello")

    # the numbers 0 .. 399 in one line, a block that brings its own codes
    var text: string = ""
    for i in 0 ..< 400:
      text.add($i)
    check zlibUnpack(hexBytes("78da1d93c701c0300c025712a0baff62c17927b6294780caead94300208444a131581c832029268bcde1f214822829556a8d56979148a632b3b27372f32a0ac5526555754d6d5d47a3d9eaeceaeee9ed9b180c479353d333b3731b8be56a736b7b6777efe22ce8fcd8f9a2f34f67cdf1645ba54559839ff40bbed0e7fdfb6fe999b22bdbb22f1bb3335bc381f1bed00e0526586083032e7850bc437220b69b50410d0db4d021e3dd97443a2f7b2f642307b9c843c57baa8812ca713a88460d6a51878ea7a289163ad14edba90c7ad187892770881126318571198e6831878da77d891536b1856dacbb725e8e276ccb21e1844b5ce11a373857e92ee3390e32c44846319a318c65f84cbc305e1cf66c63566f89d6e1c78eefd823e1b160184c8371300f068247c58bd05f6430922aaaa9a1963a66bc747d28cd912929663387b9cc63c50bdef79558c6ccc8346b58cb3a76bc4efc548b9d6c53687e86bdece3c4abcb2a469ce414c7901aa6e51c375e9316b8e226b7b8cd35c326cb20854bb67613c54b5ef19a373c236ec6e3f56f5b21452a4ad18a51acc2e1c643e37163384c806b76972eccadf8ba78d4bca41c873ddb98d55ba2759cde8dd03fa037216fc823f28a3c239d321e6b8ed05fd27b2a652b47b9ca53c5c3d0e9fa50797e1e57ab46b5aa53c723d4c1fbbe4eb5d7e9a58d7ad5a78907af3bf153939ad278bc9edd6a4e1b8f6bd765159bdad2b6d6dbf6063db930f26ed2023d3f5de95a373a4fff3e9732dcc9"), 5000).payload == cast[seq[byte]](text)

  # {.testKind: tkEdgeCase, covers: "zlibUnpack".}
  test "an announced limit is kept":
    var P: seq[byte] = zlibPack(newSeq[byte](1_000_000))
    check P.len < 3000
    check not zlibUnpack(P, 999_999).ok
    check zlibUnpack(P, 1_000_000).ok

  # {.testKind: tkFuzz, covers: "zlibUnpack, deflateUnpack".}
  test "garbage and damaged streams never crash and never pass the limit":
    # Not "are always refused": Adler-32 is a weak sum and lets a few through
    # (zlib accepts the same ones; 6000 streams were compared on 2026-12-24).
    var
      R: Rand = initRand(11)
      A: seq[byte] = @[]
      P: seq[byte] = @[]
      i: int = 0
      j: int = 0
    while i < 20_000:
      A = sample(i mod 4, R.rand(600), R)
      P = zlibPack(A, i mod 10)
      j = R.rand(P.high)
      P[j] = P[j] xor byte(1 + R.rand(254))
      check zlibUnpack(P, 4096).payload.len <= 4096
      P.setLen(R.rand(P.len))
      discard zlibUnpack(P, 4096)
      discard deflateUnpack(A, 100_000)
      i = i + 1
