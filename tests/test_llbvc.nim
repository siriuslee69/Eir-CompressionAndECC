## ---------------------------------------
## L-LBVC Tests <- motion codec validation
## ---------------------------------------

import std/unittest
import ../src/eir_compression_and_ecc

proc makeFrame(w: int, h: int, c: int, shiftX: int): ByteSeq =
  var
    bs: ByteSeq = newSeq[uint8](w * h * c)
    x: int = 0
    y: int = 0
    ch: int = 0
    sx: int = 0
    idx: int = 0
  y = 0
  while y < h:
    x = 0
    while x < w:
      sx = x + shiftX
      ch = 0
      while ch < c:
        idx = ((y * w) + x) * c + ch
        bs[idx] = uint8((sx * 3 + y * 5 + ch * 11) and 0xff)
        ch = ch + 1
      x = x + 1
    y = y + 1
  result = bs

suite "L-LBVC":
  test "scalar roundtrip":
    var
      cfg: LlBvcConfig = LlBvcConfig(width: 32, height: 24, channels: 1, blockSize: 8, searchRadius: 2)
      frames: seq[ByteSeq] = @[]
      enc: tuple[ok: bool, payload: ByteSeq, err: string]
      dec: LlBvcDecodeReport
    frames.add(makeFrame(cfg.width, cfg.height, cfg.channels, 0))
    frames.add(makeFrame(cfg.width, cfg.height, cfg.channels, 1))
    frames.add(makeFrame(cfg.width, cfg.height, cfg.channels, 2))
    enc = encodeLlBvc(frames, cfg, llbvcScalar)
    check enc.ok
    dec = decodeLlBvc(enc.payload)
    check dec.ok
    check dec.frames == frames

  test "sse2/avx2 output equals scalar":
    var
      cfg: LlBvcConfig = LlBvcConfig(width: 32, height: 24, channels: 1, blockSize: 8, searchRadius: 2)
      frames: seq[ByteSeq] = @[]
      encScalar: tuple[ok: bool, payload: ByteSeq, err: string]
      encSse2: tuple[ok: bool, payload: ByteSeq, err: string]
      encAvx2: tuple[ok: bool, payload: ByteSeq, err: string]
      decSse2: LlBvcDecodeReport
      decAvx2: LlBvcDecodeReport
    frames.add(makeFrame(cfg.width, cfg.height, cfg.channels, 0))
    frames.add(makeFrame(cfg.width, cfg.height, cfg.channels, 1))
    frames.add(makeFrame(cfg.width, cfg.height, cfg.channels, 2))
    encScalar = encodeLlBvc(frames, cfg, llbvcScalar)
    encSse2 = encodeLlBvc(frames, cfg, llbvcSse2)
    encAvx2 = encodeLlBvc(frames, cfg, llbvcAvx2)
    check encScalar.ok
    check encSse2.ok
    check encAvx2.ok
    check encSse2.payload == encScalar.payload
    check encAvx2.payload == encScalar.payload
    decSse2 = decodeLlBvc(encSse2.payload)
    decAvx2 = decodeLlBvc(encAvx2.payload)
    check decSse2.ok
    check decAvx2.ok
    check decSse2.frames == frames
    check decAvx2.frames == frames

  test "diamond and exhaustive searches are lossless":
    var
      cfg = LlBvcConfig(width: 32, height: 24, channels: 1, blockSize: 8,
        searchRadius: 4, search: llbvcDiamond)
      frames = @[makeFrame(32, 24, 1, 0), makeFrame(32, 24, 1, 3)]
      diamond = encodeLlBvc(frames, cfg)
    check diamond.ok
    check decodeLlBvc(diamond.payload).frames == frames
    cfg.search = llbvcExhaustive
    let exhaustive = encodeLlBvc(frames, cfg)
    check exhaustive.ok
    check decodeLlBvc(exhaustive.payload).frames == frames

  test "malformed vector count is rejected before allocation":
    var
      cfg = LlBvcConfig(width: 8, height: 8, channels: 1, blockSize: 8,
        searchRadius: 1, search: llbvcDiamond)
      encoded = encodeLlBvc(@[makeFrame(8, 8, 1, 0), makeFrame(8, 8, 1, 1)], cfg)
      decoded: LlBvcDecodeReport
    check encoded.ok
    ## Locate the inter vector count from the keyframe's serialized u64 length.
    var keyPackedLen: int = 0
    var i = 0
    while i < 8:
      keyPackedLen = keyPackedLen or (int(encoded.payload[27 + i]) shl (i * 8))
      i += 1
    let vectorOffset = 44 + keyPackedLen
    encoded.payload[vectorOffset] = 2
    encoded.payload[vectorOffset + 1] = 0
    encoded.payload[vectorOffset + 2] = 0
    encoded.payload[vectorOffset + 3] = 0
    decoded = decodeLlBvc(encoded.payload)
    check not decoded.ok

  test "SIMD SAD backends preserve the scalar bitstream":
    var
      cfg = LlBvcConfig(width: 64, height: 32, channels: 1, blockSize: 16,
        searchRadius: 4, search: llbvcExhaustive)
      frames = @[makeFrame(64, 32, 1, 0), makeFrame(64, 32, 1, 2)]
      scalar = encodeLlBvc(frames, cfg, llbvcScalar)
      sse2 = encodeLlBvc(frames, cfg, llbvcSse2)
      avx2 = encodeLlBvc(frames, cfg, llbvcAvx2)
    check scalar.ok and sse2.ok and avx2.ok
    check sse2.payload == scalar.payload
    check avx2.payload == scalar.payload
