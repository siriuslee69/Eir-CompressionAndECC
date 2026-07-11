## -----------------------------------------------------------------
## Algorithm Properties <- deterministic edge-size roundtrip coverage
## -----------------------------------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

proc makePayload(n, salt: int): ByteSeq =
  ## n: payload byte count.
  ## salt: deterministic pattern selector.
  var
    i: int = 0
    x: uint32 = uint32(salt + 1)
  result = newSeq[uint8](n)
  while i < n:
    x = x xor (x shl 13)
    x = x xor (x shr 17)
    x = x xor (x shl 5)
    result[i] = uint8((x xor uint32(i * 17)) and 0xff'u32)
    i = i + 1

suite "Algorithm properties":
  test "all compression codecs roundtrip edge-sized payloads":
    const
      sizes = [0, 1, 2, 3, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 255, 256, 257, 1024]
    var
      src: ByteSeq = @[]
      encoded: ByteSeq = @[]
      decoded: tuple[ok: bool, payload: ByteSeq, err: string]
      i: int = 0
    while i < sizes.len:
      src = makePayload(sizes[i], i)

      encoded = encodeRle(src)
      decoded = decodeRle(encoded)
      check decoded.ok and decoded.payload == src

      encoded = encodeLz4(src)
      decoded = decodeLz4(encoded)
      check decoded.ok and decoded.payload == src

      encoded = encodeZstd(src)
      decoded = decodeZstd(encoded)
      check decoded.ok and decoded.payload == src

      encoded = encodeDeepZip(src)
      decoded = decodeDeepZip(encoded)
      check decoded.ok and decoded.payload == src

      encoded = encodeGpZip(src)
      decoded = decodeGpZip(encoded)
      check decoded.ok and decoded.payload == src

      encoded = encodeMbOnvPso(src)
      decoded = decodeMbOnvPso(encoded)
      check decoded.ok and decoded.payload == src

      encoded = encodeMbNvPso(src)
      decoded = decodeMbNvPso(encoded)
      check decoded.ok and decoded.payload == src

      encoded = encodeMbOPso(src)
      decoded = decodeMbOPso(encoded)
      check decoded.ok and decoded.payload == src
      i = i + 1

  test "ECC codecs roundtrip every possible byte and edge sizes":
    var
      allBytes: ByteSeq = newSeq[uint8](256)
      encoded: ByteSeq = @[]
      decoded: EccDecodeReport
      i: int = 0
    while i < allBytes.len:
      allBytes[i] = uint8(i)
      i = i + 1

    encoded = encodeParity(allBytes, 1)
    decoded = decodeParity(encoded)
    check decoded.ok and decoded.payload == allBytes

    encoded = encodeHamming12_8(allBytes)
    decoded = decodeHamming12_8(encoded)
    check decoded.ok and decoded.payload == allBytes

    encoded = encodeLdpcBitFlip(allBytes)
    decoded = decodeLdpcBitFlip(encoded)
    check decoded.ok and decoded.payload == allBytes

  test "single-bit ECC correction covers every codeword bit":
    var
      source: ByteSeq = @[0xa5'u8]
      encoded: ByteSeq = @[]
      corrupted: ByteSeq = @[]
      decoded: EccDecodeReport
      bit: int = 0
    encoded = encodeHamming12_8(source)
    while bit < 12:
      corrupted = encoded
      corrupted[4 + bit div 8] = corrupted[4 + bit div 8] xor uint8(1'u8 shl (bit mod 8))
      decoded = decodeHamming12_8(corrupted)
      check decoded.ok and decoded.payload == source
      bit = bit + 1

    encoded = encodeLdpcBitFlip(source)
    bit = 0
    while bit < 16:
      corrupted = encoded
      corrupted[5 + bit div 8] = corrupted[5 + bit div 8] xor uint8(1'u8 shl (bit mod 8))
      decoded = decodeLdpcBitFlip(corrupted)
      check decoded.ok and decoded.payload == source
      bit = bit + 1

  test "invalid parity block sizes fail without defects":
    var
      source: ByteSeq = @[1'u8, 2'u8, 3'u8]
    check encodeParity(source, 0).len == 0
    check encodeParity(source, 256).len == 0
