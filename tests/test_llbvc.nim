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
    encSse2 = encodeLlBvcSse2(frames, cfg)
    encAvx2 = encodeLlBvcAvx2(frames, cfg)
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
